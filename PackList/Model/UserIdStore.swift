//
//  UserIdStore.swift
//  PackList
//
//  Created by sumpo on 2025/10/12.
//

import Foundation
import Combine

/// azuki-api（公開パック）で使うユーザーIDを管理するObservableObject
@MainActor
final class UserIdStore: ObservableObject {
    /// azuki-api側でユーザーを識別するためのID。アプリ起動と同時にKeychainへ用意しておく
    /// デバッグ時の即時更新に備えてPublishedで公開する
    @Published private(set) var userId: String
    /// userId が確定しているか。仮の userId（iCloud の元の userId が届くかまだ分からない）の間は false
    /// false の間は公開・取り込みを始めさせない（後で元の userId へ切り替わると、公開したパックを取り消せなくなるため）
    @Published private(set) var isUserIdConfirmed: Bool

    private let keychain: KeychainStorage
    /// iCloud から userId が後から届いたときの通知の監視
    private var iCloudObserver: NSObjectProtocol?
    /// 旧版で作られた userId を元の userId へ切り替えてよいか、サーバーで確かめている処理（重ねて走らせない）
    private var legacyCheckTask: Task<Void, Never>?

    init(keychain: KeychainStorage = KeychainStorage()) {
        self.keychain = keychain
        // ユーザーIDは起動時に確定させる
        // 旧版で作られた userId が iCloud の元の userId と違うときは、サーバーで確かめてから切り替える（checkLegacyUserId 参照）
        let resolved = AzukiUserIdentifier.loadOrCreate(keychain: keychain)
        self.userId = resolved.userId
        self.isUserIdConfirmed = AzukiUserIdentifier.isConfirmed(keychain: keychain)
        if resolved.didSwitchToICloud {
            // 仮の userId から iCloud の元の userId へ戻ったので、前の userId 向けのトークンは使わない
            AzukiApi.shared.clearAuthenticationStateForUserReset()
        }

        // 廃止したAI利用券の残高が旧版から残っていれば消す
        keychain.deleteItem(forKey: "azuki.credit.balance")
        observeICloudUserId()
        startLegacyUserIdCheckIfNeeded()
    }

