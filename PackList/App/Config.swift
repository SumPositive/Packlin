//
//  Config.swift
//  PackList
//
//  Created by sumpo on 2025/09/05.
//

import SwiftUI
import Foundation
import UniformTypeIdentifiers


// MARK: - Global let value
// 全モジュールで参照される固定値(let) （#define 同様の使い方）

//-------------------------------------- DEBUG
let DEBUG_SHOW_ORDER_ID = false

//-------------------------------------- App Store
// App Store のアプリID（モチメモ Packlin）
let APP_STORE_ID = "495525984"
// レビュー入力欄を開いた状態で App Store アプリを表示する。
// https:// だと Safari が先に受け取り、リダイレクトで action= が落ちて
// 「アドレスが無効です」になるため、App Store を直接指す itms-apps:// を使う
let APP_STORE_REVIEW_URL = URL(string: "itms-apps://apps.apple.com/app/id\(APP_STORE_ID)?action=write-review")

//-------------------------------------- アルゴリズム定数
let ORDER_SPARSE: Int = 1000 // スパース間隔（.orderをまばらにして挿入時に中間値を使い、全更新を減らす）

//-------------------------------------- Layout関係
// CalcRollView 幅
let APP_WIDTH_MIN : CGFloat = 320      // 最小（SEの幅、全機能が見切れず使用できる状態）
let APP_WIDTH_MAX : CGFloat = 9999     // Free
// CalcRollView 高さ
let APP_HEIGHT_MIN : CGFloat = 150     // 最小（入力行と履歴1行が見える）
let APP_HEIGHT_MAX : CGFloat = 9999    // Free

// 行の下線太さ
let LIST_SEPARATOR_THICKNESS: CGFloat = 0.5 // List区切り線の太さ
let LIST_SEPARATOR_INSET: CGFloat = 50 // パック・グループ行の下線の左右の余白（行の端から）。進み具合のバーもこの幅にそろえる
// ヘッダーの高さ（初心者モード時の初心者ヘルプを欠けさせないよう、文字サイズに応じて高くする）
// 初心者ヘルプは最大3行まで折り返し+必要に応じて縮小するため、3行ぶんの余白を見込む
let APP_HEADER_HEIGHT_BEG : CGFloat = 110.0  // 初心者モード（標準・自動）
let APP_HEADER_HEIGHT_BEG_LARGE : CGFloat = 140.0  // 初心者モード（大）
let APP_HEADER_HEIGHT_BEG_XLARGE: CGFloat = 160.0  // 初心者モード（特大）
let APP_HEADER_HEIGHT_EXP : CGFloat =  44.0  // 達人モード（標準・自動、パンくずなし）
let APP_HEADER_HEIGHT_EXP_LARGE : CGFloat =  52.0  // 達人モード（大、パンくずなし）
let APP_HEADER_HEIGHT_EXP_XLARGE: CGFloat =  60.0  // 達人モード（特大、パンくずなし）
let APP_HEADER_HEIGHT_EXP_BREADCRUMB : CGFloat =  60.0  // 達人モード（標準・自動、パンくずあり）
let APP_HEADER_HEIGHT_EXP_BREADCRUMB_LARGE : CGFloat =  70.0  // 達人モード（大、パンくずあり）
let APP_HEADER_HEIGHT_EXP_BREADCRUMB_XLARGE: CGFloat =  80.0  // 達人モード（特大、パンくずあり）

/// 初心者モードの fontScale 別ヘッダー高さを返すヘルパー
func appHeaderHeightForBeginner(_ fontScale: FontScale) -> CGFloat {
    switch fontScale {
    case .system, .standard: return APP_HEADER_HEIGHT_BEG
    case .large:             return APP_HEADER_HEIGHT_BEG_LARGE
    case .xLarge:            return APP_HEADER_HEIGHT_BEG_XLARGE
    }
}

