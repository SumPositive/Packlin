//
//  QuantityCapsuleState.swift
//  PackList
//

import SwiftUI

enum QuantityCapsuleState {
    case under
    case just
    case over

    var foregroundStyle: Color {
        switch self {
        case .just:
            return .blue
        case .under:
            // 不足は淡いオレンジの背景に、濃いめのオレンジの文字で控えめに知らせる
            return COLOR_QUANTITY_UNDER
        case .over:
            return COLOR_WEIGHT
        }
    }

    func backgroundStyle(defaultColor: Color) -> Color {
        switch self {
        case .just:
            return Color(UIColor { traitCollection in
                if traitCollection.userInterfaceStyle == .dark {
                    return UIColor.systemBlue.withAlphaComponent(0.32)
                }
                return UIColor.systemBlue.withAlphaComponent(0.14)
            })
        case .under:
            // 充足の青と同じ淡さのオレンジ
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
