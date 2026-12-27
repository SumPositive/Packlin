//
//  PackImporter.swift
//  PackList
//
//  Created by sumpo on 2025/09/23.
//
//  ──────────────────────────────────────────────────────────────────────────
//  外部 JSON（単体パック .packlin / バックアップ .packlinbackup）を SwiftData の
//  M1Pack / M2Group / M3Item に取り込むサービス。
//
//  === Fix 5: ImportDTO バリデーション ===
//  入力 JSON は信頼できないため（破損ファイル・他端末で改竄された JSON・
//  AI が生成したフォーマット違反データ等の可能性）、取り込み時に必ず
//  サニタイズしてから DB へ流し込む。
//
//  サニタイズ対象:
//    - 文字列長：name / memo は APP_MAX_NAME_LEN / APP_MAX_MEMO_LEN に切り詰め
//    - 数値範囲：weight / stock / need は 0…MAX のクランプ
//    - 件数：既存の超過データを失わないよう切り捨てない
//            （新規取り込みは呼び出し側で validateLimits を通し、超過ならエラー表示する）
//
//  サニタイズしないと以下のような事故が起こり得る：
//    - 数十万文字の name で UI レンダリングがフリーズ
//    - 負数の need で重量集計が暴走（lack = need - stock が巨大負数）
//    - Int.max に近い weight で overflow → 集計クラッシュ
//
//  なお、レガシー V2 → V3 マイグレーション（MigratingFromV2toV3）は数値だけ
//  max(value, 0) で防御していた。ここでは文字列と数値を正規化し、件数は保持する。
//

import Foundation
import SwiftData

/// 新規取り込みで件数上限を超えたときのエラー
enum PackImportLimitError: LocalizedError, Equatable {
    case tooManyGroups
    case tooManyItems

    var errorDescription: String? {
        switch self {
        case .tooManyGroups:
            return String(format: String(localized: "import.limit.groups"), APP_MAX_PART_ROWS)
        case .tooManyItems:
            return String(format: String(localized: "import.limit.items"), APP_MAX_PACK_ITEMS)
        }
    }
}

struct PackImporter {

    // MARK: - Public API

    /// 単体パック・公開パックなど外から新しく入ってくるパックが、件数上限に収まっているか確かめる
    /// - バックアップ復元は既存データを失わないよう全件保持するので、ここを通さない
    /// - 通常グループは APP_MAX_PART_ROWS 件まで（タグ式グループは別枠）、アイテムはパック全体で APP_MAX_PACK_ITEMS 個まで
    static func validateLimits(of dto: PackJsonDTO, plan: UsagePlan = .free) throws {
        try validateGroups(of: dto)
        // プレミアムではパック単位のアイテム上限も設けない
        if plan != .plus && APP_MAX_PACK_ITEMS < dto.importedItemCount {
            throw PackImportLimitError.tooManyItems
        }
    }

    // プレビューでは構造だけを確認し、利用枠は保存方法が決まったときに確認する
    static func validateGroups(of dto: PackJsonDTO) throws {
        // タグ式グループの印は、取り込み時と同じく最初の1つだけを別枠にする
        let tagModeGroupCount = dto.groups.contains { $0.isTagModeGroup == true } ? 1 : 0
        if APP_MAX_PART_ROWS < dto.groups.count - tagModeGroupCount {
            throw PackImportLimitError.tooManyGroups
        }
    }

    // 単体取り込みではIDを優先し、同名の候補は一覧と同じ順で返す
    static func replacementCandidates(for dto: PackJsonDTO, in packs: [M1Pack]) -> [M1Pack] {
        if let id = dto.id { return packs.filter { $0.id == id } }
        return packs.filter { $0.name == dto.name }.sorted { $0.order < $1.order }
    }

    // 復元前に全件の上書き先を決め、途中で追加したパックを上書きしない
    static func backupTargets(for incoming: [PackJsonDTO], in existing: [M1Pack]) -> [M1Pack?]? {
        let byID = Dictionary(grouping: existing, by: \.id)
        let byName = Dictionary(grouping: existing, by: \.name)
        let incomingNames = Dictionary(grouping: incoming, by: \.name)
        // 空や長すぎるIDは新規採番するため、重複判定からも外す
        let ids = incoming.compactMap(\.id).filter { !$0.isEmpty && $0.count <= 64 }
        let incomingIDs = Set(ids)
        guard incomingIDs.count == ids.count else { return nil }
        return incoming.map { dto in
            if let id = dto.id { return incomingIDs.contains(id) ? byID[id]?.first : nil }
            // 旧形式は双方で名前が一意で、ID指定の復元先とも重ならないときだけ上書きする
            guard incomingNames[dto.name]?.count == 1, let matches = byName[dto.name],
                  matches.count == 1, let target = matches.first, !incomingIDs.contains(target.id) else { return nil }
            return target
        }
    }

