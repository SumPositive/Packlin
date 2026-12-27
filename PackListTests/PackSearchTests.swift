// パック横断検索の照合と編集先の識別を確認する
import Foundation
import SwiftData
import Testing
@testable import Packlin

@MainActor
struct PackSearchTests {
    @Test("同じ名前のパックを区別し、名称・メモ・タグを指定順で検索する")
    func matchingItems() throws {
        let container = try ModelContainer(for: M1Pack.self, M2Group.self, M3Item.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let context = container.mainContext
        let first = M1Pack(name: "旅行")
        let second = M1Pack(name: "旅行")
        second.classifyMode = .tag
        context.insert(first)
        context.insert(second)
        let group = M2Group(name: "機器", parent: first)
        context.insert(group)
        let cable = M3Item(name: "ＵＳＢケーブル", need: 2, tags: ["USB"], parent: group)
        let adapter = M3Item(name: "変換器", memo: "USB接続", order: 1, parent: group)
        let spare = M3Item(name: "予備", tags: ["USB", "出張"], parent: second.groupForNewItem())
        context.insert(cable)
        context.insert(adapter)
        context.insert(spare)

        // 名称とタグの両方に一致しても同じ行を二重に表示しない
        let index = [first, second].map { PackSearch.Index(PackSearch($0)) }
        let results = PackSearch.results(in: index, key: "usb")
        #expect(results.map(\.id) == [first.id, second.id])
        #expect(results.flatMap(\.hits).map(\.id) == [cable.id, adapter.id, spare.id])
        let hit = try #require(results.first?.hits.first)
        #expect(hit.need == 2)
        #expect(hit.groupID == group.id)
        #expect(hit.groupName == "機器")
        #expect(results.last?.hits.first?.groupName == nil)
        #expect(PackSearch.results(in: index, key: "けーぶる".fuzzySearchKey).first?.hits.first?.id == cable.id)
        #expect(PackSearch.results(in: index, key: "旅行").isEmpty)
        #expect(PackSearch.results(in: index, key: "").isEmpty)

        // 編集後にメモが一致しなくなったアイテムを除く
        adapter.memo = ""
        let updated = [PackSearch.Index(PackSearch(first)), index[1]]
        let hits = PackSearch.results(in: updated, key: "usb").flatMap(\.hits)
        #expect(hits.map(\.id) == [cable.id, spare.id])
    }

    @Test("検索画面の遷移先を保存して復元できる")
    func navigation() throws {
        let data = try JSONEncoder().encode(AppDestination.packSearch)
        let restored = try JSONDecoder().decode(AppDestination.self, from: data)
        #expect(restored == .packSearch)
    }
}