/// 達人モードの fontScale 別ヘッダー高さを返すヘルパー
func appHeaderHeightForExpert(_ fontScale: FontScale, hasBreadcrumb: Bool = true) -> CGFloat {
    switch (fontScale, hasBreadcrumb) {
    case (.system, true), (.standard, true):   return APP_HEADER_HEIGHT_EXP_BREADCRUMB
    case (.large, true):                       return APP_HEADER_HEIGHT_EXP_BREADCRUMB_LARGE
    case (.xLarge, true):                      return APP_HEADER_HEIGHT_EXP_BREADCRUMB_XLARGE
    case (.system, false), (.standard, false): return APP_HEADER_HEIGHT_EXP
    case (.large, false):                      return APP_HEADER_HEIGHT_EXP_LARGE
    case (.xLarge, false):                     return APP_HEADER_HEIGHT_EXP_XLARGE
    }
}

/// パック・グループ・アイテム行の最小高さを fontScale に応じて返す
/// 文字サイズ「大」「特大」では行間に余裕を持たせて視認性を上げる
func appRowHeight(_ fontScale: FontScale) -> CGFloat {
    switch fontScale {
    case .system, .standard: return 44
    case .large:             return 52
    case .xLarge:            return 60
    }
}

/// 最小モード時のアイテム行の高さ（1行と極小の中間）
func appMinimalRowHeight(_ fontScale: FontScale) -> CGFloat {
    (appRowHeight(fontScale) + appExtraSmallRowHeight(fontScale)) / 2
}

/// 極小モード時の行高さも fontScale に応じて調整する
func appExtraSmallRowHeight(_ fontScale: FontScale) -> CGFloat {
    switch fontScale {
    case .system, .standard: return 38
    case .large:             return 44
    case .xLarge:            return 50
    }
}

/// 行コンテナの上下余白。`frame(minHeight:)` だけでは内容が既に高い時に変化が出ないため、
/// 実際の行間を広げるには padding を増やす必要がある
func appRowVerticalPadding(_ fontScale: FontScale) -> CGFloat {
    switch fontScale {
    case .system, .standard: return 8
    case .large:             return 12
    case .xLarge:            return 16
    }
}

/// アイテム行の内側上下余白（極小モード時は0のまま）
func appItemContentVerticalPadding(_ fontScale: FontScale, isExtraSmall: Bool) -> CGFloat {
    if isExtraSmall { return 0 }
    switch fontScale {
    case .system, .standard: return 4
    case .large:             return 8
    case .xLarge:            return 12
    }
}
// iPadのマルチウィンドウ時に左上のシステムボタンとヘッダーが重ならないようにする余白
let IPAD_WINDOW_CONTROL_INSET : CGFloat = 64.0

//-------------------------------------- MAX関係

let APP_MAX_PACK_ROWS : Int = 30
let APP_MAX_PART_ROWS : Int = 30
let APP_MAX_PACK_ITEMS : Int = 3000

let APP_MAX_NAME_LEN : Int = 200     // .name 文字数（取り込み・復元で残す上限。サーバーの公開名称と同じ）
let APP_MAX_NAME_INPUT_LEN : Int = 50 // 編集画面で入力できる .name 文字数（詳しい内容はメモへ。これより長い既存の名前は切らずに残す）
let APP_MAX_MEMO_LEN : Int = 200     // .memo 文字数
let APP_MAX_TAG_LEN : Int = 16       // タグ1つの文字数
let APP_MAX_ITEM_TAGS : Int = 20     // アイテム1つに付けられるタグ数

let APP_MAX_WEIGHT_NUM : Int = 999999   // (g)
let APP_MAX_STOCK_NUM : Int  = 999      // 個数
let APP_MAX_NEED_NUM : Int   = 999      // 個数

// チャッピー(AI)
let AI_REQUIREMENT_MAX: Int = 1000     // 要望の最大文字数



//-------------------------------------- Color関係
//Color.primary        // テキスト用の主要カラー（ダーク/ライトで変化）
//Color.secondary      // 補助的なテキストカラー
//Color.accentColor    // アクセントカラー（アプリの強調色）
//Color.background     // 背景色
//Color.label          // テキストラベル用カラー
//Color.systemRed      // システムの赤色
//Color.systemBlue     // システムの青色
//Color.systemGray     // システムのグレー