    /// 新端末の初回起動で iCloud の userId がまだ届いておらず仮の userId を発行したあと、
    /// iCloud から元の userId が届いたら、そちらへ切り替える（公開パックを管理できる元のアカウントへ戻すため）
    /// iCloud に userId が無いと分かったら、仮の userId を正式にして iCloud へ保存する
    private func observeICloudUserId() {
        iCloudObserver = NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: NSUbiquitousKeyValueStore.default,
            queue: .main
        ) { [weak self] note in
            let reason = note.userInfo?[NSUbiquitousKeyValueStoreChangeReasonKey] as? Int
            MainActor.assumeIsolated {
                self?.handleICloudChange(isInitialSync: reason == NSUbiquitousKeyValueStoreInitialSyncChange)
            }
        }
    }

    private func handleICloudChange(isInitialSync: Bool) {
        switch AzukiUserIdentifier.resolveICloudChange(keychain: keychain,
                                                      isInitialSync: isInitialSync) {
        case .switched(let restoredId):
            switchUserId(to: restoredId)
        case .finalized, .unchanged:
            break
        }
        isUserIdConfirmed = AzukiUserIdentifier.isConfirmed(keychain: keychain)
        startLegacyUserIdCheckIfNeeded()
    }

    /// 前の userId 向けのトークンは捨て、切り替え先の userId で次の通信時にサーバーから取り直す
    private func switchUserId(to newId: String) {
        AzukiApi.shared.clearAuthenticationStateForUserReset()
        userId = newId
    }

    private func startLegacyUserIdCheckIfNeeded() {
        guard legacyCheckTask == nil, AzukiUserIdentifier.legacyCandidate(keychain: keychain) != nil else { return }
        legacyCheckTask = Task { [weak self] in
            await self?.checkLegacyUserId()
            self?.legacyCheckTask = nil
        }
    }

    /// 旧版で作られた userId（iCloud の元の userId と違うもの）に、切り替えると失う状態が無いかをサーバーで確かめる
    /// 公開中のパックがあれば、この端末はいまの userId を使い続ける（公開の取り消しなどは作者の認証が要るため）
    /// 無ければ iCloud の元の userId へ切り替える
    /// 通信できなければ判断を保留し、次の起動時や公開・取り込みの前にもう一度確かめる（その間は userId を未確定として扱う）
    private func checkLegacyUserId() async {
        guard AzukiUserIdentifier.legacyCandidate(keychain: keychain) != nil else { return }
        let currentId = userId
        do {
            // 認証トークンもここで取り直すので、続く公開パックの確認より先に呼ぶ
            try await AzukiApi.shared.authenticate(userId: currentId)
            guard userId == currentId else { return }
            let published = try await AzukiApi.shared.fetchMyPublishedPacks()
            guard userId == currentId else { return }
            if published.isEmpty == false {
                keepLegacyUserId()
                return
            }
            // 失う状態が無いので、元の userId へ切り替える
            if let restoredId = AzukiUserIdentifier.adoptLegacyCandidate(keychain: keychain) {
                switchUserId(to: restoredId)
            }
            isUserIdConfirmed = AzukiUserIdentifier.isConfirmed(keychain: keychain)
        } catch {
            // 判断を保留する
        }
    }

    private func keepLegacyUserId() {
        AzukiUserIdentifier.keepLegacyUserId(keychain: keychain)
        isUserIdConfirmed = AzukiUserIdentifier.isConfirmed(keychain: keychain)
    }

    /// 公開・取り込みの前に呼び、userId が確定しているか確かめる
    /// 仮の userId なら iCloud の同期を促して、元の userId が届く（切り替え）か初回同期で無いと分かる（確定）のを少し待つ
    /// - Returns: 確定していれば true。待っても確定しなければ false（呼び出し側は始めずに、再試行できる案内を出す）
    func ensureConfirmedUserId(timeout: TimeInterval = 5) async -> Bool {
        if isUserIdConfirmed { return true }
        let deadline = Date().addingTimeInterval(timeout)
        if AzukiUserIdentifier.legacyCandidate(keychain: keychain) != nil {
            // 旧版で作られた userId は、サーバーで確かめ終わるのを期限まで待つ
            // 期限を過ぎたら未確定として返す（確認は裏で続け、終われば isUserIdConfirmed に反映される）
            startLegacyUserIdCheckIfNeeded()
            while legacyCheckTask != nil, Date() < deadline {
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
            return isUserIdConfirmed
        }
        while Date() < deadline {
            NSUbiquitousKeyValueStore.default.synchronize()
            // 通知を待たずに正式なキーの到着も確かめる（届いていれば切り替える）
            handleICloudChange(isInitialSync: false)
            if isUserIdConfirmed { return true }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        return isUserIdConfirmed
    }

    /// userId が欠けていれば再発行してKeychainへ保存する
    /// - Returns: 確実にKeychainへ保存された最新のuserId
    @discardableResult
    func regenerateUserIdIfNeeded() -> String {
        // Keychain削除後などで空文字になった場合に備え、ここで新規発行する
        if userId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let regeneratedId = AzukiUserIdentifier.loadOrCreate(keychain: keychain).userId
            isUserIdConfirmed = AzukiUserIdentifier.isConfirmed(keychain: keychain)
            // 発行直後にPublished経由でUIへ流すため、メモリ上も更新しておく
            userId = regeneratedId
        }
        return userId
    }

    #if DEBUG
    /// Keychainに保存されたユーザーIDを削除して初期状態に戻す（デバッグ専用）
    func deleteUserIdForDebug() {
        // ここでは再発行せずに純粋な初期状態へ戻す
        AzukiUserIdentifier.delete(keychain: keychain)
        // デバッグでuserIdを空にすると旧ユーザー向けのアクセストークンが残ってしまうため、
        // サーバーの認証エラーを避ける目的でアクセストークンとリフレッシュトークンも破棄する
        AzukiApi.shared.clearAuthenticationStateForUserReset()
        // Keychain にキャッシュされた App Attest 証明書も破棄し、次回アクセス時に再 Attest させる
        AzukiApi.shared.invalidateDeviceIdentityForDebug()
        // Publishedを通じてUIへ即座に反映させるため空文字を反映
        userId = ""
    }

    /// デバッグ専用: userId を指定値へ切り替える（例: 管理者アカウントへ戻す）。
    /// トークンは元ユーザー向けの古い値なので、削除時と同様にクリア・再認証させる。
    func setUserIdForDebug(_ id: String) {
        let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false else { return }
        AzukiUserIdentifier.set(trimmed, keychain: keychain)
        isUserIdConfirmed = true
        // 直前ユーザーの認証状態が混ざらないようにクリアする
        AzukiApi.shared.clearAuthenticationStateForUserReset()
        AzukiApi.shared.invalidateDeviceIdentityForDebug()
        // UIへ即反映
        userId = trimmed
    }
    #endif
}

