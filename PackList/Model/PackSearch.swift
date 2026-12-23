// 全パック検索では文字の揺れを吸収する処理を入力のたびに繰り返さない
import Foundation

struct PackSearch: Identifiable, Equatable, Sendable {
    struct Item: Identifiable, Equatable, Sendable {
        let id: M3Item.ID
        let groupID: M2Group.ID
        let groupName: String?
        let name: String
        let memo: String
        let tags: [String]
        let need: Int
    }

    let id: M1Pack.ID
    let name: String
    let items: [Item]

    // パック名が同じでも別々の見出しにする
    struct Result: Identifiable {
        let id: M1Pack.ID
        let name: String
        let hits: [Item]
    }

    static func results(in index: [Index], key: String) -> [Result] {
        index.compactMap { entry in
            let items = entry.matches(key: key)
            guard !items.isEmpty else { return nil }
            return Result(id: entry.pack.id, name: entry.pack.name, hits: items)
        }
    }

    // モデルはメイン側だけで読み、指定順のまま検索に必要な値を渡す
    @MainActor
    init(_ pack: M1Pack) {
        id = pack.id
        name = pack.name
        items = pack.itemsInManualOrder.compactMap { item in
            guard let group = item.parent else { return nil }
            return Item(id: item.id, groupID: group.id,
                        groupName: pack.classifyMode == .group ? group.name : nil,
                        name: item.name, memo: item.memo, tags: item.tags, need: item.need)
        }
    }

    struct Index: Sendable {
        let pack: PackSearch
        private let keys: [[String]]

        init(_ pack: PackSearch) {
            self.pack = pack
            // 名称・メモ・各タグを別々に照合し、項目の境目で一致しないようにする
            keys = pack.items.map { item in
                ([item.name, item.memo] + item.tags).filter { !$0.isEmpty }.map(\.fuzzySearchKey)
            }
        }

        fileprivate func matches(key: String) -> [Item] {
            guard !key.isEmpty else { return [] }
            return pack.items.indices.compactMap { index in
                keys[index].contains { $0.contains(key) } ? pack.items[index] : nil
            }
        }
    }
}