// 文字表示色
let COLOR_TITLE: Color = .secondary         // App Name
let COLOR_NAME: Color = .primary
let COLOR_NAME_EMPTY: Color = .secondary
// メモは名前・重量より一段薄くして、読む順（名前→数量→メモ）を自然にする
let COLOR_MEMO: Color = Color(UIColor { traitCollection in
    if traitCollection.userInterfaceStyle == .dark {
        return UIColor(red: 235/255, green: 235/255, blue: 245/255, alpha: 0.45)
    } else {
        return UIColor(red: 60/255, green: 60/255, blue: 67/255, alpha: 0.45)
    }
})
let COLOR_WEIGHT: Color = .secondary
// 数量カプセルの「不足」の文字色（淡いオレンジの背景の上で読める、濃いめのオレンジ）
let COLOR_QUANTITY_UNDER: Color = Color(UIColor { traitCollection in
    if traitCollection.userInterfaceStyle == .dark {
        return UIColor(red: 1.00, green: 0.70, blue: 0.40, alpha: 1.0)
    } else {
        return UIColor(red: 0.74, green: 0.37, blue: 0.04, alpha: 1.0)
    }
})
// 追加操作のアイコンと説明文字の色（チェック・操作と同じ青にそろえる）
let COLOR_ADD_ACTION: Color = .accentColor
// 「公開中」バッジの控えめな緑（追加の色を青にしたあとも、公開中の目印は緑のまま残す）
let COLOR_PUBLISHED_BADGE: Color = Color(UIColor { traitCollection in
    if traitCollection.userInterfaceStyle == .dark {
        return UIColor(red: 0.42, green: 0.72, blue: 0.48, alpha: 1.0)
    } else {
        return UIColor(red: 0.22, green: 0.52, blue: 0.30, alpha: 1.0)
    }
})
// タグの色（ラベンダー）。パック一覧のタグ式アイコン・分類方式の選択・選択中のタグボタンの枠と塗りで統一する
// 青（チェック・操作・追加）・緑（公開中）・赤（削除）・オレンジ（編集中）のどれとも系統が違う色にしている
let COLOR_TAG: Color = Color(UIColor { traitCollection in
    if traitCollection.userInterfaceStyle == .dark {
        return UIColor(red: 0.72, green: 0.62, blue: 1.00, alpha: 1.0)
    } else {
        return UIColor(red: 0.56, green: 0.46, blue: 0.86, alpha: 1.0)
    }
})
// 選択中タグの文字色（濃いラベンダー）。塗りの上でも読めるよう、ライトは濃く・ダークは明るくする
let COLOR_TAG_TEXT: Color = Color(UIColor { traitCollection in
    if traitCollection.userInterfaceStyle == .dark {
        return UIColor(red: 0.80, green: 0.72, blue: 1.00, alpha: 1.0)
    } else {
        return UIColor(red: 0.42, green: 0.32, blue: 0.72, alpha: 1.0)
    }
})
// まとめて操作（選択モード）の色。行頭の選択丸と同じオレンジで、開始ボタン・下部の帯をそろえる
let COLOR_BULK: Color = .orange
// 数量パネル（吹き出し）の地の色。淡いクリーム色
// 青（チェック・操作）・緑（追加）・赤（削除）・オレンジ（まとめて操作）・ラベンダー（タグ）のどれとも重ならない色にしている
let COLOR_POPUP_BALLOON: Color = Color(UIColor { traitCollection in
    if traitCollection.userInterfaceStyle == .dark {
        return UIColor(red: 0.23, green: 0.21, blue: 0.16, alpha: 1.0)
    } else {
        return UIColor(red: 1.00, green: 0.97, blue: 0.88, alpha: 1.0)
    }
})

