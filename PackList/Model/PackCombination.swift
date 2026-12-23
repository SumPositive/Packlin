// 合成結果を保存前に確認できるよう、元のパックから独立した値で組み立てる
import Foundation
import SwiftData

struct PackCombination {
    enum Rule: Hashable {
        case separate, maximum, sum
    }

    struct Entry {
        let name: String
        let memo: String
        let weight: Int
        var need: Int
        var tags: [String]
    }

    let entries: [Entry]

    init(packs: [M1Pack], rule: Rule) {
        var rows: [Entry] = []
        var indices: [String: Int] = [:]
        for pack in packs {
            for item in pack.itemsInManualOrder {
                var tags = item.tags
                // グループ式からタグ式に切り替えるときと同じくグループ名を付ける
                if pack.classifyMode == .group, let group = item.parent, group.id != pack.tagModeGroupID {
                    tags.append(group.name.components(separatedBy: .newlines).joined(separator: " "))
                }
                var entry = Entry(name: item.name, memo: item.memo, weight: item.weight,
                                  need: item.need, tags: M3Item.sanitizedTags(tags))
                let key = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
                // 無名のアイテムは別々に残し、同名なら一覧で先に出るメモと個重量を使う
                if rule != .separate && !key.isEmpty {
                    if let index = indices[key] {
                        let total = rule == .sum ? rows[index].need + entry.need : max(rows[index].need, entry.need)
                        rows[index].tags = M3Item.sanitizedTags(rows[index].tags + entry.tags)
                        rows[index].need = min(total, APP_MAX_NEED_NUM)
                        // 合計が1行の上限を超えた分は次の行に残す
                        guard APP_MAX_NEED_NUM < total else { continue }
                        entry = rows[index]
                        entry.need = total - APP_MAX_NEED_NUM
                    }
                    indices[key] = rows.count
                }
                rows.append(entry)
            }
        }
        entries = rows
    }

    // 公開情報や準備の進捗を引き継がず、全て新しいIDで作る
    func insert(name: String, order: Int, into context: ModelContext) -> M1Pack {
        let pack = M1Pack(name: name, order: order)
        pack.classifyMode = .tag
        context.insert(pack)
        let group = pack.groupForNewItem()
        for (index, entry) in entries.enumerated() {
            context.insert(M3Item(name: entry.name, memo: entry.memo, need: entry.need,
                                  weight: entry.weight, tags: entry.tags,
                                  order: index * ORDER_SPARSE, parent: group))
        }
        return pack
    }
}