    // 一覧と共有リンクで、並び順の調整から保存までを1回のUndoにまとめる
    @MainActor
    @discardableResult
    static func savePublicPack(_ dto: PackJsonDTO, into context: ModelContext,
                               position: InsertionPosition, history: UndoStackService) throws -> M1Pack {
        // 取り込み前の編集は、追加に失敗しても残す
        if context.hasChanges { try context.save() }
        let packs = try context.fetch(FetchDescriptor<M1Pack>(sortBy: [SortDescriptor(\M1Pack.order)]))
        history.beginTransaction(context: context)
        defer { history.commitTransaction(context: context) }

        let index = position == .head ? 0 : packs.count
        let order = sparseOrderForInsertion(items: packs, index: index) {
            normalizeSparseOrders(packs)
        }
        let pack = insertPack(from: dto, into: context, order: order)
        do {
            try context.save()
            return pack
        } catch {
            // 履歴を確定する前に、取り込みによる変更だけを戻す
            context.rollback()
            throw error
        }
    }

    /// 新規にパックを取り込む（同名/同 ID パックが既存に無い場合）
    /// - すべての入力は `SanitizedDTO` 経由でクランプされる
    /// - 既存の上限超過データも全件復元する
    /// - Parameter id: パックの ID。nil なら新しく採番する（単体パック・公開パックの取り込み）
    ///   バックアップ復元はバックアップ内の ID を渡す。同じバックアップを再び復元したとき、ID で一致して上書きになり重複しないように
    @discardableResult
    static func insertPack(from dto: PackJsonDTO, into context: ModelContext, order: Int, id: M1Pack.ID? = nil) -> M1Pack {
        // === 文字列と数値を正規化し、件数は保持する ===
        // ここで安全な値に正規化することで、以降の処理は信頼された前提で書ける
        let sanitized = SanitizedDTO(from: dto)

        let pack = M1Pack(
            id: id ?? shortUUID(),
            name: sanitized.name,
            memo: sanitized.memo,
            createdAt: sanitized.createdAt,
            order: order
        )
        // 分類方式（旧形式は nil のままグループ式）
        pack.classifyModeRaw = sanitized.classifyMode?.rawValue
        context.insert(pack)

        // sanitized.groups は order/index で安定ソート済み
        for (groupIndex, sanitizedGroup) in sanitized.groups.enumerated() {
            let group = M2Group(
                name: sanitizedGroup.name,
                memo: sanitizedGroup.memo,
                order: groupIndex * ORDER_SPARSE,
                parent: pack
            )
            context.insert(group)
            pack.child.append(group)
            // 「タグ式グループ」の印があれば、取り込み先でも同じ役割にする（最初の1つだけ）
            if sanitizedGroup.isTagModeGroup, pack.tagModeGroupID == nil {
                pack.tagModeGroupID = group.id
            }

            for (itemIndex, sanitizedItem) in sanitizedGroup.items.enumerated() {
                let item = M3Item(
                    name: sanitizedItem.name,
                    memo: sanitizedItem.memo,
                    check: sanitizedItem.check,
                    // 新フォーマットでは在庫は常にアプリ側で初期化（取り込み直後は 0 が自然）
                    stock: sanitizedItem.stock,
                    need: sanitizedItem.need,
                    weight: sanitizedItem.weight,
                    tags: sanitizedItem.tags,
                    order: itemIndex * ORDER_SPARSE,
                    parent: group
                )
                context.insert(item)
                group.child.append(item)
            }
        }

        return pack
    }