// View背景
let COLOR_BACK_VIEW: Color = Color(.systemGroupedBackground)
// 文字や数字の入力部背景
let COLOR_BACK_INPUT: Color = Color(.systemBackground)
// Popupの背景、Viewより濃い
let COLOR_BACK_POPUP: Color = Color(.systemGray3)
// 行（セル）の背景
let COLOR_ROW_BACK: Color = Color(.systemBackground)
// グループセクション、カプセル色
let COLOR_ROW_GROUP: Color = Color(UIColor { traitCollection in
    if traitCollection.userInterfaceStyle == .dark {
        return .systemGray4
    } else {
        return .systemGray6
    }
})
// 行の下線色（ほんのり青みのある薄いグレー。黒・白の線より行のまとまりが柔らかく見える）
let COLOR_LIST_SEPARATOR: Color = Color(UIColor { traitCollection in
    if traitCollection.userInterfaceStyle == .dark {
        return UIColor(red: 0.70, green: 0.78, blue: 0.95, alpha: 0.26)
    } else {
        return UIColor(red: 0.20, green: 0.28, blue: 0.45, alpha: 0.18)
    }
})


//-------------------------------------- Font関係
//Text("タイトル").font(.largeTitle)
//Text("見出し").font(.title)
//Text("サブ見出し").font(.title2)
//Text("本文").font(.body)
//Text("キャプション").font(.caption)
//Text("脚注").font(.footnote)

// パック名・グループ名・アイテム名のフォントサイズ。
// .title2(22pt) → .title3(20pt) に下げて控えめなサイズに調整
let FONT_NAME: Font = .title3
let FONT_MEMO: Font = .caption
let FONT_WEIGHT: Font = .body
let FONT_STOCK: Font = .body

let FONT_EDIT: Font = .body



//-------------------------------------- Setting 初期値

// 新規追加の位置
let DEF_insertionPosition: InsertionPosition = .head
// 必要重量を表示する
let DEF_showNeedWeight = true
// 重量計1000gからkg表示
let DEF_weightDisplayInKg = true
// チェックONで在庫数を満たす
let DEF_linkCheckWithStock = true
// チェックOFFで在庫数を0にする
let DEF_linkCheckOffWithZero = true
// ヘッダーの説明を表示するモード（初心者／上級者）
let DEF_displayMode: DisplayMode = .beginner
// 外観モード（自動／ライト／ダーク）
let DEF_appearanceMode: AppearanceMode = .automatic
// 文字サイズ（自動／標準／大／特大）
let DEF_fontScale: FontScale = .system
// 行の最大表示行数（name／memo）
let DEF_rowTextLines: RowTextLines = .minimal
// 編集操作に応じて自動で並び替え　　Auto Reorder on Edit
let DEF_autoItemReorder = true
// 編集画面のデザイン（旧デザイン／新デザイン V3.6）。アイテム編集とパック・グループ編集シートに効く
let DEF_editLayout: EditLayout = .v36
// 手元にある数の呼び方（在庫数／用意数／準備数／所持数）
let DEF_stockTerm: StockTerm = .ready

