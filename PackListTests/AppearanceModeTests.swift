// 設定の引き継ぎと端末の外観に応じた配色を確認する
import SwiftUI
import Testing
@testable import Packlin

struct AppearanceModeTests {
    @Test("従来のライト設定とミントを区別して読み込む")
    func legacyLight() {
        #expect(AppearanceMode(rawValue: "light") == .light)
        #expect(AppearanceMode(rawValue: "mint") == .mint)
        #expect(PacklinPalette.light.usesSystemColors)
        #expect(!PacklinPalette.mint.usesSystemColors)
    }

    @Test("自動は端末に合わせて従来のライトとダークを使う")
    func automaticAppearance() {
        let mode = AppearanceMode.automatic
        #expect(mode.colorScheme == nil)
        #expect(mode.palette(for: .light) == .light)
        #expect(mode.palette(for: .dark) == .dark)
    }

    // 端末がライトでも専用のダーク配色を維持する
    @Test("ハードボイルドを標準ダークとは別に保存する")
    func hardBoiledAppearance() {
        let mode = AppearanceMode.hardBoiled
        #expect(AppearanceMode(rawValue: "hardBoiled") == mode)
        #expect(mode.colorScheme == .dark)
        let palette = mode.palette(for: .light)
        #expect(palette.isDark)
        #expect(!palette.usesSystemColors)
        #expect(palette.action != PacklinPalette.dark.action)
        #expect(palette.onAction == palette.canvas)
    }

    @Test("明示的に選んだ配色は端末の外観が変わっても維持する")
    func fixedAppearance() {
        let themes: [(AppearanceMode, PacklinPalette)] = [
            (.light, .light), (.mint, .mint), (.peach, .peach), (.ramune, .ramune), (.dark, .dark),
            (.hardBoiled, .hardBoiled)
        ]
        for (mode, palette) in themes {
            let scheme: ColorScheme = palette.isDark ? .dark : .light
            #expect(mode.colorScheme == scheme)
            #expect(mode.palette(for: .light) == palette)
            #expect(mode.palette(for: .dark) == palette)
            #expect(AppearanceMode(rawValue: mode.rawValue) == mode)
        }
    }
}
