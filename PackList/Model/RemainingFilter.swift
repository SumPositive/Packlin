//
//  RemainingFilter.swift
//  PackList
//
//  アイテム一覧の絞り込み（3段）。ボタンを押すたびに 全部 → 未チェックだけ → 不足だけ → 全部 と回る
//

import SwiftUI

enum RemainingFilter: String, CaseIterable {
    /// 全部表示
    case all
    /// 未チェック（必要数のあるもの）だけ
    case unchecked
    /// 不足（未チェックで用意数が必要数に届いていないもの）だけ
    case short

    /// 押したときの次の段
    var next: RemainingFilter {
        switch self {
        case .all: return .unchecked
        case .unchecked: return .short
        case .short: return .all
        }
    }

    var isActive: Bool { self != .all }

    /// アイテムが表示の対象か
    func matches(_ item: M3Item) -> Bool {
        switch self {
        case .all: return true
        case .unchecked: return item.isRemaining
        case .short: return item.isShort
        }
    }

    /// ボタンの色（全部は青の枠、未チェックは青の塗り、不足はオレンジの塗り）
    var tint: Color {
        self == .short ? COLOR_QUANTITY_UNDER : Color.accentColor
    }

    /// ボタンの名前（今の段）
    var title: LocalizedStringKey {
        switch self {
        case .all: return "remaining.filter.all"
        case .unchecked: return "remaining.filter.unchecked"
        case .short: return "remaining.filter.short"
        }
    }

    /// 一覧の下に出す「〜だけを表示」
    var showingNote: LocalizedStringKey {
        self == .short ? "remaining.showingShort" : "remaining.showingOnly"
    }

    /// 全部隠れたときの「〜はありません」
    var emptyNote: LocalizedStringKey {
        self == .short ? "remaining.noneShort" : "remaining.none"
    }
}
