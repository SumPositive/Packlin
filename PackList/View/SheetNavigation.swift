//
//  SheetNavigation.swift
//  PackList
//
//  シートの中から別の画面を開くときは、シートを重ねずに元シートのナビへ積む（Sokone と同じ）
//  ・シートの NavigationStack の根元に sheetNavigationHost() を付ける
//  ・その中のヘルプ（？）などは、環境の sheetPush があれば積み、無ければ従来どおりシートで開く
//  ・単独のシートにも、積まれる画面にもなる画面は SheetNavigationContainer で包み、積むときは NavigationStack を外す
//  ・どのシートも同じ見た目にそろえる：左上の閉じるボタン（SheetCloseButton）、
//    テーマの地の色の中身（sheetContentBackground）、透けない背景（opaqueSheetBackground）
//

import SwiftUI

/// 元シートのナビへ積む画面（中身は呼び出し元が作る）
private struct SheetPushedPage: Hashable, Identifiable {
    let id = UUID()
    let content: AnyView

    static func == (lhs: SheetPushedPage, rhs: SheetPushedPage) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// 元シートのナビへ画面を積む操作。同じシートの間は同じ id にし、環境の変化で画面を作り直させない
struct SheetPushAction: Equatable {
    let id: UUID
    let perform: (AnyView) -> Void

    func callAsFunction(_ view: AnyView) { perform(view) }

    static func == (lhs: SheetPushAction, rhs: SheetPushAction) -> Bool { lhs.id == rhs.id }
}

extension EnvironmentValues {
    /// シートの中で画面を積む（シートの外では nil）
    @Entry var sheetPush: SheetPushAction? = nil
}

private struct SheetNavigationHost: ViewModifier {
    @Binding var isPushing: Bool
    @State private var page: SheetPushedPage?
    @State private var actionID = UUID()

    func body(content: Content) -> some View {
        content
            .environment(\.sheetPush, SheetPushAction(id: actionID) { view in
                page = SheetPushedPage(content: view)
            })
            .navigationDestination(item: $page) { page in
                page.content
            }
            .onChange(of: page == nil) { _, isRoot in
                isPushing = !isRoot
            }
    }
}

extension View {
    /// シートの NavigationStack の根元に付け、中で開くヘルプなどをこのナビへ積めるようにする
    /// - isPushing: 積んでいる間 true（中身ぴったりの低いシートを、積んでいる間だけ引き上げるため）
    func sheetNavigationHost(isPushing: Binding<Bool> = .constant(false)) -> some View {
        modifier(SheetNavigationHost(isPushing: isPushing))
    }
}

/// 単独のシートとしても、元シートのナビへ積む画面としても使う画面の入れ物
/// 積むときは元シートの NavigationStack を使い、自前の NavigationStack を作らない
struct SheetNavigationContainer<Content: View>: View {
    let isPushed: Bool
    @ViewBuilder let content: Content

    var body: some View {
        if isPushed {
            content
        } else {
            NavigationStack { content }
        }
    }
}

extension EnvironmentValues {
    /// シートの中の画面か（地の色にシート上端のグラデーションを含めるかを決める）
    @Entry var isPacklinSheet = false
}

/// シートの地の色。後ろの画面と同じ地の色でも境目が分かるよう、上端にテーマの操作色のグラデーションを重ねる（Sokone と同じ）
/// 線は引かず、上から下へ薄くする。ダークは強め、ライトは控えめに重ねる
struct SheetBackground: View {
    @Environment(\.packlinPalette) private var palette

    var body: some View {
        ZStack(alignment: .top) {
            palette.canvas
            // 標準のライトとダークは色を付けず、ダークは白、ライトは黒を重ねて明暗だけで境目を示す
            let edge: Color = palette.usesSystemColors ? (palette.isDark ? .white : .black) : palette.action
            let strength: (top: Double, middle: Double) = palette.usesSystemColors
                ? (palette.isDark ? (0.30, 0.10) : (0.12, 0.04))
                : (palette.isDark ? (0.42, 0.14) : (0.16, 0.05))
            LinearGradient(colors: [edge.opacity(strength.top), edge.opacity(strength.middle), .clear],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: 96)
        }
        .accessibilityHidden(true)
    }
}

/// シートの背面が透けないよう、テーマの地の色で不透過にする
/// （iOS 26 のシートは中くらいの高さで半透明になり、後ろの一覧が透けて読みにくいため）
private struct OpaqueSheetBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .environment(\.isPacklinSheet, true)
            .presentationBackground { SheetBackground() }
    }
}

extension View {
    /// シートの背景をテーマの地の色で不透過にする（シートの中身の根元に付ける）
    func opaqueSheetBackground() -> some View {
        modifier(OpaqueSheetBackground())
    }
}

/// シート左上の閉じるボタン。どのシートも同じ大きさの下向きの山型にそろえる
struct SheetCloseButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "chevron.down")
                .imageScale(.large)
                .symbolRenderingMode(.hierarchical)
        }
        .accessibilityLabel(Text("screen.help.close"))
    }
}

/// シートの一覧やフォームの地を、テーマの地の色にそろえる
/// シートの中では、上端のグラデーションを隠さないようシートと同じ地を敷く
private struct SheetContentBackground: ViewModifier {
    @Environment(\.packlinPalette) private var palette
    @Environment(\.isPacklinSheet) private var isSheet

    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .background {
                Group {
                    if isSheet { SheetBackground() } else { palette.canvas }
                }
                .ignoresSafeArea()
            }
    }
}

extension View {
    /// シートの一覧やフォームの地を、テーマの地の色にする（標準のライトとダークではグループ一覧の地と同じ色）
    func sheetContentBackground() -> some View {
        modifier(SheetContentBackground())
    }
}
