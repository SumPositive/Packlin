//
//  QuantityCapsuleState.swift
//  PackList
//

import SwiftUI

enum QuantityCapsuleState {
    case under
    case just
    case over

    // 充足はテーマ色、不足は全テーマ共通のオレンジで示す
    func foregroundStyle(in palette: PacklinPalette) -> Color {
        switch self {
        case .just:
            return palette.action
        case .under:
            // 不足は淡いオレンジの背景に、濃いめのオレンジの文字で控えめに知らせる
            return COLOR_QUANTITY_UNDER
        case .over:
            // 超過時は重量と同じ補助文字色を使う
            return palette.secondaryText
        }
    }

    func backgroundStyle(defaultColor: Color, in palette: PacklinPalette) -> Color {
        switch self {
        case .just:
            return palette.filledQuantity
        case .under:
            // 不足を淡いオレンジで区別する
            return Color(UIColor { traitCollection in
                if traitCollection.userInterfaceStyle == .dark {
                    return UIColor.systemOrange.withAlphaComponent(0.28)
                }
                return UIColor.systemOrange.withAlphaComponent(0.15)
            })
        case .over:
            return defaultColor
        }
    }
}
