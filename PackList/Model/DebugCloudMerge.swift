#if DEBUG
// オフラインで編集を始めたときの内容を基準に、両端末の差分だけを取り込む
import Foundation

struct DebugCloudMerge {
    typealias Snapshot = UndoStackService.Snapshot
    private typealias Pack = Snapshot.Pack
    private typealias Group = Pack.Group
    private typealias Item = Group.Item
    private enum Conflict: Error { case differentValues }

    let snapshot: Snapshot
    let keptBoth: Bool

    init(base: Snapshot, local: Snapshot, cloud: Snapshot) throws {
        for input in [base, local, cloud] { try input.validateCloudIDs() }
        // 一方しか変更していなければ、削除や並び順も含めてそのまま採用する
        if local == base || cloud == base || local == cloud {
            snapshot = local == base ? cloud : local
            keptBoth = false
            return
        }
        var conflict = false
        let packs = Self.rows(base.packs, local.packs, cloud.packs, id: \.id) { original, mine, remote in
            do {
                return [try Self.mergePack(original, mine, remote, conflict: &conflict)]
            } catch {
                // パックの名前や分類方式、グループの構成が競合したら両方の構成を残す
                conflict = true
                return [remote, Self.copyPack(mine)]
            }
        }
        // 端末間で移動先が異なる場合は同じIDが複数の親に現れるため、別IDに振り直す
        var groups = Set<String>(), items = Set<String>()
        var result: [Pack] = []
        for pack in packs {
            var tagID = pack.tagModeGroupID
            var children: [Group] = []
            for group in pack.groups {
                var id = group.id
                if !groups.insert(id).inserted {
                    conflict = true
                    id = shortUUID()
                    if tagID == group.id { tagID = id }
                }
                var rows: [Item] = []
                for item in group.items {
                    if items.insert(item.id).inserted {
                        rows.append(item)
                    } else {
                        conflict = true
                        rows.append(Self.copyItem(item))
                    }
                }
                rows.sort { ($0.order, $0.id) < ($1.order, $1.id) }
                children.append(Group(id: id, order: group.order, name: group.name, memo: group.memo, items: rows))
            }
            children.sort { ($0.order, $0.id) < ($1.order, $1.id) }
            if !children.contains(where: { $0.id == tagID }) { tagID = nil }
            result.append(Pack(id: pack.id, order: pack.order, name: pack.name, memo: pack.memo,
                               createdAt: pack.createdAt, classifyModeRaw: pack.classifyModeRaw,
                               tagModeGroupID: tagID, publishedId: pack.publishedId, groups: children))
        }
        // SwiftDataからの読み出しと同じ順序で復元後の照合を行う
        result.sort { ($0.order, $0.createdAt, $0.id) < ($1.order, $1.createdAt, $1.id) }
        snapshot = Snapshot(packs: result)
        keptBoth = conflict
        try snapshot.validateCloudIDs()
    }

    // 子も含めて基準と同じ側だけを置き換える。削除と編集が重なれば編集を優先する
    private static func rows<T: Equatable>(_ base: [T], _ local: [T], _ cloud: [T],
                                           id: KeyPath<T, String>,
                                           combine: (T?, T, T) throws -> [T]) rethrows -> [T] {
        func index(_ rows: [T]) -> [String: T] {
            Dictionary(uniqueKeysWithValues: rows.map { ($0[keyPath: id], $0) })
        }
        let original = index(base), mine = index(local), remote = index(cloud)
        var result: [T] = []
        for key in Set(mine.keys).union(remote.keys).sorted() {
            let b = original[key], l = mine[key], r = remote[key]
            if l == b || l == r {
                if let r { result.append(r) }
            } else if r == b {
                if let l { result.append(l) }
            } else if let l, let r {
                result += try combine(b, l, r)
            } else if let changed = l ?? r {
                result.append(changed)
            }
        }
        return result
    }

    // 別々の項目を変更した場合はどちらの変更も取り込む
    private static func field<T: Equatable>(_ base: T, _ mine: T, _ remote: T) throws -> T {
        if mine == base || mine == remote { return remote }
        if remote == base { return mine }
        throw Conflict.differentValues
    }