/// 不揮発保存する
enum AppStorageKey {
    // 新規追加の位置
    static let insertionPosition = "setting.insertionPosition"
    // 必要重量を表示する
    static let showNeedWeight = "setting.showNeedWeight"
    // 重量計1000gからkg表示
    static let weightDisplayInKg = "setting.weightDisplayInKg"
    // チェックONで在庫数を満たす
    static let linkCheckWithStock = "setting.linkCheckWithStock"
    // チェックOFFで在庫を0にする
    static let linkCheckOffWithZero = "setting.linkCheckOffWithZero"
    // 表示モード（初心者／上級者）
    static let displayMode = "setting.displayMode"
    // 外観モード（自動／ライト／ダーク）
    static let appearanceMode = "setting.appearanceMode"
    // 文字サイズ（自動／標準／大／特大）
    static let fontScale = "setting.fontScale"
    // 行の表示行数（name／memo）
    static let rowTextLines = "setting.rowTextLines"
    // 編集操作に応じて自動で並び替え　　Auto Reorder on Edit
    static let autoItemReorder = "setting.autoItemReorder"
    // AI生成画面での要望テキスト（作成モード用）。モード別に保持して書きかけを分ける
    static let aiRequirementTextCreate = "aiCreate.requirementText.create"
    // AI生成画面での要望テキスト（修正モード用）。修正中の入力を作成モードと別枠で保存する
    static let aiRequirementTextEdit = "aiCreate.requirementText.edit"
    // 購入通知済みのトランザクションIDを永続化するためのキー（重複アラート抑止用）
    static let aiPurchaseNotifiedTransactionIds = "aiCreate.notifiedTransactions"
    // 購入失敗のアラートを重複表示しないためのキー（失敗ごとに一度だけ案内する）
    static let aiPurchaseFailedTransactionIds = "aiCreate.failedTransactions"
    // 広告視聴で付与される特典アイコンの個数を保持する
    static let aiAdRewardStamps = "aiCreate.adRewardStamps"
    // ダイアルの見た目
    static let dialStyle = "packlin.dialStyle"
    // ダイアル感度の詳細設定
    static let dialTuning = "packlin.dialTuning"
    // 作者ニックネーム（公開されます）。空文字は「匿名」を意味する
    static let authorNickname = "publish.authorNickname"
    // 作者ニックネームを一度でも明示確定したか（空のまま公開を選んだ場合も true）
    static let authorNicknameConfigured = "publish.authorNicknameConfigured"
    // 公開パックの取込回数（累計）。一定回数ごとにリワード広告を挟むための判定に使う
    static let publicPackImportCount = "publicPack.importCount"
    // アイテム縦覧のタグ一覧の表示高さ（pt。ハンドルのドラッグで変更。0 は既定の2行ぶん）
    static let itemBrowseTagAreaHeight = "itemBrowse.tagAreaHeight"
    // アイテム縦覧で逆順にしている並べ替え条件（ItemSortOption.rawValue、空なら全て正順）
    static let itemBrowseReversedSort = "itemBrowse.reversedSort"
    // アイテム詳細の数量をダイアルで操作する（false はステッパ）
    static let itemQuantityUsesDial = "itemEdit.quantityUsesDial"
    // 編集画面のデザイン（旧デザイン／新デザイン V3.6）。アイテム編集とパック・グループ編集シートに効く
    static let editLayout = "setting.editLayout"
    /// アップデートで旧デザインのままにした人へ、新デザインを勧めるアラートをまだ出していない
    static let editLayoutRecommendPending = "setting.editLayout.recommendPending"
    // 手元にある数の呼び方（在庫数／用意数／準備数／所持数）
    static let stockTerm = "setting.stockTerm"
    // アイテム一覧・縦覧で、残り（未チェックで必要数のあるもの）だけを表示する
    static let itemListRemainingFilter = "itemList.remainingFilter"
}

//-------------------------------------- 公開パック（モチメモ）
let PUBLIC_PACK_PAGE_SIZE = 20 // 公開パック一覧の1ページ取得件数（上位20件ずつ）
/// 公開パックの取込で、何回ごとにリワード広告視聴を求めるか（3回ごと）
let PUBLIC_PACK_IMPORT_AD_INTERVAL = 3

/// デバイス本来の優先言語コード
/// `Locale.current` はアプリの対応ローカライズに丸められるため、
/// 公開ロケールの登録・絞り込みにはデバイスの preferredLanguages を優先する
func devicePreferredLanguageCode() -> String? {
    if let preferred = Locale.preferredLanguages.first {
        let language = Locale(identifier: preferred).language
        let code = language.languageCode?.identifier
        if let code, code.isEmpty == false {
            // 繁体字中国語はサーバのロケール列と合わせて zh-Hant として扱う
            if code == "zh", language.script?.identifier == "Hant" {
                return "zh-Hant"
            }
            return code
        }
    }
    let currentLanguage = Locale.current.language
    if currentLanguage.languageCode?.identifier == "zh",
       currentLanguage.script?.identifier == "Hant" {
        // Locale.current に丸められた場合も繁体字は区別する
        return "zh-Hant"
    }
    return currentLanguage.languageCode?.identifier
}