    /// 既存パックを取り込み内容で上書きする（バックアップ復元・名称一致の単体パック取り込み）
    /// - サニタイズは insertPack と同じく `SanitizedDTO` 経由
    /// - パックの `id` と現在の `order` は元の値を保持する
    @discardableResult
    static func overwrite(pack: M1Pack, with dto: PackJsonDTO, in context: ModelContext) -> M1Pack {
        // === 文字列と数値を正規化し、件数は保持する ===
        let sanitized = SanitizedDTO(from: dto)

        // === 既存パックの属性を上書き ===
        // id と order は元のものを保持する（外部からは見えない内部識別子と、
        // 一覧での並び位置を変えないため）
        pack.name = sanitized.name
        pack.memo = sanitized.memo
        pack.createdAt = sanitized.createdAt
        // 分類方式も取り込み内容に合わせる（旧形式は nil でグループ式）
        pack.classifyModeRaw = sanitized.classifyMode?.rawValue
        // タグ式グループは下で作り直すグループから付け直す
        pack.tagModeGroupID = nil

        // === 旧データを掃除する ===
        // 上書き取り込みでは既存のグループ・アイテムを全て消してから DTO を流し込む。
        // これは「旧データの一部が新データと混ざる」状態を防ぐため。
        //
        // === Fix 3: SwiftData リレーションシップの安全なイテレーション ===
        // `pack.child` は SwiftData の `@Relationship` で動的に管理される配列で、
        // `context.delete(group)` を呼ぶとフレームワーク側で `pack.child` の
        // 内部キャッシュも更新される。
        //
        // Swift の `for in` は通常コピーセマンティクスだが、`@Relationship` の
        // backing storage はビューのような実装になっており、イテレーション中の
        // 外部変更で挙動が壊れる可能性がある（実機で再現性は低いが、SwiftData の
        // 内部実装に依存する未定義動作）。
        //
        // そのため反復対象を `Array(...)` で明示コピーしてから for-in する。
        // これでイテレーション対象は値型の通常配列となり、SwiftData 側の変更から
        // 切り離される。
        let existingGroups = Array(pack.child)
        for group in existingGroups {
            // M2Group の @Relationship(deleteRule: .cascade) により、
            // group 配下の Item も連鎖的に削除される。
            context.delete(group)
        }
        // 安全策として pack.child を明示的に空配列で初期化する。
        // cascade 削除が完了していれば既に空のはずだが、内部状態が
        // 同期前の場合に備えて確実にクリアしておく。
        pack.child = []

        // sanitized.groups は order/index で安定ソート済み
        for (groupIndex, sanitizedGroup) in sanitized.groups.enumerated() {
            let group = M2Group(
                name: sanitizedGroup.name,
                memo: sanitizedGroup.memo,
                order: groupIndex * ORDER_SPARSE,
                parent: pack
            )
            context.insert(group)
            pack.child.append(group)
            // 「タグ式グループ」の印があれば、取り込み先でも同じ役割にする（最初の1つだけ）
            if sanitizedGroup.isTagModeGroup, pack.tagModeGroupID == nil {
                pack.tagModeGroupID = group.id
            }

            for (itemIndex, sanitizedItem) in sanitizedGroup.items.enumerated() {
                let item = M3Item(
                    name: sanitizedItem.name,
                    memo: sanitizedItem.memo,
                    check: sanitizedItem.check,
                    stock: sanitizedItem.stock,
                    need: sanitizedItem.need,
                    weight: sanitizedItem.weight,
                    tags: sanitizedItem.tags,
                    order: itemIndex * ORDER_SPARSE,
                    parent: group
                )
                context.insert(item)
                group.child.append(item)
            }
        }

        return pack
    }
}

// MARK: - Sanitization Layer (Fix 5)

private extension PackImporter {

    // ─── サニタイズ済み中間表現 ───────────────────────────────────────────
    // PackJsonDTO をそのまま使うと「クランプ済みかどうか」が呼び出し側でわからない。
    // 中間構造体に変換することで、PackImporter 内部のロジックは「サニタイズ済み」
    // という不変条件のもとで動作できるようになる。
    // ─────────────────────────────────────────────────────────────────────

    /// PackJsonDTO をサニタイズして安全な値に正規化した中間表現
    struct SanitizedDTO {
        let name: String
        let memo: String
        let createdAt: Date
        let groups: [SanitizedGroup]
        /// 分類方式。未知の値や旧形式は nil（グループ式）
        let classifyMode: PackClassifyMode?

        struct SanitizedGroup {
            let name: String
            let memo: String
            let items: [SanitizedItem]
            let isTagModeGroup: Bool
        }

        struct SanitizedItem {
            let name: String
            let memo: String
            let check: Bool
            let stock: Int
            let need: Int
            let weight: Int
            let tags: [String]
        }

