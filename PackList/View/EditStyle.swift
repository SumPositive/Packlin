//
//  EditStyle.swift
//  PackList
//
//  アイテム編集・パック編集シート・グループ編集シートで共通の見た目
//  欄の見出し、カードの角丸と間隔、入力中の枠、操作ボタンのアイコンをここでそろえる
//

import SwiftUI

enum EditStyle {
    /// カード・入力欄・操作ボタンの角丸
    static let cornerRadius: CGFloat = 14
    /// カード同士の縦の間隔
    static let cardSpacing: CGFloat = 14
    /// 入力中の欄を囲む枠の太さ
    static let focusBorderWidth: CGFloat = 1.5
    /// 操作ボタンの下地の濃さ（ボタンの色をこの割合で敷く）
    static let actionFillOpacity: Double = 0.12
}

/// 欄の見出し（名前・メモ・タグ・操作など）。小さめの太字・灰色・少し字間を空ける
struct EditSectionTitle: View {
    let title: LocalizedStringKey

    init(_ title: LocalizedStringKey) {
        self.title = title
    }

    var body: some View {
        Text(title)
            .font(.footnote.weight(.semibold))
            .tracking(0.4)
            .foregroundStyle(.secondary)
    }
}

/// 操作ボタンのアイコン。同じ大きさ・太さにそろえ、ボタンの色を淡く敷いた丸に載せる
/// 文字サイズに合わせて丸も大きくなる（ScaledMetric はこの部品の中で読むので、外で文字サイズを下げても追従する）
struct EditActionIcon<Icon: View>: View {
    let tint: Color
    @ViewBuilder let icon: () -> Icon

    @ScaledMetric(relativeTo: .title3) private var diameter: CGFloat = 38

    var body: some View {
        icon()
            .font(.title3.weight(.regular))
            .symbolRenderingMode(.hierarchical)
            .frame(width: diameter, height: diameter)
            .background(
                Circle()
                    .fill(tint.opacity(EditStyle.actionFillOpacity))
            )
    }
}

extension EditActionIcon where Icon == Image {
    init(systemName: String, tint: Color) {
        self.tint = tint
        self.icon = { Image(systemName: systemName) }
    }
}
