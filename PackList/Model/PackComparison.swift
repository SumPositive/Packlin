// 名称ごとの必要数を比較し、片方だけにあるアイテムをコピーする
import Foundation

struct PackComparison {
    struct Row: Identifiable {
        let id: String
        let itemIDs: [M3Item.ID]
        let leftNeed: Int?
        let rightNeed: Int?
        var differs: Bool { leftNeed != rightNeed }

        // 必要数が0でも登録済みなら0を表示し、未登録の側だけをコピー先にする
        init(name: String, left: [M3Item], right: [M3Item]) {
            id = name
            itemIDs = (left + right).map(\.id)
            leftNeed = left.isEmpty ? nil : left.reduce(0) { $0 + $1.need }
            rightNeed = right.isEmpty ? nil : right.reduce(0) { $0 + $1.need }
        }
    }

    let rows: [Row]

    private static func key(_ item: M3Item) -> String {
        item.name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    init(left: M1Pack, right: M1Pack) {
        // 合成と同じく前後の空白を除いて照合し、名前のない行は比較から除く
        let a = left.itemsInManualOrder
        let b = right.itemsInManualOrder
        let leftGroups = Dictionary(grouping: a, by: Self.key)
        let rightGroups = Dictionary(grouping: b, by: Self.key)
        var seen: Set<String> = []
        // Aの指定順に続けてBだけにある項目を並べる
        rows = (a + b).compactMap { item in
            let name = Self.key(item)
            guard !name.isEmpty, seen.insert(name).inserted else { return nil }
            return Row(name: name, left: leftGroups[name] ?? [], right: rightGroups[name] ?? [])
        }
    }

    // 確認中の変更や連打で二重にコピーしないよう、確定時に両パックを再確認する
    @MainActor
    static func copyCandidates(_ row: Row, from source: M1Pack, to destination: M1Pack) -> [M3Item] {
        guard source.id != destination.id, row.leftNeed == nil || row.rightNeed == nil,
              destination.canAddItems(row.itemIDs.count),
              destination.classifyMode == .tag || destination.canReceiveCopyIntoGroup(named: source.name),
              !destination.child.contains(where: { $0.child.contains { key($0) == row.id } }) else { return [] }
        let items = source.itemsInManualOrder.filter { key($0) == row.id }
        return items.map(\.id) == row.itemIDs ? items : []
    }
}
