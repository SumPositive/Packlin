//
//  RemainingOnlyNote.swift
//  PackList
//
//  「残りだけ表示」中に一覧の下へ出す一言
//  「未チェックだけを表示」と出し、未チェックが無くなったら「未チェックはありません」と知らせる
//

import SwiftUI

struct RemainingOnlyNote: View {
    let filter: RemainingFilter
    /// 表示中のアイテムがあるか（無ければ「〜はありません」も出す）
    let hasRemaining: Bool

    var body: some View {
        VStack(spacing: 6) {
            if !hasRemaining {
                Label(filter.emptyNote, systemImage: "checkmark.circle")
                    .font(.headline)
                    .foregroundStyle(Color.accentColor)
            }
            Label {
                Text(filter.showingNote)
            } icon: {
                RemainingOnlyIcon(filter: filter, size: 18)
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, hasRemaining ? 10 : 20)
        .cappedAtLargeFontSize()
    }
}

/// 絞り込みの切り替えボタン（グループ式のアイテム一覧の上に置く）
/// 押すたびに 全部 → 未チェックだけ → 不足だけ と回る（目印は RemainingOnlyIcon）
struct RemainingOnlyToggle: View {
    @Binding var filter: RemainingFilter

    var body: some View {
        Button {
            withAnimation(.snappy(duration: 0.25)) {
                filter = filter.next
            }
        } label: {
            Label {
                Text(filter.title)
            } icon: {
                RemainingOnlyIcon(filter: filter, size: 20)
            }
                .font(.caption.weight(.semibold))
                .foregroundStyle(filter.tint)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    Capsule(style: .continuous)
                        .fill(filter.isActive ? filter.tint.opacity(EditStyle.actionFillOpacity) : Color.clear)
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(filter.tint.opacity(0.5), lineWidth: 1)
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.borderless)
        .accessibilityHint(Text("remaining.filter.hint"))
        .sensoryFeedback(.selection, trigger: filter)
        .cappedAtLargeFontSize()
    }
}

/// 絞り込みの目印。一覧の行の左に出る記号（✔︎ ◎ ○）を三角形に並べ、表示する記号だけを濃く出す
///  上：✔︎（チェック済み）／左下：◎（充足）／右下：○（不足）
///  すべて表示：3つとも青／未チェックだけ：✔︎ を薄く／不足だけ：○ だけオレンジ、ほかを薄く
struct RemainingOnlyIcon: View {
    let filter: RemainingFilter
    /// 三角形を収める正方形の一辺
    var size: CGFloat = 26
    /// 絞り込み中にボタンを青・オレンジで塗るとき、記号を白にする
    var onFilledBackground = false

    var body: some View {
        let symbol = size * 0.48
        ZStack {
            mark("checkmark.circle", shown: filter == .all, symbol: symbol)
                .offset(y: -size * 0.24)
            mark("circle.circle", shown: filter != .short, symbol: symbol)
                .offset(x: -size * 0.25, y: size * 0.2)
            mark("circle", shown: true, symbol: symbol)
                .offset(x: size * 0.25, y: size * 0.2)
        }
        .frame(width: size, height: size)
        .animation(.snappy(duration: 0.25), value: filter)
        .accessibilityHidden(true)
    }

    private func mark(_ name: String, shown: Bool, symbol: CGFloat) -> some View {
        Image(systemName: name)
            .font(.system(size: symbol, weight: .semibold))
            .foregroundStyle(markColor(shown: shown))
    }

    private func markColor(shown: Bool) -> Color {
        if onFilledBackground && filter.isActive {
            return shown ? .white : .white.opacity(0.35)
        }
        return shown ? filter.tint : Color.secondary.opacity(0.25)
    }
}
