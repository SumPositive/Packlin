#if DEBUG
// 実際のiCloudに接続せず、編集権と復元前後のデータを検証する
import Foundation
import CloudKit
import SwiftData
import Testing
@testable import Packlin

@MainActor
struct DebugCloudSyncTests {
    // 認証が必要な場合だけ、閲覧画面から端末利用への切り替えを案内する
    @Test("サインアウトと認証切れを通信断やアカウント変更と区別する")
    func signInRequired() {
        #expect(DebugCloudSync.requiresSignIn(DebugCloudError.noAccount))
        #expect(DebugCloudSync.requiresSignIn(CKError(.notAuthenticated)))
        #expect(!DebugCloudSync.requiresSignIn(DebugCloudError.account))
        #expect(!DebugCloudSync.requiresSignIn(DebugCloudError.temporarilyUnavailable))
        #expect(!DebugCloudSync.requiresSignIn(DebugCloudError.restricted))
        #expect(!DebugCloudSync.requiresSignIn(CKError(.networkUnavailable)))
        #expect(!DebugCloudSync.requiresSignIn(CKError(.networkFailure)))
    }

    // 保存結果の応答を失い、再送中に最初の保存が確定しても追加入力を送信できる
    @Test("自端末が送信した一覧に限り新しい変更タグを受け入れる")
    func confirmLostResponse() throws {
        typealias Session = DebugCloudSync.Session
        var state = Session(account: "A", owner: "phone", changeTag: "1")
        let first = Data("pack-3".utf8)
        let retry = Data("pack-5".utf8)
        state.trackWrite(first)
        state.trackWrite(retry)
        let data = try JSONEncoder().encode(state)
        let restored = try JSONDecoder().decode(Session.self, from: data)
        for manifest in [first, retry] {
            let confirmed = try #require(restored.confirmedWrite(account: "A", owner: "phone", tag: "2", manifest: manifest))
            #expect(confirmed.permitsWrite(account: "A", owner: "phone", tag: "2"))
            #expect(confirmed.sentDigests == nil)
            #expect(confirmed.manualWorkID == nil)
        }
        #expect(restored.confirmedWrite(account: "B", owner: "phone", tag: "2", manifest: first) == nil)
        #expect(restored.confirmedWrite(account: "A", owner: "tablet", tag: "2", manifest: first) == nil)
        #expect(restored.confirmedWrite(account: "A", owner: "", tag: "2", manifest: first) == nil)
        #expect(restored.confirmedWrite(account: "A", owner: "phone", tag: "1", manifest: first) == nil)
        #expect(restored.confirmedWrite(account: "A", owner: "phone", tag: "2", manifest: nil) == nil)
        #expect(restored.confirmedWrite(account: "A", owner: "phone", tag: "2", manifest: Data()) == nil)
    }

    // 明示的に開始したオフライン編集だけが再起動後もマージ対象になる
    @Test("手動オフライン編集と通常の復帰を区別する")
    func manualOfflineOnly() throws {
        typealias Session = DebugCloudSync.Session
        let id = UUID()
        let manual = Session(account: "A", owner: "", changeTag: "1", offlineID: id)
        let data = try JSONEncoder().encode(manual)
        let restored = try JSONDecoder().decode(Session.self, from: data)
        #expect(restored.manualWorkID == id)
        #expect(!restored.permitsWrite(account: "A", owner: "", tag: "1"))
        let editing = Session(account: "A", owner: "phone", changeTag: "1")
        let released = Session(account: "A", owner: "", changeTag: "2")
        let checking = Session(account: "A", owner: "phone", changeTag: "1", checkingRelease: true)
        for state in [editing, released, checking, editing.readOnly()] {
            #expect(state.manualWorkID == nil)
        }
        #expect(editing.readOnly().hasLocalWork)
        #expect(!editing.readOnly().permitsWrite(account: "A", owner: "phone", tag: "1"))
    }

