#if DEBUG
// プレミアム検証用。パック一覧と編集権を同じ非公開レコードで管理する
import CloudKit
import CryptoKit
import Observation
import Network
import SwiftData
import SwiftUI
import UIKit

enum DebugCloudError: LocalizedError {
    case invalid, changed, localChange, unavailable, account, premium, inUse
    // 受信中に一覧が更新された。新しい一覧で取り直す
    case packsMoved
    case noAccount, restricted, temporarilyUnavailable

    var errorDescription: String? {
        switch self {
        case .inUse: "他端末で編集中か、最後の保存が完了していません"
        case .invalid: "同期データの形式を確認できません。端末のデータは変更していません"
        case .changed, .packsMoved: "iCloudの内容が変わりました。最新の状態を確認してください"
        case .localChange: "編集内容が変わりました。編集を終えてからやり直してください"
        case .noAccount:
            #if targetEnvironment(simulator)
            "シミュレータ内の「設定」でApple Accountにサインインし、もう一度お試しください"
            #else
            "この端末の「設定」でApple Accountにサインインし、iCloudを有効にしてください"
            #endif
        case .restricted: "この端末ではiCloudの利用が制限されています。端末の利用制限を確認してください"
        case .temporarilyUnavailable: "現在iCloudを利用できません。端末の「設定」でApple Accountの確認を求められていないか確かめ、しばらくしてからもう一度お試しください"
        case .unavailable: "iCloudの状態を確認できません。通信状態を確認してもう一度お試しください"
        case .account: "iCloudアカウントが変わりました。元のアカウントに戻すか、同期を解除してください"
        case .premium: "プレミアムで利用できます"
        }
    }
}

extension UndoStackService.Snapshot {
    // 重複IDを復元処理へ渡さない。空のパックや全件削除は有効な状態
    func validateCloudIDs() throws {
        var packIDs = Set<String>(), groupIDs = Set<String>(), itemIDs = Set<String>()
        for pack in packs {
            guard !pack.id.isEmpty, packIDs.insert(pack.id).inserted else { throw DebugCloudError.invalid }
            for group in pack.groups {
                guard !group.id.isEmpty, groupIDs.insert(group.id).inserted else { throw DebugCloudError.invalid }
                for item in group.items {
                    guard !item.id.isEmpty, itemIDs.insert(item.id).inserted else { throw DebugCloudError.invalid }
                }
            }
        }
    }
}

@MainActor @Observable
final class DebugCloudSync {
    typealias Snapshot = UndoStackService.Snapshot
    static let shared = DebugCloudSync()
    // 長押しの停止と、比較や置き換えに必要な入力の確定を分ける
    static let stopRepeating = Notification.Name("DebugCloudSync.stopRepeating")
    static let finishItemEdit = Notification.Name("DebugCloudSync.finishItemEdit")
    // 端末のバックアップを別の端末へ復元しても編集権を複製しない
    private static var sessionKey: String? {
        UIDevice.current.identifierForVendor.map { "debug.cloud.session.v1." + $0.uuidString }
    }
    private let recordID = CKRecord.ID(recordName: "all-packs-v1")
    // 変更判定とファイルの読み書きは画面の処理から分離する
    private let downloadCache = DebugCloudPacks.DownloadCache()
    @ObservationIgnored private lazy var container = CKContainer(identifier: "iCloud.com.azukid.AzPackList5")

    // 編集権を取得するたびに新しい識別子を発行する。空文字は閲覧専用
    struct Session: Codable, Equatable {
        let account: String
        let owner: String
        let changeTag: String
        // 解放要求後に通信が切れた場合は確認が済むまで再編集しない
        var checkingRelease: Bool? = nil
        // 手動開始時だけ比較元を作る。旧版の自動復帰や復旧待ちとは区別する
        var offlineID: UUID? = nil
        var automaticResume: Bool? = nil
        var parked: Bool? = nil
        var pendingID: UUID? = nil
        var recovery: String? = nil
        // 同じ版からの再送が前後しても、先に成功した一覧を識別する
        var sentDigests: Set<Data>? = nil

        mutating func trackWrite(_ manifest: Data) {
            if sentDigests == nil { sentDigests = [] }
            sentDigests?.insert(Data(SHA256.hash(data: manifest)))
        }

        // 同じ編集権で実際に送信した一覧だけ新しい変更タグを受け入れる
        func confirmedWrite(account: String, owner: String, tag: String, manifest: Data?) -> Self? {
            guard !owner.isEmpty, owner == self.owner, account == self.account, tag != changeTag,
                  let manifest, sentDigests?.contains(Data(SHA256.hash(data: manifest))) == true else { return nil }
            return Self(account: account, owner: owner, changeTag: tag)
        }

        var manualWorkID: UUID? {
            guard owner.isEmpty, checkingRelease != true, automaticResume != true,
                  parked != true, pendingID == nil, recovery == nil else { return nil }
            return offlineID
        }

        var hasLocalWork: Bool { parked == true || offlineID != nil || pendingID != nil || recovery != nil }

        // 編集権の喪失だけでオフライン編集には移行しない
        func readOnly() -> Self {
            Self(account: account, owner: "", changeTag: changeTag, parked: true)
        }

