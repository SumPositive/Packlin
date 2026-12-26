#if DEBUG
// 手動オフライン編集中の三者比較を、通信や実データなしで検証する
import Foundation
import Testing
@testable import Packlin

struct DebugCloudMergeTests {
    private typealias Snapshot = UndoStackService.Snapshot
    private typealias Pack = Snapshot.Pack
    private typealias Group = Pack.Group
    private typealias Item = Group.Item

    private func item(_ id: String = "i", name: String = "シャツ", need: Int = 1, tags: [String] = []) -> Item {
        Item(id: id, order: 0, name: name, memo: "", check: false, stock: 0, need: need, weight: 0, tags: tags)
    }

    private func data(_ items: [Item]?, name: String = "旅行", groupID: String = "g") -> Snapshot {
        let groups = items.map { [Group(id: groupID, order: 0, name: "衣類", memo: "", items: $0)] } ?? []
        return Snapshot(packs: [Pack(id: "p", order: 0, name: name, memo: "", createdAt: Date(timeIntervalSince1970: 1),
                                     classifyModeRaw: nil, tagModeGroupID: nil, publishedId: "public", groups: groups)])
    }

    @Test("別々の項目の変更と追加を両方取り込み、削除を反映する")
    func independentChanges() throws {
        let base = data([item(), item("deleted")])
        let local = data([item(name: "長袖", tags: ["冬"]), item("left")])
        let cloud = data([item(need: 3, tags: ["旅行"]), item("deleted"), item("right")])
        let merge = try DebugCloudMerge(base: base, local: local, cloud: cloud)
        let expected = data([item(name: "長袖", need: 3, tags: ["旅行", "冬"]), item("left"), item("right")])
        #expect(merge.snapshot == expected)
        #expect(!merge.keptBoth)
    }

    @Test("パック・グループ・アイテムの削除は反対側が変更していない場合だけ反映する")
    func deletion() throws {
        let base = data([item()])
        let edited = data([item(need: 2)])
        for removed in [Snapshot(packs: []), data(nil), data([])] {
            for other in [base, removed, edited] {
                let expected = other == edited ? edited : removed
                #expect(try DebugCloudMerge(base: base, local: removed, cloud: other).snapshot == expected)
                #expect(try DebugCloudMerge(base: base, local: other, cloud: removed).snapshot == expected)
            }
        }
    }

    // オフライン編集中に別端末が名前だけを変更しても、端末側の数量を巻き戻さない
    @Test("編集権の再取得時に未送信の数量と他端末の変更を両方残す")
    func unsentQuantity() throws {
        let base = data([item()])
        let local = data([item(need: 3)])
        let cloud = data([item(name: "長袖")])
        let result = try DebugCloudMerge(base: base, local: local, cloud: cloud)
        #expect(result.snapshot == data([item(name: "長袖", need: 3)]))
        // 空の状態から同じIDのパックを追加した場合は双方を残す
        let legacy = try DebugCloudMerge(base: Snapshot(packs: []), local: local, cloud: cloud)
        #expect(legacy.keptBoth)
        #expect(legacy.snapshot.packs.flatMap(\.groups).flatMap(\.items).map(\.need).sorted() == [1, 3])
        try legacy.snapshot.validateCloudIDs()
    }

    // 送信に失敗してから両端末でさらに編集しても、反映した変更を二重に複製しない
    @MainActor
    @Test("マージ送信待ちから復帰し、他端末の再編集と端末の追加入力を残す")
    func retryAfterMergeFailure() throws {
        typealias Work = DebugCloudSync.OfflineWork
        let original = data([item()])
        let server = data([item(name: "長袖")])
        let installed = data([item(name: "長袖", need: 3)])
        let local = data([item(name: "長袖", need: 5)])
        let remote = data([item(name: "半袖")])
        let work = Work(account: "A", base: original, installed: installed, server: server, applied: true)
        let restored = try JSONDecoder().decode(Work.self, from: JSONEncoder().encode(work))
        #expect(restored.base == original)
        let base = restored.comparisonBase(local: local, cloud: remote)
        #expect(base == server)
        let merged = try DebugCloudMerge(base: base, local: local, cloud: remote)
        #expect(merged.snapshot == data([item(name: "半袖", need: 5)]))
        #expect(!merged.keptBoth)
        // 送信だけ成功していた場合は、端末で追加した数量をそのまま採用する
        let acknowledged = restored.comparisonBase(local: local, cloud: installed)
        #expect(acknowledged == installed)
        #expect(try DebugCloudMerge(base: acknowledged, local: local, cloud: installed).snapshot == local)
    }