    // 旧版の自動復帰や保存結果の確認待ちでは比較元があってもマージしない
    @Test("旧版の作業ファイルを手動編集と誤認しない")
    func legacySessions() throws {
        typealias Session = DebugCloudSync.Session
        let id = UUID()
        let manual = #"{"account":"A","owner":"","changeTag":"1","offlineID":"\#(id.uuidString)"}"#
        let restored = try JSONDecoder().decode(Session.self, from: Data(manual.utf8))
        #expect(restored.manualWorkID == id)
        let automatic = Session(account: "A", owner: "", changeTag: "1", offlineID: id, automaticResume: true)
        let parked = Session(account: "A", owner: "", changeTag: "1", offlineID: id, parked: true)
        let pending = Session(account: "A", owner: "", changeTag: "1", offlineID: id, pendingID: UUID())
        let recovery = Session(account: "A", owner: "", changeTag: "1", offlineID: id, recovery: "uncertain")
        for state in [automatic, parked, pending, recovery] {
            #expect(state.manualWorkID == nil)
            #expect(state.hasLocalWork)
        }
    }

    // 端末内の一時ストアで新規作成と修正の復帰条件を確認する
    @Test("AIの修正待ちは同期後も同じ内容のパックにだけ戻す")
    func resumeAIRequest() throws {
        let store = try container()
        let context = store.mainContext
        let create = ExternalPackInbox.SuspendedRequest(packID: nil, source: nil, requestID: nil)
        let newTarget = try create.resolve(in: context)
        #expect(newTarget == nil)
        let pack = M1Pack(name: "沖縄旅行")
        context.insert(pack)
        try context.save()
        let pending = ExternalPackInbox.SuspendedRequest(packID: pack.id, source: pack.exportRepresentation(),
                                                         requestID: UUID())
        let target = try pending.resolve(in: context)
        #expect(target === pack)
        pack.name = "変更後"
        try context.save()
        #expect(throws: ExternalPack.Failure.reference) { _ = try pending.resolve(in: context) }
        context.delete(pack)
        try context.save()
        #expect(throws: ExternalPack.Failure.reference) { _ = try pending.resolve(in: context) }
    }

    // 同期後に一覧へ戻すときは古い参照も消す
    @Test("同期データの置き換えで画面と絞り込みをリセットする")
    func resetAfterCloudReplacement() {
        let navigation = NavigationStore()
        navigation.path.append(AppDestination.groupList(packID: "pack"))
        navigation.path.append(AppDestination.itemList(packID: "pack", groupID: "group"))
        navigation.browseFilter.keyword = "旅行"
        navigation.resetAfterCloudReplacement()
        #expect(navigation.path.isEmpty)
        #expect(!navigation.browseFilter.isActive)
    }

    // 添付ファイルと直接保存の切り替え、旧形式の読み込みを確認する
    @Test("小さいデータは直接保存し、旧形式の添付ファイルも読める")
    func storageFormats() throws {
        #expect(DebugCloudSync.usesInlineData(byteCount: 524288))
        #expect(!DebugCloudSync.usesInlineData(byteCount: 524289))
        let record = CKRecord(recordType: "PacklinLibrary")
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let original = UndoStackService.Snapshot(packs: [])
        let data = try JSONEncoder().encode(original)
        try data.write(to: file)
        record["version"] = "1" as CKRecordValue
        record["payload"] = CKAsset(fileURL: file)
        #expect(try DebugCloudSync.decodeSnapshot(record) == original)
        record["version"] = "2" as CKRecordValue
        #expect(throws: DebugCloudError.self) { _ = try DebugCloudSync.decodeSnapshot(record) }
        record["packData"] = data as NSData
        #expect(try DebugCloudSync.decodeSnapshot(record) == original)
    }

    // 送信結果が不明なレコードは、一覧が別の版へ進んでから照合する
    @Test("一覧に載らなかったパックレコードだけを片付け、確定済みの一覧にあるものは削除しない")
    func orphanCleanup() {
        var cleanup = DebugCloudPacks.Cleanup()
        cleanup.stage(["pack-new", "pack-old"], baseTag: "t1")
        // 同じ版のままなら、遅れて保存が成立する可能性があるため残す
        #expect(cleanup.sweep(manifest: ["pack-old"], tag: "t1").isEmpty)
        #expect(cleanup.staged.count == 1)
        // 保存が成立していれば、載った新規分は残し、外れた旧レコードだけを削除する
        var landed = cleanup
        #expect(landed.sweep(manifest: ["pack-new"], tag: "t2") == ["pack-old"])
        #expect(landed.staged.isEmpty)
        // 保存が成立せず他の版へ進んだ場合は、載らなかった新規分を削除する
        #expect(cleanup.sweep(manifest: ["pack-old"], tag: "t2") == ["pack-new"])
        // 削除を確認できた名前だけを記録から外す
        cleanup.deleted(["pack-new"])
        #expect(cleanup.isEmpty)
    }

