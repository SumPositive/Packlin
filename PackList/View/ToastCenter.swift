//
//  ToastCenter.swift
//  PackList
//
//  複製・削除などの結果を、画面上部に短く出して自動で消すトースト
//  シートの上にも出るよう、アプリの画面とは別のウィンドウ（最前面・タップは素通し）に表示する
//
//  使い方：ToastCenter.shared.show(.deleted(name: pack.name, placeholder: "new.pack"))
//

import SwiftUI
import UIKit

/// トーストの中身
struct ToastMessage: Equatable {
    let text: String
    let systemImage: String
    let tint: Color

    /// 名前が長いときはトーストが何行にもならないよう末尾を切る
    private static func shortName(_ name: String, placeholder: String.LocalizationValue) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\n", with: " ")
        let base = trimmed.isEmpty ? String(localized: placeholder) : trimmed
        let limit = 20
        return base.count <= limit ? base : String(base.prefix(limit)) + "…"
    }

    /// 「〇〇」を複製しました
    static func copied(name: String, placeholder: String.LocalizationValue) -> ToastMessage {
        let shown = shortName(name, placeholder: placeholder)
        return ToastMessage(text: String(localized: "toast.copied \(shown)"),
                            systemImage: "plus.square.on.square",
                            tint: .blue)
    }

    /// 「〇〇」を削除しました
    static func deleted(name: String, placeholder: String.LocalizationValue) -> ToastMessage {
        let shown = shortName(name, placeholder: placeholder)
        return ToastMessage(text: String(localized: "toast.deleted \(shown)"),
                            systemImage: "trash",
                            tint: .red)
    }

    /// 〇件のアイテムを削除しました（まとめて操作）
    static func deletedItems(count: Int) -> ToastMessage {
        ToastMessage(text: String(localized: "toast.deleted.items \(count)"),
                     systemImage: "trash",
                     tint: .red)
    }
}

@MainActor
final class ToastCenter {
    static let shared = ToastCenter()

    /// 表示しておく時間
    private let displayDuration: Duration = .seconds(2.2)

    private var window: UIWindow?
    private let model = ToastModel()
    private var hideTask: Task<Void, Never>?

    private init() {}

    /// トーストを出す。表示中に呼ばれたら中身を差し替えて、表示時間をやり直す
    func show(_ message: ToastMessage) {
        prepareWindowIfNeeded()
        guard let window else { return }
        applyAppearance(to: window)
        window.isHidden = false

        withAnimation(.spring(duration: 0.35)) {
            model.message = message
        }
        // VoiceOver でも結果が分かるよう読み上げる
        UIAccessibility.post(notification: .announcement, argument: message.text)

        hideTask?.cancel()
        hideTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: self.displayDuration)
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.25)) {
                self.model.message = nil
            }
            try? await Task.sleep(for: .seconds(0.3))
            guard !Task.isCancelled else { return }
            self.window?.isHidden = true
        }
    }

    private func prepareWindowIfNeeded() {
        guard window == nil else { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else { return }

        let host = UIHostingController(rootView: ToastHostView(model: model))
        host.view.backgroundColor = .clear
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.backgroundColor = .clear
        // アラートより手前に出す。トーストは押せないので、タップは下の画面へ素通しにする
        window.windowLevel = .alert + 1
        window.isUserInteractionEnabled = false
        self.window = window
    }

    /// アプリの外観設定（ライト／ダーク）と文字サイズに合わせる（別ウィンドウなので引き継がれない）
    private func applyAppearance(to window: UIWindow) {
        let raw = UserDefaults.standard.string(forKey: AppStorageKey.appearanceMode) ?? ""
        // トーストの別ウィンドウにも選択した外観を適用する
        switch AppearanceMode(rawValue: raw) ?? .default {
        case .automatic:
            window.overrideUserInterfaceStyle = .unspecified
        case .light, .mint, .peach, .ramune:
            window.overrideUserInterfaceStyle = .light
        case .dark, .hardBoiled:
            window.overrideUserInterfaceStyle = .dark
        }
        let fontRaw = UserDefaults.standard.string(forKey: AppStorageKey.fontScale) ?? ""
        model.fontScale = FontScale(rawValue: fontRaw) ?? .default
    }
}

@MainActor
@Observable
private final class ToastModel {
    var message: ToastMessage?
    var fontScale: FontScale = .default
}

/// トーストの見た目。画面上部の中央に、カプセル形で出す
private struct ToastHostView: View {
    let model: ToastModel

    var body: some View {
        VStack {
            if let message = model.message {
                HStack(spacing: 8) {
                    Image(systemName: message.systemImage)
                        .foregroundStyle(message.tint)
                        .symbolRenderingMode(.hierarchical)
                    Text(verbatim: message.text)
                        .font(.callout.weight(.semibold))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
                .shadow(color: .black.opacity(0.15), radius: 10, y: 4)
                .padding(.horizontal, 24)
                .padding(.top, 8)
                .transition(.move(edge: .top).combined(with: .opacity))
                // トーストが大きくなりすぎないよう「大」までで頭打ち
                .cappedAtLargeFontSize()
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .appFontScale(model.fontScale)
    }
}