/// azuki-apiがユーザーを一意に判定するためのIDを管理するヘルパ
private enum AzukiUserIdentifier {
    fileprivate static let storageKey = "azuki.api.userId"

    /// 仮の userId であることの印（Keychain）。値があれば、まだ iCloud の正式なキーへ保存していない仮の userId
    /// 新端末の初回起動で iCloud の値が届く前に発行したもの。後から iCloud の元の userId が届けばそちらへ切り替える
    /// 仮の userId のうちは公開・取り込みを始めさせないので、仮の userId が公開パックを持つことはない
    fileprivate static let provisionalKey = "azuki.api.userId.provisional"
    private static let unconfirmedValue = "1"
    /// 仮の userId を iCloud に控えておくキー（正式なキー storageKey とは別）
    /// 正式なキーへ書くと、同期が遅れているだけの元の userId を上書きして失うため、こちらへ控える
    /// 端末故障などで仮のまま失っても、同じ Apple ID の新端末で復元できるようにする
    fileprivate static let provisionalBackupKey = "azuki.api.userId.provisionalBackup"
    /// 旧版で作られた userId から切り替える候補（Keychain）。値があれば、サーバーで切り替えてよいか確かめるまで userId を未確定として扱う
    private static let legacyCandidateKey = "azuki.api.userId.legacyCandidate"
    /// 旧版で作られた userId を使い続けると決めたときの候補（Keychain）。同じ候補なら次から確かめない
    private static let legacyKeptKey = "azuki.api.userId.legacyKept"

    /// userId を解決する。優先順位は以下（端末故障後も同じ Apple ID で復元できるようにする）:
    ///   1. Keychain にあればそれを採用（現役の公開パック・トークンとの整合を最優先）。
    ///      このとき iCloud 側が未設定なら iCloud にも写して、既存ユーザーも次回以降復元可能にする。
    ///      iCloud に別の userId があれば、切り替え候補として控える（markLegacyCandidate）。
    ///      旧版は iCloud の同期前に新しい userId を発行して Keychain を優先していたため、元の userId が後から届いても使えずにいた端末を救う。
    ///      ただし、いまの userId に公開中のパックがあれば切り替えない（iCloud 対応より前から複数端末で別々のアカウントを使っていた場合）。
    ///      その確認はサーバーが要るので、ここでは切り替えず、UserIdStore.checkLegacyUserId で行う。
    ///      ただし仮の userId なら iCloud の正式なキーへは写さない。正式なキーに別の userId があれば、そちらが元のアカウントなので切り替える。
    ///   2. Keychain に無く iCloud の正式なキーにあれば、それを採用して Keychain へ書き戻す（機種変更後の復元）。
    ///   3. 正式なキーに無く控えのキーにあれば、それを仮の userId として採用する（仮のまま端末を替えた場合）。
    ///   4. どれにも無ければ新規 UUID を生成し、仮の userId として Keychain と iCloud の控えのキーに保存する。
    ///      iCloud の同期が初回起動に間に合っていないだけかもしれないので、正式なキーには書かない。
    /// 仮の userId を正式にするのは、iCloud の初回同期の通知で正式なキーが無いと確かめられたときだけ（resolveICloudChange）。
    /// 起動回数や経過時間では判断しない（同期が遅れているだけのこともあるため）。
    /// - Parameters:
    ///   - keychain: アプリ再インストール後も維持したい本来の保存先
    ///   - iCloud: 端末をまたいで userId を引き継ぐための iCloud Key-Value Store
    /// - Returns: APIへ渡すuserIdと、iCloud の userId へ切り替えたか
    static func loadOrCreate(keychain: KeychainStorage,
                             iCloud: ICloudKeyValueStore = ICloudKeyValueStore()) -> (userId: String, didSwitchToICloud: Bool) {
        // 1. Keychain 優先
        if let storedInKeychain = keychain.loadString(forKey: storageKey), storedInKeychain.isEmpty == false {
            let storedInICloud = iCloud.loadString(forKey: storageKey)
            if isUnconfirmed(keychain: keychain) {
                if let storedInICloud {
                    if storedInICloud != storedInKeychain {
                        // 前回の起動後に iCloud の元の userId が届いていた → 元のアカウントへ戻す
                        adopt(storedInICloud, keychain: keychain)
                        return (storedInICloud, true)
                    }
                    // 正式なキーと同じなら正式にする（印だけ外す）
                    keychain.deleteItem(forKey: provisionalKey)
                    return (storedInKeychain, false)
                }
                // まだ判断できないので仮のまま使う（正式なキーには書かない）
                backUpProvisional(storedInKeychain, iCloud: iCloud)
                return (storedInKeychain, false)
            }
            // 旧版で作られた userId が iCloud の元の userId と違う → 切り替えてよいかは後でサーバーで確かめる
            markLegacyCandidate(current: storedInKeychain, storedInICloud: storedInICloud,
                                keychain: keychain)
            // 既存ユーザーの移行: iCloud 未設定なら写しておく（次回以降の復元に備える）
            if storedInICloud == nil {
                iCloud.saveString(storedInKeychain, forKey: storageKey)
            }
            return (storedInKeychain, false)
        }
        // 2. iCloud からの復元（機種変更・端末故障後の新端末など）
        if let storedInICloud = iCloud.loadString(forKey: storageKey), storedInICloud.isEmpty == false {
            keychain.saveString(storedInICloud, forKey: storageKey)
            return (storedInICloud, false)
        }
        // 3. 仮のまま控えていた userId の復元（正式なキーが後から届けば切り替えられるよう、仮のまま扱う）
        if let backedUp = iCloud.loadString(forKey: provisionalBackupKey) {
            keychain.saveString(backedUp, forKey: storageKey)
            keychain.saveString(unconfirmedValue, forKey: provisionalKey)
            return (backedUp, false)
        }
        // 4. 新規発行 → 仮の userId として Keychain と控えのキーに保存（正式なキーにはまだ書かない）
        let newId = UUID().uuidString.lowercased()
        keychain.saveString(newId, forKey: storageKey)
        keychain.saveString(unconfirmedValue, forKey: provisionalKey)
        backUpProvisional(newId, iCloud: iCloud)
        return (newId, false)
    }

