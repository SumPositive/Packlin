//
//  ItemNameSuggestions.swift
//  PackList
//
//  アイテム名の入力中に、ほかのパックで使ったアイテム名を候補に出す
//  候補を選ぶと、名前と一緒に個重量・必要数・タグ（このパックにあるものだけ）も入れる
//

import SwiftUI
import SwiftData

/// 名前の候補1つ（同じ名前のアイテムをまとめたもの）
struct ItemNameSuggestion: Identifiable, Hashable {
    /// 比べるための名前（大文字小文字・全角半角・ひらがなカタカナの違いをならしたもの）
    let key: String
    /// 出す名前（同じ名前のうち、いちばん多く使われている書き方）
    let name: String
    /// 個重量（いちばん多い値。どれも0なら0）
    let weight: Int
    /// 必要数（いちばん多い値）
    let need: Int
    /// タグ（このパックにあるものだけを付ける）
    let tags: [String]
    /// 使われている数（多いほど先に出す）
    let count: Int

    var id: String { key }
}

enum ItemNameCatalog {
    /// 一度に出す候補の数
    static let maxSuggestions = 8

    /// 比べるための名前にならす
    static func key(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let folded = trimmed.folding(options: [.caseInsensitive, .widthInsensitive, .diacriticInsensitive],
                                     locale: .current)
        return folded.applyingTransform(.hiraganaToKatakana, reverse: false) ?? folded
    }

    /// 全パックのアイテムから候補の一覧を作る（今編集しているアイテムは数えない）
    static func build(context: ModelContext, excluding excludedID: M3Item.ID) -> [ItemNameSuggestion] {
        guard let items = try? context.fetch(FetchDescriptor<M3Item>()) else { return [] }
        var groups: [String: [M3Item]] = [:]
        for item in items where item.id != excludedID {
            let key = key(item.name)
            guard !key.isEmpty else { continue }
            groups[key, default: []].append(item)
        }
        return groups.map { key, members in
            ItemNameSuggestion(key: key,
                               // 候補に出す名前も、入れるときと同じ形（1行・入力できる文字数まで）にそろえる
                               name: (mostCommon(members.map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines) }) ?? "").asNameInput,
                               weight: mostCommon(members.map(\.weight).filter { 0 < $0 }) ?? 0,
                               need: mostCommon(members.map(\.need)) ?? 1,
                               tags: mostCommon(members.map(\.tags).filter { !$0.isEmpty }) ?? [],
                               count: members.count)
        }
    }

    /// 入力中の名前に合う候補。前方一致を先に、次に途中一致。それぞれ使われている数の多い順
    static func matches(in catalog: [ItemNameSuggestion], for text: String) -> [ItemNameSuggestion] {
        let query = key(text)
        guard !query.isEmpty else { return [] }
        let hits = catalog.compactMap { suggestion -> (Int, ItemNameSuggestion)? in
            // 入力済みの名前そのものは出さない
            guard suggestion.key != query else { return nil }
            if suggestion.key.hasPrefix(query) { return (0, suggestion) }
            if suggestion.key.contains(query) { return (1, suggestion) }
            return nil
        }
        return hits
            .sorted {
                if $0.0 != $1.0 { return $0.0 < $1.0 }
                if $0.1.count != $1.1.count { return $0.1.count > $1.1.count }
                return $0.1.name.localizedStandardCompare($1.1.name) == .orderedAscending
            }
            .prefix(maxSuggestions)
            .map(\.1)
    }

    /// いちばん多い値（同数なら先に出てきたもの）
    private static func mostCommon<T: Hashable>(_ values: [T]) -> T? {
        var counts: [T: Int] = [:]
        var best: T?
        var bestCount = 0
        for value in values {
            let count = (counts[value] ?? 0) + 1
            counts[value] = count
            if bestCount < count {
                best = value
                bestCount = count
            }
        }
        return best
    }
}

/// 名前の候補を横に並べたチップ。押すとその候補を入れる
struct ItemNameSuggestionRow: View {
    let suggestions: [ItemNameSuggestion]
    let weightInKg: Bool
    let onSelect: (ItemNameSuggestion) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(suggestions) { suggestion in
                    Button {
                        onSelect(suggestion)
                    } label: {
                        HStack(spacing: 4) {
                            Text(verbatim: suggestion.name)
                                .lineLimit(1)
                            if 0 < suggestion.weight {
                                Text(verbatim: RowWeightFormatter.weight(suggestion.weight, inKg: weightInKg))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .font(.subheadline)
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(Color.accentColor.opacity(EditStyle.actionFillOpacity)))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(Text("item.name.suggestion.hint"))
                }
            }
            .padding(.vertical, 2)
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
    }
}