        // アカウント、編集権、変更タグがすべて一致する場合だけ保存を許可する
        func permitsWrite(account: String, owner: String, tag: String) -> Bool {
            !owner.isEmpty && self.account == account && self.owner == owner && changeTag == tag
        }
    }

    struct Preview {
        let account: String
        let tag: String
        let heldByOther: Bool
        let device: String
        let date: Date?
        let snapshot: Snapshot
    }

    enum Action: Equatable {
        case inspect, start, take, sync, poll, release, resume, stop, beginOffline
        // 強制切り替えの同意は、確認時のアカウントと版に限る
        case takeOver(account: String, tag: String)

        var isTakeover: Bool {
            if case .takeOver = self { return true }
            return false
        }

        func confirmsTakeover(account: String, tag: String) -> Bool {
            guard case let .takeOver(confirmedAccount, confirmedTag) = self else { return false }
            return confirmedAccount == account && confirmedTag == tag
        }
    }

    // 応答が届かず取得だけが成功した場合に、この端末から回復できるようにする
    private var claimKey: String { (Self.sessionKey ?? "debug.cloud") + ".claim" }
    private var pendingClaim: String? {
        get { UserDefaults.standard.string(forKey: claimKey) }
        set { UserDefaults.standard.set(newValue, forKey: claimKey) }
    }