    enum ProvisionalResolution {
        /// iCloud の元の userId へ切り替えた
        case switched(String)
        /// iCloud に userId が無いと分かり、仮の userId を正式にした
        case finalized
        /// 何もしなかった（同じ userId・まだ判断できない）
        case unchanged
    }

    /// iCloud の変更通知を受けたときに、iCloud の元の userId へ切り替えるか、仮の userId を正式にするかを決める
    /// - 仮の userId：元の userId が届けば切り替え、初回同期でも無ければ正式にする
    /// - 確定済みの userId（旧版で作られたもの）：元の userId が別に届けば切り替え候補として控える（loadOrCreate と同じ判断）
    /// - Parameters:
    ///   - isInitialSync: 初回同期の通知か。初回同期を終えても正式なキーに無いときだけ、本当に無いとみなして正式にする
    static func resolveICloudChange(keychain: KeychainStorage,
                                    iCloud: ICloudKeyValueStore = ICloudKeyValueStore(),
                                    isInitialSync: Bool) -> ProvisionalResolution {
        guard let current = keychain.loadString(forKey: storageKey), current.isEmpty == false else {
            return .unchanged
        }
        guard isUnconfirmed(keychain: keychain) else {
            markLegacyCandidate(current: current, storedInICloud: iCloud.loadString(forKey: storageKey),
                                keychain: keychain)
            return .unchanged
        }
        if let storedInICloud = iCloud.loadString(forKey: storageKey) {
            if storedInICloud != current {
                // 仮の userId は公開パックを持たない（公開を止めている）ので、いつも切り替える
                adopt(storedInICloud, keychain: keychain)
                return .switched(storedInICloud)
            }
            // 同じ値なら既に保存済み（印だけ外す）
            keychain.deleteItem(forKey: provisionalKey)
            return .finalized
        }
        if isInitialSync {
            // 初回同期が終わっても正式なキーが無い → 元の userId は無いので、仮の userId を正式にする
            iCloud.saveString(current, forKey: storageKey)
            keychain.deleteItem(forKey: provisionalKey)
            return .finalized
        }
        return .unchanged
    }

