//
//  DisplayMode.swift
//  PackList
//
//  Created by sumpo on 2025/09/19.
//

import SwiftUI

/// 画面全体の説明量を切り替えるためのモード
enum DisplayMode: String, CaseIterable, Identifiable, Codable {
    // 初期値はConfig.swiftで定義した定数を利用する
    static let `default`: DisplayMode = DEF_displayMode

    case beginner   // 初心者
    case expert     // 達人

    var id: String { rawValue }

    /// UI表示用のローカライズキー
    var localizedKey: LocalizedStringKey {
        switch self {
        case .beginner:
            return "beginner"
        case .expert:
            return "expert"
        }
    }
}

/// 手元にある数の呼び方（在庫数／用意数／準備数／所持数）
/// 欄の名前・並べ替え・設定の説明・ヘルプの文中に、選んだ呼び方を入れる
enum StockTerm: String, CaseIterable, Identifiable, Codable {
    // 初期値はConfig.swiftで定義した定数を利用する
    static let `default`: StockTerm = DEF_stockTerm

    case stock     // 在庫数（V3.5までの呼び方）
    case ready     // 用意数
    case prepared  // 準備数
    case onHand    // 所持数

    var id: String { rawValue }

    /// 今の設定の呼び方（View の外から文言を作るときに使う）
    static var current: StockTerm {
        UserDefaults.standard.string(forKey: AppStorageKey.stockTerm)
            .flatMap(StockTerm.init(rawValue:)) ?? .default
    }

    /// 数の呼び方（アイテム編集の欄名・設定の選択肢）
    var countKey: LocalizedStringKey {
        LocalizedStringKey(countLocalizationKey)
    }

    /// 数の呼び方の文字列
    var countLabel: String {
        switch self {
        case .stock:    return String(localized: "stock.count")
        case .ready:    return String(localized: "stock.term.ready.count")
        case .prepared: return String(localized: "stock.term.prepared.count")
        case .onHand:   return String(localized: "stock.term.onHand.count")
        }
    }

    /// 重量の呼び方（並べ替えの条件名）
    var weightLabel: String {
        switch self {
        case .stock:    return String(localized: "stock.weight")
        case .ready:    return String(localized: "stock.term.ready.weight")
        case .prepared: return String(localized: "stock.term.prepared.weight")
        case .onHand:   return String(localized: "stock.term.onHand.weight")
        }
    }

    /// 重量の呼び方の短い2行（並べ替えのフッターボタン）
    var weightFooterLabel: String {
        switch self {
        case .stock:    return String(localized: "item.sort.stockWeight.footerTitle")
        case .ready:    return String(localized: "stock.term.ready.footerTitle")
        case .prepared: return String(localized: "stock.term.prepared.footerTitle")
        case .onHand:   return String(localized: "stock.term.onHand.footerTitle")
        }
    }

    /// 訳文の %1$@ に数の呼び方、%2$@ に重量の呼び方を入れる
    func filling(_ key: String.LocalizationValue) -> String {
        String(format: String(localized: key), countLabel, weightLabel)
    }

    private var countLocalizationKey: String {
        switch self {
        case .stock:    return "stock.count"
        case .ready:    return "stock.term.ready.count"
        case .prepared: return "stock.term.prepared.count"
        case .onHand:   return "stock.term.onHand.count"
        }
    }
}

/// 編集画面のデザイン（アイテム編集画面と、パック・グループ編集シート）
enum EditLayout: String, CaseIterable, Identifiable, Codable {
    // 初期値はConfig.swiftで定義した定数を利用する
    static let `default`: EditLayout = DEF_editLayout

    case legacy  // 旧デザイン：操作を一番上、前へ・次へも操作の欄に置く
    case v36     // 新デザイン V3.6：中身を先に、操作は最後、前へ・次へは画面下に固定

    var id: String { rawValue }

    /// UI表示用のローカライズキー
    var localizedKey: LocalizedStringKey {
        switch self {
        case .legacy:
            return "item.edit.layout.legacy"
        case .v36:
            return "item.edit.layout.v36"
        }
    }
}

/// パックの分類方式
enum PackClassifyMode: String, CaseIterable, Identifiable, Codable {
    case group  // グループ式：パック＞グループ＞アイテム
    case tag    // タグ式：パック＞アイテム縦覧（タグで絞り込む）

    var id: String { rawValue }

    var localizedKey: LocalizedStringKey {
        switch self {
        case .group:
            return "classify.mode.group"
        case .tag:
            return "classify.mode.tag"
        }
    }
}

/// アプリ全体の外観を切り替えるためのモード
enum AppearanceMode: String, CaseIterable, Identifiable, Codable {
    static let `default`: AppearanceMode = .automatic

    case automatic
    case light
    case dark

    var id: String { rawValue }

    var localizedKey: LocalizedStringKey {
        switch self {
        case .automatic:
            return "auto"
        case .light:
            return "light"
        case .dark:
            return "dark"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .automatic:
            return nil
        case .light:
            return .light
        case .dark:
            return .dark
        }
    }
}

/// アプリ全体の文字サイズ（Dynamic Type）切り替え
/// - `.system` のときはユーザの iOS 設定（アクセシビリティ）に従う
/// - それ以外は固定の `DynamicTypeSize` を全画面に強制する
enum FontScale: String, CaseIterable, Identifiable, Codable {
    static let `default`: FontScale = .system

    case system   // 自動：iOS のシステム設定に従う
    case standard // 標準
    case large    // 大
    case xLarge   // 特大

    var id: String { rawValue }

    /// セグメントピッカー用ローカライズキー
    var localizedKey: LocalizedStringKey {
        switch self {
        case .system:   return "font.auto"
        case .standard: return "font.standard"
        case .large:    return "font.large"
        case .xLarge:   return "font.xLarge"
        }
    }

    /// `true` のときはモディファイアを適用せずシステム設定をそのまま透過する
    var followsSystem: Bool { self == .system }

    /// 固定サイズ指定時に適用する Dynamic Type のサイズ
    var dynamicTypeSize: DynamicTypeSize {
        switch self {
        case .system:   return .large
        case .standard: return .large
        case .large:    return .xxxLarge
        case .xLarge:   return .accessibility2
        }
    }
}

/// 設定の文字サイズに応じて Dynamic Type を切り替える共通モディファイア
/// - `.system` のときは何も適用せずシステム設定（アクセシビリティ）に従う
/// - それ以外は固定の `DynamicTypeSize` を強制する
/// - シートは presenter の environment を完全には継承しないため、各シート内側でも明示適用すること
struct FontScaleModifier: ViewModifier {
    let fontScale: FontScale

    func body(content: Content) -> some View {
        if fontScale.followsSystem {
            content
        } else {
            content.dynamicTypeSize(fontScale.dynamicTypeSize)
        }
    }
}

extension View {
    /// 設定の文字サイズを適用する。シート内側でも明示的に呼ぶこと
    func appFontScale(_ fontScale: FontScale) -> some View {
        modifier(FontScaleModifier(fontScale: fontScale))
    }

    /// 文字サイズの上限を「大」(`.xxxLarge`) までで頭打ちにする。
    /// 固定枠を持つナビゲーション要素・初心者ヘルプ・ボタン名称など、
    /// 「特大」設定で文字が欠落しやすい部位に適用する。
    func cappedAtLargeFontSize() -> some View {
        dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}