    // 並び順は最後に並べ直すため、両方で違ってもiCloud側を採用して複製しない
    private static func order(_ base: Int, _ mine: Int, _ remote: Int) -> Int {
        mine != base && remote == base ? mine : remote
    }

    private static func mergePack(_ base: Pack?, _ l: Pack, _ r: Pack, conflict: inout Bool) throws -> Pack {
        guard let b = base else { throw Conflict.differentValues }
        let groups = try rows(b.groups, l.groups, r.groups, id: \.id) { original, mine, remote in
            guard let original else { throw Conflict.differentValues }
            let items = rows(original.items, mine.items, remote.items, id: \.id) { before, left, right in
                do {
                    guard let before else { throw Conflict.differentValues }
                    return [try mergeItem(before, left, right, conflict: &conflict)]
                } catch {
                    // 同じ項目に異なる値を入力した場合は端末側を別アイテムにする
                    conflict = true
                    return [right, copyItem(left)]
                }
            }
            return [try Group(id: mine.id, order: order(original.order, mine.order, remote.order),
                              name: field(original.name, mine.name, remote.name),
                              memo: field(original.memo, mine.memo, remote.memo), items: items)]
        }
        return try Pack(id: l.id, order: order(b.order, l.order, r.order), name: field(b.name, l.name, r.name),
                        memo: field(b.memo, l.memo, r.memo), createdAt: field(b.createdAt, l.createdAt, r.createdAt),
                        classifyModeRaw: field(b.classifyModeRaw, l.classifyModeRaw, r.classifyModeRaw),
                        tagModeGroupID: field(b.tagModeGroupID, l.tagModeGroupID, r.tagModeGroupID),
                        publishedId: field(b.publishedId, l.publishedId, r.publishedId), groups: groups)
    }

    private static func mergeItem(_ b: Item, _ l: Item, _ r: Item, conflict: inout Bool) throws -> Item {
        let tags: [String]
        if let merged = try? field(b.tags, l.tags, r.tags) {
            tags = merged
        } else {
            // タグにはIDがないため、改名と削除を区別できない場合は両方の名前を残す
            let original = Set(b.tags), mine = Set(l.tags), remote = Set(r.tags)
            let renamed = !mine.isSubset(of: original) && !remote.isSubset(of: original)
                && !original.isSubset(of: mine.intersection(remote))
            var seen = Set<String>()
            tags = (r.tags + l.tags).filter { tag in
                // 改名の可能性がなければ、片側で外したタグは元に戻さない
                if !renamed && original.contains(tag) && (!mine.contains(tag) || !remote.contains(tag)) {
                    return false
                }
                return seen.insert(tag).inserted
            }
            if renamed { conflict = true }
        }
        return try Item(id: l.id, order: order(b.order, l.order, r.order), name: field(b.name, l.name, r.name),
                        memo: field(b.memo, l.memo, r.memo), check: field(b.check, l.check, r.check),
                        stock: field(b.stock, l.stock, r.stock), need: field(b.need, l.need, r.need),
                        weight: field(b.weight, l.weight, r.weight), tags: tags)
    }

    private static func copyItem(_ item: Item) -> Item {
        Item(id: shortUUID(), order: item.order, name: item.name, memo: item.memo, check: item.check,
             stock: item.stock, need: item.need, weight: item.weight, tags: item.tags)
    }

    // 公開先の識別子は元のパックだけに残す
    private static func copyPack(_ pack: Pack) -> Pack {
        var tagID: String?
        let groups = pack.groups.map { group in
            let id = shortUUID()
            if group.id == pack.tagModeGroupID { tagID = id }
            return Group(id: id, order: group.order, name: group.name, memo: group.memo, items: group.items.map(copyItem))
        }
        return Pack(id: shortUUID(), order: pack.order, name: pack.name + "（オフライン）", memo: pack.memo,
                    createdAt: pack.createdAt, classifyModeRaw: pack.classifyModeRaw, tagModeGroupID: tagID,
                    publishedId: nil, groups: groups)
    }
}
#endif