    // 孤立したパックレコードの記録はアカウントごとに分け、同期を解除しても残す
    private var cleanupKey: String { (Self.sessionKey ?? "debug.cloud") + ".cleanup" }
    private var cleanups: [String: DebugCloudPacks.Cleanup] {
        get {
            UserDefaults.standard.data(forKey: cleanupKey)
                .flatMap { try? JSONDecoder().decode([String: DebugCloudPacks.Cleanup].self, from: $0) } ?? [:]
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: cleanupKey) }
    }
    @ObservationIgnored private var emptyingTrash = false

    private func updateCleanup(_ account: String, _ change: (inout DebugCloudPacks.Cleanup) -> Void) {
        var all = cleanups
        var cleanup = all[account] ?? DebugCloudPacks.Cleanup()
        change(&cleanup)
        all[account] = cleanup.isEmpty ? nil : cleanup
        cleanups = all
    }

    private func discard(_ entries: [DebugCloudPacks.Entry], account: String) {
        guard !entries.isEmpty else { return }
        updateCleanup(account) { $0.discard(entries.map(\.name)) }
        emptyTrash(account)
    }

    // 取得した一覧と照合し、別の版へ進んでも載らなかったレコードを片付ける
    private func sweep(_ record: CKRecord, account: String) {
        guard cleanups[account] != nil, let version = record["version"] as? String, ["3", "4"].contains(version),
              let tag = record.recordChangeTag, let entries = try? DebugCloudPacks.index(record) else { return }
        updateCleanup(account) { _ = $0.sweep(manifest: Set(entries.map(\.name)), tag: tag) }
        emptyTrash(account)
    }

    // 削除はアカウントを確認してから行い、失敗した分は次の照合で再試行する
    private func emptyTrash(_ account: String) {
        guard !emptyingTrash, let names = cleanups[account]?.trash, !names.isEmpty else { return }
        emptyingTrash = true
        let container = container
        Task {
            defer { emptyingTrash = false }
            guard (try? await container.userRecordID().recordName) == account else { return }
            let gone = await DebugCloudPacks.delete(names, from: container.privateCloudDatabase)
            updateCleanup(account) { $0.deleted(gone) }
        }
    }

    static func canClaim(owner: String, pending: String?) -> Bool {
        owner.isEmpty || owner == pending
    }

    // 内容が同じでも編集権の取得・解放は必ずサーバーへ反映する
    static func needsUpdate(contentChanged: Bool, owner: String?, nextOwner: String) -> Bool {
        contentChanged || owner != nextOwner
    }
    // 診断には操作名とエラー番号だけを残し、アカウントや持ち物は含めない
    @ObservationIgnored private var stage = ""
    private(set) var diagnostic: String?
    private(set) var session: Session? {
        didSet {
            guard let key = Self.sessionKey else { return }
            let defaults = UserDefaults.standard
            if let session {
                defaults.set(try? JSONEncoder().encode(session), forKey: key)
            } else {
                defaults.removeObject(forKey: key)
            }
        }
    }
    private(set) var preview: Preview?
    private(set) var emptyAccount: String?
    private(set) var message: String?
    private(set) var busy = false
    private(set) var switching = false
    private(set) var lastSaved: Date?
    private(set) var backups: [URL] = []
    @ObservationIgnored private var lastSnapshot: Snapshot?
    // 編集権だけ変わった場合は、直前に照合した一覧全体を再利用する
    @ObservationIgnored private var lastManifest: Data?
    // 送信中の保存要求は最後にまとめて処理する
    @ObservationIgnored private var saveAgain = false
    @ObservationIgnored private var inBackground = false
    @ObservationIgnored private var nextPhaseAction: Action?
    private(set) var releaseFailed = false
    @ObservationIgnored private var delay: Task<Void, Never>?
    @ObservationIgnored private var backgroundID: UIBackgroundTaskIdentifier = .invalid
    private var premium: Bool { UsagePlanStore.shared.plan == .plus }
    // オフライン編集中は端末にだけ書き込み、編集権は取得済みとみなさない
    var offlineEditing: Bool { session?.manualWorkID != nil }
    var editing: Bool { offlineEditing || session?.owner.isEmpty == false }
    var canStartOffline: Bool {
        premium && locked && !editing && !busy && !inBackground && !signInRequired && (networkDown || connectionFailed)
    }

    // 一時的な通信障害や別アカウントへの切り替えとは区別する
    static func requiresSignIn(_ error: Error) -> Bool {
        if case DebugCloudError.noAccount = error { return true }
        return (error as? CKError)?.code == .notAuthenticated
    }

    private(set) var signInRequired = false

    // 手動で始めたオフライン編集の同期待ちは解除しない
    var canUseLocalOnly: Bool {
        signInRequired && premium && session != nil && !offlineEditing && !busy && !inBackground
    }
    // 手動編集の重複と、通常の切り替えによる退避を区別する
    enum Notice: String, Identifiable {
        case keptBoth, cloud
        var id: String { rawValue }
    }
    var notice: Notice?
    private(set) var replacing = false
    private var connectionFailed = false
    private(set) var networkDown = false
    @ObservationIgnored private var monitor: NWPathMonitor?
    // 画面はアプリの実行中だけ保持し、端末やiCloudには記録しない
    private(set) var editorSuspended = false
    // 前回の編集権の状態だけで起動直後に「見るだけ」を表示しない
    private var awaitingInitialCheck = false
    private var preparingRelease = false
    var locked: Bool { premium && (preparingRelease || (!offlineEditing && session?.owner.isEmpty == true) || session?.checkingRelease == true) }
    var showsReadOnly: Bool { locked && !editorSuspended && !awaitingInitialCheck }
    var blocksImports: Bool { locked || switching || replacing || (premium && awaitingInitialCheck) }
    var blocksEditing: Bool { blocksImports || editorSuspended }

    private init() {
        if let key = Self.sessionKey, let data = UserDefaults.standard.data(forKey: key) {
            session = try? JSONDecoder().decode(Session.self, from: data)
            awaitingInitialCheck = session != nil
        }
        loadBackups()
    }

    // 同期に参加した端末だけ通信復旧を監視する
    func watchNetwork() {
        guard monitor == nil, premium, session != nil else { return }
        let watcher = NWPathMonitor()
        watcher.pathUpdateHandler = { [weak self] path in
            let down = path.status == .unsatisfied
            Task { @MainActor in self?.networkDown = down }
        }
        watcher.start(queue: DispatchQueue(label: "Packlin.DebugCloudNetwork"))
        monitor = watcher
    }

    // 手動のオフライン編集を始めるときだけ比較元を保存する
    private func beginOffline(context: ModelContext, history: UndoStackService) {
        guard canStartOffline, let current = session else { return }
        do {
            if context.hasChanges { try context.save() }
            let base = try history.cloudSnapshot(context)
            try base.validateCloudIDs()
            // 以前の未送信分は新しいオフライン編集の開始前に退避する
            if current.hasLocalWork { try backupLocal(context) }
            let id = UUID()
            try OfflineWork(account: current.account, base: base).save(id)
            session = Session(account: current.account, owner: "", changeTag: current.changeTag, offlineID: id)
            preview = nil
            lastSnapshot = nil
            message = nil
            diagnostic = nil
            navigation?.resetAfterCloudReplacement()
        } catch {
            message = "編集開始前のデータを保存できませんでした。端末の空き容量を確認してください"
        }
    }

    // 端末は送信成功まで変更しない。送信前の版と入力だけで再試行を判定する
    struct OfflineWork: Codable {
        let account: String
        var base: Snapshot
        var sentTag: String?
        var sentLocal: Snapshot?
        var keptBoth = false
        // 旧版で端末に反映済みの作業は送信結果を判別できない
        var installed: Snapshot?

        // 同じ版なら元の比較元から再試行し、自端末の取得が確定したら追加入力だけを扱う
        func comparisonBase(tag: String, owner: String, pending: String?) -> Snapshot? {
            guard installed == nil else { return nil }
            guard let sentTag else { return base }
            guard let sentLocal else { return nil }
            if sentTag == tag { return base }
            guard !owner.isEmpty, owner == pending else { return nil }
            return sentLocal
        }

        static func url(_ id: UUID) -> URL {
            URL.applicationSupportDirectory.appending(path: "Offline-\(id.uuidString).json")
        }

        func save(_ id: UUID) throws {
            try JSONEncoder().encode(self).write(to: Self.url(id), options: .atomic)
        }
    }

    // 端末側の保存内容を残して、同期だけを止める
    func disconnect() {
        guard !busy else { return }
        diagnostic = nil
        delay?.cancel()
        releaseFailed = false
        editorSuspended = false
        awaitingInitialCheck = false
        notice = nil
        monitor?.cancel()
        monitor = nil
        networkDown = false
        signInRequired = false
        connectionFailed = false
        lastManifest = nil
        session = nil
        preview = nil
        emptyAccount = nil
        lastSnapshot = nil
        lastSaved = nil
        message = nil
    }

    // iCloudに届かず解除できない場合も、端末内の利用へ戻せるようにする
    // 残った編集ロックは、再び同期するときにこの端末から強行せずに取り戻せる
    func abandon(context: ModelContext, afterSignOut: Bool = false) {
        // 確認中に再サインインや同期が始まった場合は解除しない
        if afterSignOut {
            guard canUseLocalOnly else { return }
        } else {
            guard !busy, editing, !offlineEditing, releaseFailed else { return }
        }
        // 通信できないまま解除する場合も退避失敗時は解除しない
        do { try backupLocal(context) }
        catch { message = error.localizedDescription; return }
        if let owner = session?.owner, !owner.isEmpty { pendingClaim = owner }
        disconnect()
    }

    private var archiveFolder: URL {
        URL.applicationSupportDirectory.appending(path: "DebugCloudBackups", directoryHint: .isDirectory)
    }

    private func loadBackups() {
        backups = ((try? FileManager.default.contentsOfDirectory(at: archiveFolder,
            includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == PACK_FILE_EXTENSION }
            .sorted { $1.lastPathComponent < $0.lastPathComponent }
    }

    // 退避ファイルは設定の読み込み機能で復元できる形式にする
    private func backupLocal(_ context: ModelContext) throws {
        // 全件削除も含め、退避前に端末の変更を保存する
        if context.hasChanges { try context.save() }
        let packs = try context.fetch(FetchDescriptor<M1Pack>(sortBy: [SortDescriptor(\.order)]))
        let backup = BackupJsonDTO(productName: PACK_JSON_DTO_PRODUCT_NAME, copyright: PACK_JSON_DTO_COPYRIGHT,
                                   version: PACK_JSON_DTO_VERSION, exportedAt: Date(),
                                   packs: packs.map { $0.backupRepresentation() })
        try FileManager.default.createDirectory(at: archiveFolder, withIntermediateDirectories: true)
        let date = Date().ISO8601Format().replacingOccurrences(of: ":", with: "-")
        let url = archiveFolder.appendingPathComponent("Backup_\(date)_\(UUID().uuidString.prefix(6))")
            .appendingPathExtension(PACK_FILE_EXTENSION)
        try JSONEncoder().encode(backup).write(to: url, options: .atomic)
        loadBackups()
    }

    // まず編集権とパック一覧だけを取得し、一括保存の旧形式に限り本体を読み直す
    private func fetch(full: Bool) async throws -> CKRecord? {
        stage = "レコードの取得"
        let keys = ["owner", "device", "version", "manifest"]
        let results = try await container.privateCloudDatabase.records(for: [recordID], desiredKeys: keys)
        guard let result = results[recordID] else { throw DebugCloudError.unavailable }
        do {
            let record = try result.get()
            if full, let version = record["version"] as? String, version == "1" || version == "2" {
                return try await container.privateCloudDatabase.record(for: recordID)
            }
            return record
        }
        catch let error as CKError where error.code == .unknownItem { return nil }
    }

    // 小さなパック一覧は添付ファイルを作らずに保存する。レコード上限には余裕を持たせる
    nonisolated static func usesInlineData(byteCount: Int) -> Bool {
        byteCount <= 512 * 1024
    }

    // 旧形式の添付ファイルも読み込む。形式を明示し、古いデータへの巻き戻りを防ぐ
    static func decodeSnapshot(_ record: CKRecord) throws -> Snapshot {
        let data: Data
        switch record["version"] as? String {
        case "2":
            guard let bytes = record["packData"] as? Data else { throw DebugCloudError.invalid }
            data = bytes
        case "1":
            guard let asset = record["payload"] as? CKAsset, let url = asset.fileURL else {
                throw DebugCloudError.invalid
            }
            data = try Data(contentsOf: url)
        default:
            throw DebugCloudError.invalid
        }
        let snapshot = try JSONDecoder().decode(Snapshot.self, from: data)
        try snapshot.validateCloudIDs()
        return snapshot
    }

    // 新しいパックを先に送り、変更タグの一致した一覧だけを確定する
    private func commit(_ record: CKRecord, snapshot: Snapshot?, owner: String, account: String, verify: (() throws -> Void)? = nil) async throws -> CKRecord {
        guard premium else { throw DebugCloudError.premium }
        let database = container.privateCloudDatabase
        let baseTag = record.recordChangeTag
        var obsolete: [DebugCloudPacks.Entry] = []
        var staged: [DebugCloudPacks.Entry] = []
        if let snapshot {
            stage = "パックの変更を確認"
            let previous = try DebugCloudPacks.index(record)
            // パックの比較は画面の更新を待たせない
            let plan = try await Task.detached(priority: .utility) {
                try DebugCloudPacks(snapshot: snapshot, previous: previous)
            }.value
            let version = record["version"] as? String
            if version == "4", !Self.needsUpdate(contentChanged: previous != plan.entries,
                                                   owner: record["owner"] as? String, nextOwner: owner) { return record }
            let manifest = try JSONEncoder().encode(plan.entries)
            staged = plan.uploads.map { $0.0 }
            // 送信前に記録し、結果が不明なまま終了しても後から片付けられるようにする
            // 不要になる旧レコードも含め、一覧が進んだ後に載っていなければ削除する
            updateCleanup(account) { [staged] in
                $0.stage(staged.map(\.name) + plan.removed.map(\.name), baseTag: baseTag)
            }
            stage = "変更したパックの保存"
            do {
                try await plan.upload(to: database)
                try Task.checkCancellation()
                guard premium, try await currentAccount() == account else {
                    throw DebugCloudError.account
                }
                // 送信中に追加の変更があれば、古い状態のまま解放しない
                try verify?()
                // 通常保存だけを対象に、一覧を送信する直前に照合用の値を残す
                if let baseTag, session?.permitsWrite(account: account, owner: owner, tag: baseTag) == true {
                    session?.trackWrite(manifest)
                }
            } catch {
                // 一覧の更新前に失敗した場合は今回の新規レコードだけを片付ける
                discard(staged, account: account)
                throw error
            }
            if version == "1" { record["payload"] = nil }
            if version == "2" { record["packData"] = nil }
            // 編集権を強制取得できた旧ビルドは形式4の更新を拒否する
            record["version"] = "4" as CKRecordValue
            record["manifest"] = manifest as NSData
            obsolete = plan.removed
        }
        // 内容の送信が不要でも編集権の変更前に端末を再確認する
        if snapshot == nil { try verify?() }
        if snapshot == nil, record["version"] as? String == "3" {
            record["version"] = "4" as CKRecordValue
        }
        if !owner.isEmpty && (!editing || offlineEditing) { pendingClaim = owner }
        record["owner"] = owner as CKRecordValue
        record["device"] = (owner.isEmpty ? "" : UIDevice.current.model) as CKRecordValue
        stage = owner.isEmpty ? "保存と編集ロックの解除" : "パック一覧の保存"
        let confirmed: CKRecord
        do {
            let result = try await database.modifyRecords(
                saving: [record], deleting: [], savePolicy: .ifServerRecordUnchanged, atomically: false)
            guard let saved = result.saveResults[recordID] else { throw DebugCloudError.unavailable }
            confirmed = try saved.get()
        } catch let error as CKError where error.code == .serverRecordChanged {
            // 競合で確実に拒否された分だけ削除する。通信断で結果不明の場合は次の照合まで残す
            discard(staged, account: account)
            throw error
        }
        // 一覧の確定前に古いレコードを消さない
        updateCleanup(account) { [staged] in $0.confirm(staged.map(\.name)) }
        discard(obsolete, account: account)
        return confirmed
    }

    // バックグラウンドへの移行時はOSが許す範囲で送信時間を確保する
    private func endBackgroundSave() {
        guard backgroundID != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundID)
        backgroundID = .invalid
    }

    // アプリが所有する画面履歴を、同期内容の反映と同じタイミングで更新する
    @ObservationIgnored private weak var navigation: NavigationStore?

    // 通常の保存中にバックグラウンドへ移っても、解放要求を失わない
    func phaseChanged(_ phase: ScenePhase, navigation: NavigationStore, context: ModelContext, history: UndoStackService) {
        self.navigation = navigation
        guard phase != .inactive else { return }
        inBackground = phase == .background
        guard premium, session != nil || switching else { return }
        delay?.cancel()
        delay = nil
        if inBackground && backgroundID == .invalid {
            backgroundID = UIApplication.shared.beginBackgroundTask(withName: "PacklinSync") { [weak self] in
                Task { @MainActor in self?.endBackgroundSave() }
            }
        }
        let action: Action = inBackground ? .release : .resume
        if busy {
            nextPhaseAction = action
        } else {
            Task { await run(action, context: context, history: history) }
        }
    }

    func requestSave(context: ModelContext, history: UndoStackService, delayed: Bool = false) {
        guard premium, editing, !locked, !switching, !inBackground else { return }
        if busy { saveAgain = true; return }
        delay?.cancel()
        delay = nil
        if delayed && backgroundID == .invalid {
            // 連続入力中は待機だけを取り消し、送信済みの要求には干渉しない
            delay = Task { @MainActor in
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
                delay = nil
                await run(.poll, context: context, history: history)
            }
        } else {
            Task { await run(.poll, context: context, history: history) }
        }
    }

    func run(_ action: Action, context: ModelContext, history: UndoStackService) async {
        // オフライン開始は通信エラー時の明示操作に限定する
        if action == .beginOffline {
            beginOffline(context: context, history: history)
            return
        }
        if busy {
            if action == .release || action == .resume { nextPhaseAction = action }
            if action == .poll && editing && !switching { saveAgain = true }
            return
        }
        guard premium, action != .poll || (editing && !locked && !inBackground),
              action != .release || (editing && inBackground),
              action != .resume || (session != nil && !inBackground) else {
            if !inBackground || !editing { endBackgroundSave() }
            return
        }
        // 同期解除時にも未反映の編集を捨てない
        if offlineEditing && networkDown && action == .poll { return }
        if offlineEditing && action == .stop {
            message = "オフラインでの変更を同期してから解除してください"
            return
        }
        stage = "同期の準備"
        diagnostic = nil
        busy = true
        switching = action.isTakeover || [Action.take, .start, .release, .stop, .resume].contains(action)
        if action == .release && !locked {
            // 確認中はシートや一覧を作り直さず、編集操作だけを止める
            NotificationCenter.default.post(name: Self.stopRepeating, object: context)
            editorSuspended = true
        }
        preparingRelease = action == .release
        defer {
            replacing = false
            if (action == .release || action == .stop) && editing && !offlineEditing && message != nil { releaseFailed = true }
            // 編集権を取れなかった場合は従来の閲覧専用画面に切り替える
            preparingRelease = false
            // 再確認やバックグラウンド移行を挟んでも、最初の確認結果が出るまで一覧を保つ
            if action == .resume && !inBackground && nextPhaseAction == nil {
                awaitingInitialCheck = false
            }
            if action == .resume || !locked { editorSuspended = false }
            switching = false
            busy = false
            if let next = nextPhaseAction {
                nextPhaseAction = nil
                saveAgain = false
                Task { await run(next, context: context, history: history) }
            } else if saveAgain && editing && premium && !inBackground && !locked {
                saveAgain = false
                requestSave(context: context, history: history)
            } else {
                saveAgain = false
                endBackgroundSave()
            }
        }
        connectionFailed = false
        signInRequired = false
        do {
            // 閲覧中の解除でも、未送信の変更は先に退避する
            if action == .stop && !editing {
                if session?.hasLocalWork == true { try backupLocal(context) }
                if let pendingClaim {
                    let account = try await currentAccount()
                    if let record = try await fetch(full: false), record["owner"] as? String == pendingClaim {
                        _ = try await commit(record, snapshot: nil, owner: "", account: account)
                    }
                    self.pendingClaim = nil
                }
            }
            if action != .stop || editing {
                do {
                    try await perform(action, context: context, history: history)
                } catch DebugCloudError.packsMoved {
                    // 一覧を取得してから受信するまでに編集側が更新した場合は、1回だけ取り直す
                    try await perform(action, context: context, history: history)
                }
            }
            if action == .stop {
                busy = false
                disconnect()
            }
            releaseFailed = false
            message = nil
        } catch where Self.requiresSignIn(error) {
            // 起動時の未サインインと確認後の認証切れで同じ復帰操作を表示する
            signInRequired = true
            preview = nil
            emptyAccount = nil
            message = DebugCloudError.noAccount.localizedDescription
        } catch is CancellationError {
            return
        } catch {
            // 失敗時はローカルを保持し、次回もサーバーの状態から照合する
            let detail = error as NSError
            // アカウント不一致や認証失敗ではオフライン編集を案内しない
            let code = (error as? CKError)?.code
            connectionFailed = code == .networkUnavailable || code == .networkFailure ||
                (error as? URLError)?.code == .notConnectedToInternet
            diagnostic = "\(stage) · \(detail.domain) \(detail.code)"
            if detail.localizedDescription.localizedCaseInsensitiveContains("failed user key sync") {
                message = "iCloudの鍵を同期できませんでした。端末の「設定」でApple Accountの確認を済ませ、もう一度お試しください"
            } else {
                message = error.localizedDescription
            }
            if let ck = error as? CKError, ck.code == .serverRecordChanged {
                message = DebugCloudError.changed.localizedDescription
                // 保存と他端末の取得が重なった場合は一度だけ最新の編集権を確認する
                if action != .resume && !inBackground && session != nil { nextPhaseAction = .resume }
            }
        }
    }

    // 未サインイン時はユーザーIDやパックの取得を要求しない
    private func currentAccount() async throws -> String {
        stage = "アカウントの確認"
        let status = try await container.accountStatus()
        guard status == .available else {
            preview = nil
            emptyAccount = nil
            switch status {
            case .noAccount: throw DebugCloudError.noAccount
            case .restricted: throw DebugCloudError.restricted
            case .temporarilyUnavailable: throw DebugCloudError.temporarilyUnavailable
            default: throw DebugCloudError.unavailable
            }
        }
        stage = "ユーザーIDの取得"
        let account = try await container.userRecordID().recordName
        if let session, session.account != account {
            preview = nil
            emptyAccount = nil
            throw DebugCloudError.account
        }
        return account
    }

    private func perform(_ action: Action, context: ModelContext, history: UndoStackService) async throws {
        guard Self.sessionKey != nil else { throw DebugCloudError.unavailable }
        if action == .inspect { preview = nil; emptyAccount = nil }
        let expected = preview
        if action.isTakeover {
            guard (!editing || offlineEditing), !inBackground, let expected, expected.heldByOther,
                  action.confirmsTakeover(account: expected.account, tag: expected.tag) else {
                throw DebugCloudError.changed
            }
        }
        let claiming = offlineEditing || action == .take || action.isTakeover || (action == .resume && locked)
        let local = (action == .start || claiming)
            ? try history.cloudSnapshot(context) : nil
        let account = try await currentAccount()
        let full = action == .inspect || claiming
        let record = try await fetch(full: full)
        try Task.checkCancellation()
        guard premium else { throw DebugCloudError.premium }
        if let record { sweep(record, account: account) }
        guard let record else {
            // 既存の同期先が見つからなくても、古い端末から自動では再作成しない
            guard session == nil else { throw DebugCloudError.changed }
            if action == .inspect { emptyAccount = account; return }
            guard action == .start, emptyAccount == account, let local else { throw DebugCloudError.changed }
            if context.hasChanges { try context.save() }
            guard try history.cloudSnapshot(context) == local else { throw DebugCloudError.localChange }
            let owner = UUID().uuidString
            let saved = try await commit(CKRecord(recordType: "PacklinLibrary", recordID: recordID),
                                         snapshot: local, owner: owner, account: account)
            try remember(saved, account: account, owner: owner, snapshot: local)
            return
        }
        emptyAccount = nil
        guard let version = record["version"] as? String, ["1", "2", "3", "4"].contains(version),
              let tag = record.recordChangeTag,
              let owner = record["owner"] as? String else { throw DebugCloudError.invalid }

        // 応答を失った自端末の保存を確認し、手元の追加入力は通常保存で再送する
        if let confirmed = session?.confirmedWrite(account: account, owner: owner, tag: tag,
                                                    manifest: record["manifest"] as? Data) {
            session = confirmed
            lastSnapshot = nil
            lastManifest = nil
            lastSaved = record.modificationDate
        }
        // 解放時の応答が途切れた場合もサーバーで確定した編集権を優先する
        if editing && !offlineEditing {
            if session?.permitsWrite(account: account, owner: owner, tag: tag) == true {
                if action == .resume { session?.checkingRelease = nil }
            } else {
                // 保存内容を確認できない場合は編集権だけを識別し、通常の上書きを止める
                if !owner.isEmpty && owner == session?.owner { pendingClaim = owner }
                session = session?.readOnly()
                lastSnapshot = nil
                lastManifest = nil
                lastSaved = nil
                preview = nil
                if context.hasChanges { try context.save() }
                if !inBackground { nextPhaseAction = .resume }
                throw DebugCloudError.changed
            }
        }
        if full && (!editing || offlineEditing) {
            stage = "受信データの確認"
            let snapshot: Snapshot
            if version == "3" || version == "4" {
                // 権限取得時は確認画面と同じ版であれば再ダウンロードしない
                if let expected, expected.tag == tag, expected.account == account {
                    snapshot = expected.snapshot
                } else if session?.account == account, let lastSnapshot,
                          session?.changeTag == tag || sameManifest(record) {
                    // 端末の保存内容ではなく、前回iCloudで確定した内容を使う
                    snapshot = lastSnapshot
                } else {
                    let entries = try DebugCloudPacks.index(record)
                    // 編集権の移動で変更タグが変わっても、内容の一致するパックは取得しない
                    let database = container.privateCloudDatabase
                    let candidate = try local ?? history.cloudSnapshot(context)
                    snapshot = try await downloadCache.load(entries, account: account, local: candidate) { batch in
                        try await DebugCloudPacks.download(batch, from: database)
                    }
                }
            } else {
                snapshot = try Self.decodeSnapshot(record)
            }
            let available = Self.canClaim(owner: owner, pending: pendingClaim)
            preview = Preview(account: account, tag: tag, heldByOther: !available,
                              device: record["device"] as? String ?? "",
                              date: record.modificationDate, snapshot: snapshot)
            guard claiming else { return }
            // 通常の更新では他端末の編集権を奪わず、確認後に版が変わった場合も中止する
            if action.isTakeover {
                guard !available, action.confirmsTakeover(account: account, tag: tag) else {
                    throw DebugCloudError.changed
                }
            } else if !available {
                // 明示的なオフライン編集は別端末が編集権を返すまで端末に保持する
                if action == .take || offlineEditing { throw DebugCloudError.inUse }
                return
            }
            guard action != .take || (expected?.account == account && expected?.tag == tag),
                  (!inBackground || action == .release), let local else { throw DebugCloudError.changed }
            guard try history.cloudSnapshot(context) == local else { throw DebugCloudError.localChange }

            // 通常の復帰はiCloudを採用し、手動のオフライン編集だけ三者比較する
            let workID = session?.manualWorkID
            var conflict = session?.hasLocalWork == true && workID == nil
            if workID != nil || local != snapshot {
                replacing = true
                NotificationCenter.default.post(name: Self.finishItemEdit, object: context)
                guard !history.hasOpenCloudEdit else { throw DebugCloudError.localChange }
            }
            if context.hasChanges { try context.save() }
            let before = try history.cloudSnapshot(context)
            var target = snapshot
            var original: OfflineWork?
            var retryBase: Snapshot?
            var keptBoth = false
            if let workID {
                // 比較元が欠落・破損した場合は端末を退避し、通常の再取得へ戻す
                let work: OfflineWork
                do {
                    work = try JSONDecoder().decode(OfflineWork.self, from: Data(contentsOf: OfflineWork.url(workID)))
                    try work.base.validateCloudIDs()
                    try work.installed?.validateCloudIDs()
                    try work.sentLocal?.validateCloudIDs()
                } catch {
                    let detail = error as NSError
                    guard error is DecodingError || error is DebugCloudError ||
                          (detail.domain == NSCocoaErrorDomain && detail.code == NSFileReadNoSuchFileError) else { throw error }
                    try backupLocal(context)
                    session = session?.readOnly()
                    if !inBackground { nextPhaseAction = .resume }
                    throw DebugCloudError.invalid
                }
                guard work.account == account else { throw DebugCloudError.account }
                original = work
                if let base = work.comparisonBase(tag: tag, owner: owner, pending: pendingClaim) {
                    // 上の版まで保存済みなら、次の再送も同じ基準から計算する
                    retryBase = base
                    let merge = try await Task.detached(priority: .utility) {
                        try DebugCloudMerge(base: base, local: before, cloud: snapshot)
                    }.value
                    target = merge.snapshot
                    keptBoth = merge.keptBoth || work.keptBoth
                } else {
                    // 応答不明のまま他端末が更新した場合は古い差分を再送しない
                    conflict = true
                }
            }
            guard !inBackground || action == .release else { return }
            guard try history.cloudSnapshot(context) == before else { throw DebugCloudError.localChange }
            if target != before {
                // 端末の退避に失敗した場合は編集権の取得前に中止する
                stage = "端末のバックアップ"
                try backupLocal(context)
            }
            // 編集権と一覧を同時に確定する。取得済みの自端末の編集権は維持する
            let previousClaim = pendingClaim
            let newOwner = (owner.isEmpty || action.isTakeover) ? UUID().uuidString : owner
            let upload = target != snapshot || version == "1" || version == "2"
            let saved: CKRecord
            do {
                saved = try await commit(record, snapshot: upload ? target : nil, owner: newOwner, account: account) {
                    guard try history.cloudSnapshot(context) == before else { throw DebugCloudError.localChange }
                    if let workID, var work = original {
                        if let retryBase { work.base = retryBase }
                        work.sentTag = tag
                        // iCloud優先と判定済みなら、中断後も古い入力を再送しない
                        work.sentLocal = conflict ? nil : before
                        work.keptBoth = keptBoth
                        try work.save(workID)
                    }
                }
            } catch let error as CKError where error.code == .serverRecordChanged {
                // 拒否が確定した要求は送信前の状態に戻して再比較する
                pendingClaim = previousClaim
                if let workID, let original { try original.save(workID) }
                throw error
            }
            // iCloudの保存後にだけ端末に反映し、完了まで手動編集の比較元を残す
            stage = "端末への反映"
            do {
                guard premium, try history.cloudSnapshot(context) == before else { throw DebugCloudError.localChange }
                if target != before {
                    try history.installCloudSnapshot(target, in: context)
                    navigation?.resetAfterCloudReplacement()
                }
                try remember(saved, account: account, owner: newOwner, snapshot: target)
            } catch {
                // 初回取得でも、取得済みの編集権を次回の確認で解放できるようにする
                if session == nil { session = Session(account: account, owner: "", changeTag: tag) }
                throw error
            }
            if conflict && target != before { notice = .cloud }
            if let workID {
                try? FileManager.default.removeItem(at: OfflineWork.url(workID))
                if keptBoth { notice = .keptBoth }
                if action == .release {
                    try await perform(.release, context: context, history: history)
                }
            }
            return
        }
        guard editing, [Action.sync, .poll, .resume, .release, .stop].contains(action) else {
            throw DebugCloudError.changed
        }
        if context.hasChanges { try context.save() }
        let current = try history.cloudSnapshot(context)
        let releasing = action == .stop || action == .release
        if !releasing && current == lastSnapshot { return }
        let nextOwner = releasing ? "" : owner
        let saved = try await commit(record, snapshot: current, owner: nextOwner, account: account) {
            guard releasing else { return }
            guard action == .stop || self.inBackground,
                  try history.cloudSnapshot(context) == current else { throw DebugCloudError.localChange }
            // 権限が移った可能性のある間は、再照合まで編集画面を開かない
            self.session?.checkingRelease = true
        }
        // 更新を省略した場合は、遅れて届く保存結果の照合情報を消さない
        if saved.recordChangeTag == tag && session?.sentDigests != nil { return }
        try remember(saved, account: account, owner: nextOwner, snapshot: current)
    }

    private func sameManifest(_ record: CKRecord) -> Bool {
        guard let lastManifest, let manifest = record["manifest"] as? Data else { return false }
        return lastManifest == manifest
    }

    private func remember(_ record: CKRecord, account: String, owner: String, snapshot: Snapshot) throws {
        guard let tag = record.recordChangeTag else { throw DebugCloudError.invalid }
        session = Session(account: account, owner: owner, changeTag: tag)
        pendingClaim = nil
        lastSnapshot = snapshot
        lastManifest = record["manifest"] as? Data
        lastSaved = record.modificationDate
        emptyAccount = nil
        preview = nil
    }
}
#endif