    @Test("必要数の競合は別IDで両方残す")
    func conflictingItems() throws {
        let result = try DebugCloudMerge(base: data([item()]), local: data([item(need: 2)]), cloud: data([item(need: 3)]))
        let items = result.snapshot.packs.flatMap(\.groups).flatMap(\.items)
        #expect(result.keptBoth)
        #expect(items.map(\.need).sorted() == [2, 3])
        #expect(items.first { $0.id == "i" }?.need == 3)
        try result.snapshot.validateCloudIDs()
    }

    // 別の項目を編集していても、片側で外したタグや削除したアイテムは戻さない
    @Test("タグの削除と追加を同時に反映する")
    func removedTag() throws {
        let result = try DebugCloudMerge(base: data([item(tags: ["冬"])]),
                                        local: data([item(tags: [])]),
                                        cloud: data([item(tags: ["冬", "旅行"])]))
        #expect(result.snapshot == data([item(tags: ["旅行"])]))
        #expect(!result.keptBoth)
    }

    @Test("端末で編集しなければiCloudの変更だけを採用する")
    func unchangedLocal() throws {
        let original = data([item()])
        let remote = data([item("new")], name: "変更後")
        let result = try DebugCloudMerge(base: original, local: original, cloud: remote)
        #expect(result.snapshot == remote)
        #expect(!result.keptBoth)
    }

    @Test("パック名の競合では子のIDも作り直し、公開先を複製しない")
    func conflictingPacks() throws {
        let result = try DebugCloudMerge(base: data([item()]), local: data([item()], name: "東"),
                                        cloud: data([item()], name: "西"))
        #expect(result.keptBoth)
        #expect(result.snapshot.packs.count == 2)
        #expect(result.snapshot.packs.compactMap(\.publishedId) == ["public"])
        try result.snapshot.validateCloudIDs()
    }

    @Test("並び順の競合ではiCloud側を採用し、パックやアイテムを複製しない")
    func conflictingOrders() throws {
        func ordered(_ order: Int, name: String = "シャツ") -> Snapshot {
            let item = Item(id: "i", order: order, name: name, memo: "", check: false, stock: 0, need: 1,
                            weight: 0, tags: [])
            let group = Group(id: "g", order: order, name: "衣類", memo: "", items: [item])
            return Snapshot(packs: [Pack(id: "p", order: order, name: "旅行", memo: "",
                                         createdAt: Date(timeIntervalSince1970: 1), classifyModeRaw: nil,
                                         tagModeGroupID: nil, publishedId: "public", groups: [group])])
        }
        let result = try DebugCloudMerge(base: ordered(0), local: ordered(1000, name: "長袖"), cloud: ordered(2000))
        #expect(result.snapshot == ordered(2000, name: "長袖"))
        #expect(!result.keptBoth)
        // 片側だけが並べ替えた場合はその順序を残す
        let moved = try DebugCloudMerge(base: ordered(0), local: ordered(1000), cloud: ordered(0, name: "長袖"))
        #expect(moved.snapshot == ordered(1000, name: "長袖"))
    }

    @Test("移動先やタグの改名が重なっても両方残す")
    func movedAndRenamed() throws {
        let base = data([item(tags: ["元"])])
        let moved = try DebugCloudMerge(base: base, local: data([item()], groupID: "a"),
                                       cloud: data([item()], groupID: "b"))
        #expect(moved.keptBoth)
        try moved.snapshot.validateCloudIDs()
        let renamed = try DebugCloudMerge(base: base, local: data([item(tags: ["春"])]),
                                         cloud: data([item(tags: ["夏"])]))
        #expect(renamed.keptBoth)
        #expect(renamed.snapshot == data([item(tags: ["夏", "春"])]))
    }
}
#endif