//-------------------------------------- パックJSON関係
let PACK_JSON_DTO_PRODUCT_NAME = "Packlin" // 生成ファイルの出自判定に利用
let PACK_JSON_DTO_COPYRIGHT = "2025_sumpo@azukid.com" // 差異あれば読み込みエラー
let PACK_JSON_DTO_VERSION   = "3.0" // マイグレーション用
let PACK_FILE_EXTENSION = "packlin" // 共有するファイルの拡張子
let PACK_FILE_UTTYPE = UTType(filenameExtension: PACK_FILE_EXTENSION) ?? .data // ファイルピッカーで使用


//-------------------------------------- azuki-api / OpenAI 関連
/// azuki-api のベースURL。実行時に403などが発生した場合はConfigで差し替える想定
#if DEBUG && targetEnvironment(simulator)
//------------------------- DEBUGモード（シミュレータのみ）
// シミュレータではローカルスタブ（ngrok経由）に接続する。
// DEBUGモードでも実機は下の #else 側（本番）に接続する。
// Local server
// ATS設定：App Transport Security Settings：Allow Arbitrary Loads=Yes
// ローカルサーバを起動する
//   % npx wrangler dev --local
// 実機接続するため ngrok により localhost を公開する
//   $ ngrok http 8787　　＜起動により表示された公開URLを下記へコピペする
// fastlane snapshot の撮影中は、ngrok が止まっていても公開パックが写るよう本番に接続する
let AZUKI_API_BASE_URL = SnapshotSupport.isRunningSnapshot
    ? URL(string: "https://azuki-api.azukid.com")!
    : URL(string: "https://muriel-chestnutty-unprecedentedly.ngrok-free.dev")! // ← ngrok の URL に差し替える
#else
//------------------------- 本番接続（RELEASEモード全般、および DEBUGモードの実機）
// TestFlightでは、RELEASEモードで本番同様だが、購入はSandboxテストモードで動作するので課金されない！
// DEBUGモードの実機もここに来るため、実機デバッグ時は本番サーバに接続する。
// Cloudflare Workers & Pagesへデプロイする
//   % npx wrangler deploy
// 本番 Deploy server
let AZUKI_API_BASE_URL = URL(string: "https://azuki-api.azukid.com")!
#endif

/// 消費型クレジットの商品ID群（azuki-api側の環境変数：IAP_PRODUCT_CREDIT_MAP と一致させる）
/// - Note: 配信地域ごとにIDが異なるため、日本向けとその他地域向けで定数を分けて管理する
/// AI利用券の金額表示をLocaleに合わせて切り替えるための構造体
struct AzukiCreditPurchaseOption: Hashable {
    /// StoreKitの商品ID（日本向け）
    let productIdJapan: String
    /// StoreKitの商品ID（その他地域向け）
    let productIdGlobal: String
    /// 日本語表示向けの税込価格（円）
    let priceYen: Int
    /// 英語表示向けの税込価格（ドル）
    let priceUsd: Decimal
    /// 加算されるAI利用券の枚数
    let tickets: Int

    /// 端末のLocaleから実際に利用すべき商品IDを決定する
    /// - Parameter locale: 現在のLocale（地域と言語を判定する）
    /// - Returns: 日本なら日本向けID、それ以外なら海外向けID
    func productId(for locale: Locale) -> String {
        if isJapan(locale: locale) {
            return productIdJapan
        }
        return productIdGlobal
    }

    /// すべての地域向けIDを配列として返す（トランザクション再検証等で利用）
    var allProductIds: [String] {
        Array(Set([productIdJapan, productIdGlobal]))
    }

    /// 与えられた商品IDがこのオプションに該当するかを判定する
    /// - Parameter productId: StoreKitから返ってきた商品ID
    /// - Returns: 日本向けまたは海外向けIDのいずれかと一致すればtrue
    func contains(productId: String) -> Bool {
        if productId == productIdJapan {
            return true
        }
        return productId == productIdGlobal
    }