    @Test("拒否が確定した送信と確定後の旧レコードは削除対象にし、一覧にあるものは除く")
    func discardedRecords() {
        var cleanup = DebugCloudPacks.Cleanup()
        cleanup.stage(["pack-a", "pack-b"], baseTag: nil)
        cleanup.confirm(["pack-a"])
        #expect(cleanup.staged == [.init(names: ["pack-b"], baseTag: nil)])
        cleanup.discard(["pack-b", "pack-b"])
        #expect(cleanup.staged.isEmpty)
        #expect(cleanup.trash == ["pack-b"])
        #expect(cleanup.sweep(manifest: ["pack-b"], tag: "t1").isEmpty)
        #expect(cleanup.isEmpty)
    }

    private func container() throws -> ModelContainer {
        try ModelContainer(for: M1Pack.self, M2Group.self, M3Item.self,
                           configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
    }

    // 同じデータを作り直しても未変更のパックは送信対象にしない
    @Test("変更・追加したパックだけを送り、削除時は一覧から外す")
    func changedPacks() throws {
        let store = try container()
        let context = store.mainContext
        let history = UndoStackService()
        let trip = M1Pack(name: "旅行", order: 0)
        let work = M1Pack(name: "出張", order: 1000)
        context.insert(trip)
        context.insert(work)
        let item = M3Item(name: "傘", parent: trip.groupForNewItem())
        context.insert(item)
        try context.save()
        let first = try DebugCloudPacks(snapshot: history.cloudSnapshot(context), previous: [])
        #expect(first.uploads.count == 2)
        let head = CKRecord(recordType: "PacklinLibrary")
        head["version"] = "3" as CKRecordValue
        head["manifest"] = try JSONEncoder().encode(first.entries) as NSData
        let previous = try DebugCloudPacks.index(head)
        // 編集ロックを導入した形式4でも既存のパック一覧を引き継ぐ
        head["version"] = "4" as CKRecordValue
        #expect(try DebugCloudPacks.index(head) == previous)
        let unchanged = try DebugCloudPacks(snapshot: history.cloudSnapshot(context), previous: previous)
        #expect(unchanged.uploads.isEmpty && unchanged.removed.isEmpty)
        item.check = true
        let edited = try DebugCloudPacks(snapshot: history.cloudSnapshot(context), previous: previous)
        #expect(edited.uploads.count == 1)
        #expect(edited.removed == [previous[0]])
        #expect(edited.entries[1] == previous[1])
        context.delete(work)
        try context.save()
        let deleted = try DebugCloudPacks(snapshot: history.cloudSnapshot(context), previous: edited.entries)
        #expect(deleted.uploads.isEmpty)
        #expect(deleted.removed == [previous[1]])
        context.insert(M1Pack(name: "登山", order: 2000))
        let added = try DebugCloudPacks(snapshot: history.cloudSnapshot(context), previous: deleted.entries)
        #expect(added.uploads.count == 1 && added.removed.isEmpty)
    }

    @Test("通常の更新では編集権を奪えない")
    func lockHandoff() {
        // ロック元以外は空き状態になるまで取得できない
        #expect(!DebugCloudSync.canClaim(owner: "phone", pending: nil))
        #expect(!DebugCloudSync.canClaim(owner: "phone", pending: "tablet"))
        #expect(DebugCloudSync.canClaim(owner: "", pending: nil))
        #expect(DebugCloudSync.canClaim(owner: "phone", pending: "phone"))
    }

    // 確認前後でアカウントや保存内容が変わった場合は再確認が必要
    @Test("強制切り替えは確認したアカウントと変更タグに限る")
    func confirmedTakeover() {
        let action = DebugCloudSync.Action.takeOver(account: "A", tag: "1")
        #expect(action.confirmsTakeover(account: "A", tag: "1"))
        #expect(!action.confirmsTakeover(account: "B", tag: "1"))
        #expect(!action.confirmsTakeover(account: "A", tag: "2"))
        #expect(!DebugCloudSync.Action.resume.confirmsTakeover(account: "A", tag: "1"))
        #expect(!DebugCloudSync.Action.take.confirmsTakeover(account: "A", tag: "1"))
        let previous = DebugCloudSync.Session(account: "A", owner: "phone", changeTag: "1")
        #expect(!previous.permitsWrite(account: "A", owner: "tablet", tag: "2"))
    }

    @Test("変更がなくても編集権の取得と解放は保存する")
    func ownerOnlyUpdate() {
        #expect(DebugCloudSync.needsUpdate(contentChanged: false, owner: "phone", nextOwner: ""))
        #expect(DebugCloudSync.needsUpdate(contentChanged: false, owner: "", nextOwner: "tablet"))
        #expect(!DebugCloudSync.needsUpdate(contentChanged: false, owner: "phone", nextOwner: "phone"))
        #expect(DebugCloudSync.needsUpdate(contentChanged: true, owner: "phone", nextOwner: "phone"))
    }

    @Test("同じアカウント・編集権・変更タグがそろった端末だけ保存できる")
    func owner() {
        let session = DebugCloudSync.Session(account: "A", owner: "phone", changeTag: "1")
        #expect(session.permitsWrite(account: "A", owner: "phone", tag: "1"))
        #expect(!session.permitsWrite(account: "A", owner: "tablet", tag: "1"))
        #expect(!session.permitsWrite(account: "A", owner: "phone", tag: "2"))
        #expect(!session.permitsWrite(account: "B", owner: "phone", tag: "1"))
        let reader = DebugCloudSync.Session(account: "A", owner: "", changeTag: "1")
        #expect(!reader.permitsWrite(account: "A", owner: "", tag: "1"))
    }

    // 閲覧中に保存処理が走っても元データと次の閲覧には影響しない
    @Test("閲覧モードの変更は端末のパックにも次の閲覧にも残らない")
    func previewIsolation() throws {
        let source = try container()
        let history = UndoStackService()
        let pack = M1Pack(name: "旅行")
        source.mainContext.insert(pack)
        source.mainContext.insert(M3Item(name: "傘", order: 1000, parent: pack.groupForNewItem()))
        try source.mainContext.save()
        let snapshot = try history.cloudSnapshot(source.mainContext)
        let preview = try CloudPreviewLibrary(snapshot: snapshot)
        let context = preview.container.mainContext
        let item = try #require(try context.fetch(FetchDescriptor<M3Item>()).first)
        item.check.toggle()
        try context.save()
        #expect(try preview.history.cloudSnapshot(context) != snapshot)
        #expect(try history.cloudSnapshot(source.mainContext) == snapshot)
        let reopened = try CloudPreviewLibrary(snapshot: snapshot)
        #expect(try reopened.history.cloudSnapshot(reopened.container.mainContext) == snapshot)
    }

    @Test("同期でID、タグ、順序、進捗を復元し、古いUndoを消す")
    func transfer() throws {
        let source = try container()
        let destination = try container()
        let history = UndoStackService()
        let pack = M1Pack(name: "旅行")
        source.mainContext.insert(pack)
        pack.classifyMode = .tag
        let group = pack.groupForNewItem()
        source.mainContext.insert(M3Item(name: "シャツ", check: true, stock: 2, need: 2,
                                        weight: 110, tags: ["衣類"], order: 2000, parent: group))
        source.mainContext.insert(M3Item(name: "傘", order: 1000, parent: group))
        try source.mainContext.save()
        let snapshot = try history.cloudSnapshot(source.mainContext)
        let data = try JSONEncoder().encode(snapshot)
        let decoded = try JSONDecoder().decode(UndoStackService.Snapshot.self, from: data)
        let context = destination.mainContext
        history.perform(context: context) { context.insert(M1Pack(name: "旧パック")) }
        try context.save()
        #expect(history.canUndo)
        try history.installCloudSnapshot(decoded, in: context)
        #expect(try history.cloudSnapshot(context) == snapshot)
        #expect(!history.canUndo && !history.canRedo)

        // 壊れたデータは置き換え前に拒否し、全件削除は正しく反映する
        let duplicate = UndoStackService.Snapshot(packs: snapshot.packs + snapshot.packs)
        #expect(throws: DebugCloudError.self) {
            try history.installCloudSnapshot(duplicate, in: context)
        }
        #expect(try history.cloudSnapshot(context) == snapshot)
        try history.installCloudSnapshot(.init(packs: []), in: context)
        #expect(try history.cloudSnapshot(context).packs.isEmpty)
    }
}
#endif
