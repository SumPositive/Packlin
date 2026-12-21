//
//  RowCapsule.swift
//  PackList
//
//  パック・グループ・アイテム行と合計重量で共通に使う、重量の表記とカプセル
//  表記や見た目を変えるときはここだけを直す
//

import SwiftUI

/// 行に出す重量ラベル
struct RowWeightLabel {
    let text: String
    /// まだ何も積んでいない（在庫0で必要重量だけを出している）。薄く表示する
    let isPending: Bool
}

/// 重量の表記
enum RowWeightFormatter {
    /// 1000g未満はgのまま、1000g以上は設定に応じてkg（小数第一位）で表示する
    static func weight(_ weight: Int, inKg: Bool) -> String {
        if inKg, 1000 <= weight {
            let kilogram = Double(weight) / 1000.0
            return "\(kilogram.oneDecimalGrouped)\(String(localized: "kg"))"
        }
        return "\(weight.decimalGrouped)\(String(localized: "g"))"
    }

    /// 「在庫/必要」の表記。単位は末尾にだけ付ける
    static func progress(stock: Int, need: Int, inKg: Bool) -> String {
        if 0 < need, stock == need {
            return weight(need, inKg: inKg)
        }
        if inKg, 1000 <= stock || 1000 <= need {
            let stockKilogram = Double(stock) / 1000.0
            let needKilogram = Double(need) / 1000.0
            return "\(stockKilogram.oneDecimalGrouped)/\(needKilogram.oneDecimalGrouped)\(String(localized: "kg"))"
        }
        return "\(stock.decimalGrouped)/\(need.decimalGrouped)\(String(localized: "g"))"
    }

    /// パック・グループ・合計の重量ラベル。出すものが無ければ nil
    /// 在庫0のときは「0/2.6kg」とせず、必要重量だけを薄く出す
    static func label(stock: Int, need: Int, showNeed: Bool, inKg: Bool) -> RowWeightLabel? {
        if showNeed {
            guard 0 < stock || 0 < need else { return nil }
            if stock == 0 {
                return RowWeightLabel(text: weight(need, inKg: inKg), isPending: true)
            }
            return RowWeightLabel(text: progress(stock: stock, need: need, inKg: inKg), isPending: false)
        } else {
            guard 0 < stock else { return nil }
            return RowWeightLabel(text: weight(stock, inKg: inKg), isPending: false)
        }
    }
}

/// 重量・数量のカプセル
/// 文字は絶対に折り返さない。収まらないときは外側の ViewThatFits で行レイアウト自体を切り替える
struct RowCapsule: View {
    @Environment(\.packlinPalette) private var palette
    let text: String
    let state: QuantityCapsuleState
    /// 充足以外のときの背景色（置く場所の背景に合わせる）
    var defaultBackground: Color = COLOR_ROW_GROUP
    /// まだ何も積んでいない重量。文字を薄くする
    var isPending: Bool = false
    var horizontalPadding: CGFloat = 5
    var verticalPadding: CGFloat = 3

    init(_ text: String,
         state: QuantityCapsuleState,
         defaultBackground: Color = COLOR_ROW_GROUP,
         isPending: Bool = false,
         horizontalPadding: CGFloat = 5,
         verticalPadding: CGFloat = 3) {
        self.text = text
        self.state = state
        self.defaultBackground = defaultBackground
        self.isPending = isPending
        self.horizontalPadding = horizontalPadding
        self.verticalPadding = verticalPadding
    }

    init(_ label: RowWeightLabel,
         state: QuantityCapsuleState,
         defaultBackground: Color = COLOR_ROW_GROUP) {
        self.init(label.text,
                  state: state,
                  defaultBackground: defaultBackground,
                  isPending: label.isPending)
    }

    var body: some View {
        RowSlashText(text: text,
                     color: isPending ? Color(.tertiaryLabel) : state.foregroundStyle(in: palette))
            .font(FONT_WEIGHT)
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .background(
                Capsule()
                    .fill(state.backgroundStyle(defaultColor: defaultBackground, in: palette))
            )
    }
}

/// 「12/34」「1,200g」「1.2/2.6kg」を1行で出す
/// ・スラッシュ前後を詰める
/// ・数字は等幅にして、上下の行で桁がそろい、数が変わっても文字が揺れないようにする
/// ・末尾の単位（g・kg）は一段小さく薄くして、数字を目立たせる
struct RowSlashText: View {
    let text: String
    let color: Color
    /// 単位の文字の大きさ（数字より一段小さく）
    var unitFont: Font = .footnote

    var body: some View {
        let (number, unit) = Self.splitUnit(text)
        Group {
            if let slashIndex = number.firstIndex(of: "/") {
                let left = String(number[..<slashIndex])
                let right = String(number[number.index(after: slashIndex)...])
                HStack(spacing: 1) {
                    Text(verbatim: left)
                    Text(verbatim: "/")
                    numberWithUnit(right, unit: unit)
                }
            } else {
                numberWithUnit(number, unit: unit)
            }
        }
        .foregroundStyle(color)
        .monospacedDigit()
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
    }

    private func numberWithUnit(_ number: String, unit: String) -> Text {
        guard !unit.isEmpty else { return Text(verbatim: number) }
        return Text(verbatim: number)
            + Text(verbatim: unit)
                .font(unitFont)
                .foregroundStyle(color.opacity(0.7))
    }

    /// 末尾の単位を切り分ける（数字・区切り記号・スラッシュ以外が続く部分を単位とみなす）
    static func splitUnit(_ text: String) -> (number: String, unit: String) {
        let numberChars = Set("0123456789.,/ \u{00A0}\u{202F}'")
        var unitStart = text.endIndex
        while unitStart > text.startIndex {
            let previous = text.index(before: unitStart)
            if numberChars.contains(text[previous]) { break }
            unitStart = previous
        }
        // 全部が単位扱いになる（数字が無い）ときは切り分けない
        guard unitStart != text.startIndex else { return (text, "") }
        return (String(text[..<unitStart]), String(text[unitStart...]))
    }
}