    /// アプリのLocaleに応じた価格文字列を返す
    /// - Parameter locale: SwiftUIから渡される現在のLocale
    /// - Returns: 「¥50」や「$0.50」のような通貨文字列
    func localizedPriceString(for locale: Locale) -> String {
        // 日本語のLocaleでは円表記にする
        if isJapan(locale: locale) {
            let formatter = NumberFormatter()
            formatter.locale = Locale(identifier: "ja_JP")
            formatter.numberStyle = .currency
            formatter.currencyCode = "JPY"
            formatter.maximumFractionDigits = 0
            let number = NSNumber(value: priceYen)
            if let formatted = formatter.string(from: number) {
                return formatted
            }
            // フォーマット失敗時は簡易文字列へフォールバック
            return "¥\(priceYen)"
        }
        // その他の地域はドル表記
        // NumberFormatterでドル価格を2桁固定表示する
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.numberStyle = .currency
        formatter.currencyCode = "USD"
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        let number = NSDecimalNumber(decimal: priceUsd)
        if let formatted = formatter.string(from: number) {
            return formatted
        }
        // フォーマットに失敗した場合は素直な文字列へフォールバック
        return "$\(number.stringValue)"
    }

    /// ロケールに応じたボタン表示文言を返す
    /// - Parameter locale: 文字列判定に利用するLocale
    /// - Returns: 日本語なら「5枚：¥50」、英語なら「Get 5 tickets: $0.50」など
    func localizedButtonTitle(for locale: Locale) -> String {
        let priceText = localizedPriceString(for: locale)
        if isJapan(locale: locale) {
            // 日本語環境では従来の表記を踏襲する
            return "\(tickets)枚：\(priceText)"
        }
        // 英語環境では「credits」を用いた案内に切り替える
        return "Get \(tickets) tickets: \(priceText)"
    }

    /// Localeの地域情報から日本かどうかを判定する
    /// - Parameter locale: 地域コードを含むLocale
    /// - Returns: 日本ならtrue、それ以外ならfalse
    private func isJapan(locale: Locale) -> Bool {
        if let regionCode = locale.region?.identifier.lowercased() {
            if regionCode == "jp" {
                return true
            }
        }
        // regionCodeが取得できないケースに備えてidentifierも確認する
        let identifier = locale.identifier.lowercased()
        if identifier.contains("_jp") || identifier.contains("-jp") {
            return true
        }
        return false
    }
}

/// AI利用券の購入を受け付けるか
/// false の間はチャッピーの購入メニューを出さず、利用券が無いときは広告を見て送信する案内にする
/// （過去に購入済みの利用券や、購入トランザクションの復旧処理はそのまま動く）
let AI_TICKET_PURCHASE_ENABLED = false

/// 購入オプション定義      productIdは、App Store Connect アプリ内課金の「製品ID」
///  IDを変更や追加した場合、azuki-api側の環境変数 IAP_PRODUCT_CREDIT_MAP を更新すること
let AZUKI_CREDIT_PURCHASE_OPTIONS: [AzukiCreditPurchaseOption] = [
    AzukiCreditPurchaseOption(
        productIdJapan:  "AiTickets_1_JPY", // 日本：¥50 / +1枚
        productIdGlobal: "AiTickets_1_USD", // 他地域：$0.49 / +1tickets
        priceYen: 50,
        priceUsd: 0.49,
        tickets: 1
    ),
    AzukiCreditPurchaseOption(
        productIdJapan:  "AiTickets_5_JPY", // 日本：¥150 / +5枚
        productIdGlobal: "AiTickets_5_USD", // 他地域：$1.49 / +5tickets
        priceYen: 150,
        priceUsd: 1.49,
        tickets: 5
    ),
]
/// 1回の生成で消費するクレジット数。サーバー側と数値を合わせるため定数化
let CHATGPT_GENERATION_CREDIT_COST = 1
