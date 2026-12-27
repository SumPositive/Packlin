// パック比較での集計と、片方だけのアイテムをコピーする条件を確認する
import Testing
import SwiftData
@testable import Packlin

@MainActor
struct PackComparisonTests {
    private func makeContainer() throws -> ModelContainer {
        try ModelContainer(for: M1Pack.self, M2Group.self, M3Item.self,
                           configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
    }

    @Test("同名を合算し、未登録と必要数0を区別して指定順に並べる")
    func compare() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let a = M1Pack(name: "旅行")
        let b = M1Pack(name: "旅行")
        context.insert(a)
        context.insert(b)
        let group = M2Group(name: "衣類", parent: a)
        context.insert(group)
        let second = b.groupForNewItem()
        context.insert(M3Item(name: "シャツ", need: 1, order: 0, parent: group))
        context.insert(M3Item(name: " シャツ ", need: 2, order: 1, parent: group))
        context.insert(M3Item(name: "帽子", need: 0, order: 2, parent: group))
        context.insert(M3Item(name: "靴下", need: 2, order: 3, parent: group))
        context.insert(M3Item(name: " ", order: 4, parent: group))
        context.insert(M3Item(name: "上着", order: 0, parent: second))
        context.insert(M3Item(name: "シャツ", need: 3, order: 1, parent: second))
        context.insert(M3Item(name: "靴下", need: 4, order: 2, parent: second))
        let rows = PackComparison(left: a, right: b).rows
        #expect(rows.map(\.id) == ["シャツ", "帽子", "靴下", "上着"])
        #expect(rows.map(\.leftNeed) == [3, 0, 2, nil])
        #expect(rows.map(\.rightNeed) == [3, nil, 4, 1])
        #expect(rows.filter(\.differs).map(\.id) == ["帽子", "靴下", "上着"])
        let common = try #require(rows.first)
        #expect(PackComparison.copyCandidates(common, from: a, to: b).isEmpty)
    }

    @Test("BからAへのコピーで複数行の内訳を保ち、再コピーを防ぎ、一度で取り消す")
    func copyAndUndo() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let a = M1Pack(name: "旅行")
        let b = M1Pack(name: "出張")
        b.classifyMode = .tag
        context.insert(a)
        context.insert(b)
        let group = b.groupForNewItem()
        context.insert(M3Item(name: "シャツ", memo: "白", check: true, stock: 1, need: 2,
                              weight: 100, tags: ["夏"], order: 0, parent: group))
        context.insert(M3Item(name: "シャツ", memo: "青", order: 1, parent: group))
        try context.save()
        let row = try #require(PackComparison(left: a, right: b).rows.first)
        let items = PackComparison.copyCandidates(row, from: b, to: a)
        let history = UndoStackService()
        history.perform(context: context) {
            a.appendCopies(of: items, sourcePackName: b.name, in: context)
        }
        #expect(a.child.first?.name == b.name)
        #expect(a.itemsInManualOrder.map(\.memo) == ["白", "青"])
        let copied = try #require(a.itemsInManualOrder.first)
        #expect(copied.weight == 100 && copied.tags == ["夏"])
        #expect(!copied.check && copied.stock == 0)
        #expect(PackComparison(left: a, right: b).rows.first?.differs == false)
        #expect(PackComparison.copyCandidates(row, from: b, to: a).isEmpty)
        history.undo(context: context)
        let restored = try context.fetch(FetchDescriptor<M1Pack>())
        #expect(restored.first { $0.name == "旅行" }?.itemCount == 0)
        #expect(restored.first { $0.name == "出張" }?.itemCount == 2)
    }
}