    /// まだ確定していない仮の userId か
    private static func isUnconfirmed(keychain: KeychainStorage) -> Bool {
        keychain.loadString(forKey: provisionalKey) == unconfirmedValue
    }

    /// userId が確定しているか（仮の userId でなく、旧版の userId の切り替え確認待ちでもない）
    static func isConfirmed(keychain: KeychainStorage) -> Bool {
        !isUnconfirmed(keychain: keychain) && legacyCandidate(keychain: keychain) == nil
    }

    /// 旧版で作られた userId から切り替える候補（iCloud の元の userId）。サーバーでの確認待ちのときだけ値がある
    static func legacyCandidate(keychain: KeychainStorage) -> String? {
        keychain.loadString(forKey: legacyCandidateKey)
    }

    /// 確定済みの userId が iCloud の userId と違えば、切り替え候補として控える
    /// 同じ候補で使い続けると決めたあとは控えない
    private static func markLegacyCandidate(current: String,
                                            storedInICloud: String?,
                                            keychain: KeychainStorage) {
        guard let storedInICloud, storedInICloud != current,
              keychain.loadString(forKey: legacyKeptKey) != storedInICloud else {
            keychain.deleteItem(forKey: legacyCandidateKey)
            return
        }
        keychain.saveString(storedInICloud, forKey: legacyCandidateKey)
    }

    /// サーバーで確かめて失う状態が無かったので、切り替え候補の userId を採用する
    static func adoptLegacyCandidate(keychain: KeychainStorage) -> String? {
        guard let candidate = legacyCandidate(keychain: keychain) else { return nil }
        adopt(candidate, keychain: keychain)
        return candidate
    }

    /// いまの userId を使い続けると決めた（同じ候補では、次から確かめない）
    static func keepLegacyUserId(keychain: KeychainStorage) {
        guard let candidate = legacyCandidate(keychain: keychain) else { return }
        keychain.saveString(candidate, forKey: legacyKeptKey)
        keychain.deleteItem(forKey: legacyCandidateKey)
    }

    /// iCloud の userId を採用する（それまでの userId を捨てる）
    private static func adopt(_ id: String, keychain: KeychainStorage) {
        keychain.saveString(id, forKey: storageKey)
        keychain.deleteItem(forKey: provisionalKey)
        keychain.deleteItem(forKey: legacyCandidateKey)
    }

    /// 仮の userId を iCloud の控えのキーへ保存する（既に控えがあれば上書きしない。別端末の仮の userId を消さないため）
    private static func backUpProvisional(_ id: String, iCloud: ICloudKeyValueStore) {
        if iCloud.loadString(forKey: provisionalBackupKey) == nil {
            iCloud.saveString(id, forKey: provisionalBackupKey)
        }
    }

    #if DEBUG
    /// 保存されたユーザーIDを削除する（デバッグ専用）。
    /// Keychain だけ消しても iCloud から復元されてしまうため、iCloud 側も削除する。
    /// - Parameters:
    ///   - keychain: 削除先となるKeychain
    ///   - iCloud: 削除先となる iCloud Key-Value Store
    static func delete(keychain: KeychainStorage,
                       iCloud: ICloudKeyValueStore = ICloudKeyValueStore()) {
        // SecItemDeleteに任せ、存在しない場合でもエラーとしない
        keychain.deleteItem(forKey: storageKey)
        keychain.deleteItem(forKey: provisionalKey)
        keychain.deleteItem(forKey: legacyCandidateKey)
        keychain.deleteItem(forKey: legacyKeptKey)
        iCloud.removeValue(forKey: storageKey)
        iCloud.removeValue(forKey: provisionalBackupKey)
    }

    /// 指定した userId を強制的に設定する（デバッグ専用）。
    /// 管理者アカウント（サンプル公開の運用者）へ戻す等に使う。Keychain と iCloud の両方へ書く。
    /// - Parameters:
    ///   - id: 設定したい userId
    ///   - keychain: 保存先Keychain
    ///   - iCloud: 保存先 iCloud Key-Value Store
    static func set(_ id: String,
                    keychain: KeychainStorage,
                    iCloud: ICloudKeyValueStore = ICloudKeyValueStore()) {
        keychain.saveString(id, forKey: storageKey)
        keychain.deleteItem(forKey: provisionalKey)
        keychain.deleteItem(forKey: legacyCandidateKey)
        iCloud.saveString(id, forKey: storageKey)
    }
    #endif

}