        /// PackJsonDTO から構築。文字列と数値を正規化し、件数は保持する
        init(from dto: PackJsonDTO) {
            self.name = Sanitizer.clampedName(dto.name)
            self.memo = Sanitizer.clampedMemo(dto.memo)
            self.createdAt = Sanitizer.clampedDate(dto.createdAt)
            self.classifyMode = dto.classifyMode.flatMap(PackClassifyMode.init(rawValue:))

            // === グループとアイテムを安定ソート ===
            // 1. 入力配列を index 付きにして order/index で安定ソート
            //    （order があれば order で、なければ元の index で比較。
            //    同値時は index でタイブレークすることで JSON の並びを忠実に再現する）
            // 2. 既存バックアップの超過データを失わないよう全件保持
            // 3. 各グループ内の Item も同様にサニタイズ
            let sortedGroups = dto.groups
                .enumerated()
                .sorted { left, right in
                    let leftOrder = left.element.order ?? left.offset * ORDER_SPARSE
                    let rightOrder = right.element.order ?? right.offset * ORDER_SPARSE
                    if leftOrder == rightOrder {
                        return left.offset < right.offset
                    }
                    return leftOrder < rightOrder
                }
                .map { $0.element }

            self.groups = sortedGroups.map { groupDTO in
                let items = groupDTO.items
                    .enumerated()
                    .sorted { left, right in
                        let leftOrder = left.element.order ?? left.offset * ORDER_SPARSE
                        let rightOrder = right.element.order ?? right.offset * ORDER_SPARSE
                        if leftOrder == rightOrder {
                            return left.offset < right.offset
                        }
                        return leftOrder < rightOrder
                    }
                    .map { $0.element }
                    .map { item in
                        SanitizedItem(
                            name: Sanitizer.clampedItemName(item.name),
                            memo: Sanitizer.clampedMemo(item.memo),
                            check: item.check,
                            // 新フォーマットでは取り込み時に stock を 0 にリセットするのが原則。
                            // バックアップ復元時のみ元の値を尊重するが、念のため範囲クランプは実施する。
                            stock: Sanitizer.clampedStock(item.stock ?? 0),
                            need: Sanitizer.clampedNeed(item.need),
                            weight: Sanitizer.clampedWeight(item.weight),
                            tags: M3Item.sanitizedTags(item.tags ?? [])
                        )
                    }
                return SanitizedGroup(
                    name: Sanitizer.clampedName(groupDTO.name),
                    memo: Sanitizer.clampedMemo(groupDTO.memo),
                    items: Array(items),
                    isTagModeGroup: groupDTO.isTagModeGroup == true
                )
            }
        }
    }

    // ─── 個別フィールドのクランプ用ヘルパー ─────────────────────────────────
    // すべて `static` で副作用を持たないため、テストも書きやすい。
    // 命名規則：clamped○○○ で「安全な範囲に収めた値」を返す関数群とする。
    // ─────────────────────────────────────────────────────────────────────

    enum Sanitizer {

        /// 名前の長さを APP_MAX_NAME_LEN にクランプする
        /// - パック名・グループ名の制御文字や改行は残す（編集画面で見えるようにユーザーが直せる前提）
        static func clampedName(_ s: String) -> String {
            // Swift の Character 単位で先頭から切り出す。これにより絵文字や
            // 結合文字でも「文字数」のセマンティクスを保ったまま切り詰められる。
            if s.count <= APP_MAX_NAME_LEN {
                return s
            }
            return String(s.prefix(APP_MAX_NAME_LEN))
        }

        /// アイテム名は入力欄と同じく1行にそろえてから長さをクランプする
        static func clampedItemName(_ s: String) -> String {
            clampedName(s.joinedIntoSingleLine)
        }

        /// メモの長さを APP_MAX_MEMO_LEN にクランプする
        static func clampedMemo(_ s: String) -> String {
            if s.count <= APP_MAX_MEMO_LEN {
                return s
            }
            return String(s.prefix(APP_MAX_MEMO_LEN))
        }

        /// 在庫数を 0…APP_MAX_STOCK_NUM の範囲にクランプする
        /// - 負数 → 0、上限超過 → APP_MAX_STOCK_NUM
        static func clampedStock(_ n: Int) -> Int {
            min(max(0, n), APP_MAX_STOCK_NUM)
        }

        /// 必要数を 0…APP_MAX_NEED_NUM の範囲にクランプする
        static func clampedNeed(_ n: Int) -> Int {
            min(max(0, n), APP_MAX_NEED_NUM)
        }

        /// 個重量を 0…APP_MAX_WEIGHT_NUM の範囲にクランプする
        /// - 負の weight は物理的にあり得ないので 0 へ寄せる
        /// - 数百 kg 級の単品は実用上ありえないが、上限 999999g（≒ 1 トン）で防御
        static func clampedWeight(_ n: Int) -> Int {
            min(max(0, n), APP_MAX_WEIGHT_NUM)
        }

        /// 作成日時を妥当な範囲に補正する
        /// - 未来日付や極端に古い日付（1970 年以前など）が入った JSON から保護する
        /// - 範囲外の場合は現在時刻にフォールバック
        static func clampedDate(_ date: Date) -> Date {
            // 1990-01-01 以前と現在+1年以降は不自然なので現在時刻にフォールバック
            let lowerBound = Date(timeIntervalSince1970: 631_152_000) // 1990-01-01 00:00:00 UTC
            let upperBound = Date().addingTimeInterval(365 * 24 * 60 * 60)
            if date < lowerBound || upperBound < date {
                return Date()
            }
            return date
        }

        // ─── ソート ──────────────────────────────────────────────────────
        // ソートロジックは PackJsonDTO.Group / PackJsonDTO.Group.Item 両方で
        // 必要だが、ジェネリック化すると Swift の型推論に難があるため
        // SanitizedDTO.init 内でインラインで書いている（コードは若干重複するが、
        // ロジック自体は単純で読みやすさ重視）。
        // ─────────────────────────────────────────────────────────────────
    }
}
