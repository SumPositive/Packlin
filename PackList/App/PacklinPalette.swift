// 外観モードの配色を画面全体で共有し、自動では端末の外観に追従する
import SwiftUI

private extension Color {
    // デザイン案の sRGB 値をそのまま指定する
    init(packlinRGB value: UInt32) {
        self.init(.sRGB,
                  red: Double((value / 65536) % 256) / 255,
                  green: Double((value / 256) % 256) / 255,
                  blue: Double(value % 256) / 255)
    }
}

struct PacklinPalette: Equatable {
    let header: Color
    let canvas: Color
    let action: Color
    let tag: Color
    let tagBackground: Color
    // 標準のライトとダークでは従来の素材や背景を共用する
    let usesSystemColors: Bool
    let isDark: Bool
    private var isHardBoiled: Bool { isDark && !usesSystemColors }

    // 一覧の名前はアイボリー、重量とメモはスモークグレーで統一する
    var nameText: Color { isHardBoiled ? Color(packlinRGB: 0xE8E3D9) : COLOR_NAME }
    var secondaryText: Color { isHardBoiled ? Color(packlinRGB: 0xA49F95) : COLOR_WEIGHT }
    var memoText: Color { isHardBoiled ? secondaryText : COLOR_MEMO }
    // 明るい真鍮色の上では暗い文字と記号を使う
    var onAction: Color { isHardBoiled ? canvas : .white }

    // ライトでは淡い面に濃い操作色を重ね、タグと不足表示を区別する
    private init(header: UInt32, canvas: UInt32, action: UInt32, tag: UInt32, tagBackground: UInt32, isDark: Bool = false) {
        self.header = Color(packlinRGB: header)
        self.canvas = Color(packlinRGB: canvas)
        self.action = Color(packlinRGB: action)
        self.tag = Color(packlinRGB: tag)
        self.tagBackground = Color(packlinRGB: tagBackground)
        usesSystemColors = false
        self.isDark = isDark
    }

    static let mint = PacklinPalette(header: 0xD7F6EF, canvas: 0xF0FBF8, action: 0x086D68,
                                     tag: 0x674CA4, tagBackground: 0xEEE7FF)
    static let peach = PacklinPalette(header: 0xFFDFDC, canvas: 0xFFF6EA, action: 0xA53651,
                                      tag: 0x963955, tagBackground: 0xFFE3EB)
    static let ramune = PacklinPalette(header: 0xCFEAFF, canvas: 0xEBF5FF, action: 0x285AA7,
                                       tag: 0x3D5494, tagBackground: 0xE2EAFF)

    // 黒革を思わせる背景に真鍮色の操作部と銀色のタグを合わせる
    static let hardBoiled = PacklinPalette(header: 0x282725, canvas: 0x101113, action: 0xD6B875,
                                          tag: 0xB5C3CD, tagBackground: 0x303A42, isDark: true)

    // 標準のライトとダークはシステム色と半透明素材を維持する
    private init(systemScheme: ColorScheme) {
        header = COLOR_ROW_GROUP
        canvas = Color(.systemGroupedBackground)
        action = .blue
        tag = COLOR_TAG
        tagBackground = COLOR_TAG.opacity(0.16)
        usesSystemColors = true
        isDark = systemScheme == .dark
    }

    static let light = PacklinPalette(systemScheme: .light)
    static let dark = PacklinPalette(systemScheme: .dark)

    var headerStyle: AnyShapeStyle {
        // ライトのナビヘッダーだけ白を25%混ぜ、スクロール中も下の行が透けないようにする
        if isHardBoiled { return AnyShapeStyle(header) }
        return usesSystemColors ? AnyShapeStyle(Material.thin) : AnyShapeStyle(header.mix(with: .white, by: 0.25))
    }

    var footerStyle: AnyShapeStyle {
        // 編集画面下部の操作帯は元の濃さを保つ
        usesSystemColors ? AnyShapeStyle(Material.thin) : AnyShapeStyle(header)
    }

    // 一覧のセルは上4割を地の色、下6割を同系色へ変える。数量カプセルが埋もれないよう header より淡く止める
    // 標準のライトは白から淡いグレー、ダークは黒から濃いグレーにする
    var rowStyle: AnyShapeStyle {
        let top: Color
        let bottom: Color
        if isHardBoiled {
            top = Color(packlinRGB: 0x191919)
            bottom = Color(packlinRGB: 0x302E2A)
        } else {
            top = usesSystemColors ? COLOR_ROW_BACK : .white
            bottom = usesSystemColors ? Color(.systemGray5) : canvas.mix(with: header, by: 0.5)
        }
        // 地の色からゆっくり濃くなり、グラデーションの残り1/3で急に濃くなるよう、3乗のカーブに沿って色を置く
        let stops = (0...6).map { step in
            let progress = Double(step) / 6
            return Gradient.Stop(color: top.mix(with: bottom, by: pow(progress, 3)),
                                 location: 0.4 + progress * 0.6)
        }
        return AnyShapeStyle(LinearGradient(stops: stops, startPoint: .top, endPoint: .bottom))
    }

    // セル下端の色に埋もれないよう、進み具合のバーの下地をセルと離れた色にする
    // ライト系は白に操作色を2割だけ混ぜ、途中の緑や完了の操作色とは見分けられる淡さに止める
    // ダーク系はセル下端より一段明るいグレーにする（黒ではセルの上部と見分けられない）
    var rowProgressTrack: Color {
        if isHardBoiled { return Color(packlinRGB: 0x4A463F) }
        return isDark ? Color(.systemGray3) : Color.white.mix(with: action, by: 0.2)
    }

    var headerTint: Color { usesSystemColors ? .primary : action }
    var tagText: Color { usesSystemColors ? COLOR_TAG_TEXT : tag }
    var filledQuantity: Color {
        if isHardBoiled { return Color(packlinRGB: 0x443B28) }
        return usesSystemColors ? Color(.systemBlue).opacity(isDark ? 0.32 : 0.14) : header
    }
}

extension AppearanceMode {
    // 自動では端末に合わせて従来のライトとダークを切り替える
    func palette(for systemScheme: ColorScheme) -> PacklinPalette {
        switch self {
        case .automatic: systemScheme == .dark ? .dark : .light
        case .light: .light
        case .mint: .mint
        case .peach: .peach
        case .ramune: .ramune
        case .dark: .dark
        case .hardBoiled: .hardBoiled
        }
    }
}

extension EnvironmentValues {
    @Entry var packlinPalette: PacklinPalette = .light
}

// 設定変更時に画面を作り直さず、表示中のシートにも新しい配色を渡す
struct PacklinAppearance: ViewModifier {
    let mode: AppearanceMode
    /// false では何もしない（元のシートのナビへ積む画面は、そのシートの配色を引き継ぐ）
    var isEnabled = true
    @Environment(\.colorScheme) private var colorScheme

    @ViewBuilder
    func body(content: Content) -> some View {
        if isEnabled {
            let palette = mode.palette(for: colorScheme)
            content
                .environment(\.packlinPalette, palette)
                .accentColor(palette.usesSystemColors ? nil : palette.action)
                .preferredColorScheme(mode.colorScheme)
        } else {
            content
        }
    }
}
