//
//  RowProgressBar.swift
//  PackList
//
//  パック・グループ行の最後に出す、細い進み具合のバー
//  必要数のあるアイテムのうち「チェック済み、または必要数を満たした」ものの割合を出す
//  色：途中は緑、完了（全部充足、または全部チェック済み）でテーマの操作色
//

import SwiftUI

/// 行に出す進み具合
struct RowProgress {
    /// 必要数のあるアイテムの数
    let total: Int
    /// そのうちチェック済み、または必要数を満たしたものの数
    let done: Int

    init(items: [M3Item]) {
        let needed = items.filter { 0 < $0.need }
        total = needed.count
        done = needed.filter { $0.check || $0.need <= $0.stock }.count
    }

    /// 0〜1
    var fraction: Double {
        guard 0 < total else { return 0 }
        return Double(done) / Double(total)
    }

    var isComplete: Bool { 0 < total && done == total }
}

struct RowProgressBar: View {
    @Environment(\.packlinPalette) private var palette
    let progress: RowProgress
    /// 線の下地の色（置く場所の背景に合わせる）。省略時は一覧の行に合わせた配色の色
    var trackColor: Color? = nil

    private var tint: Color {
        progress.isComplete ? palette.action : Color(.systemGreen)
    }

    /// 数値の色。途中はテーマの補助文字色、完了で操作色（バーの完了の色と連動）
    private var countColor: Color {
        progress.isComplete ? palette.action : palette.secondaryText
    }

    var body: some View {
        HStack(spacing: 6) {
            bar
            // バーの右に「済み/全体」のアイテム数。重量カプセルと見分けるため、カプセルにせず小さな文字にする
            Text(verbatim: "\(progress.done)/\(progress.total)")
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(countColor)
                .lineLimit(1)
                .fixedSize()
                // 大きな文字サイズでも行が膨らみすぎないよう「大」までで頭打ち
                .cappedAtLargeFontSize()
        }
        .animation(.easeOut(duration: 0.25), value: progress.done)
        .accessibilityElement()
        .accessibilityValue(Text(verbatim: "\(progress.done)/\(progress.total)"))
    }

    private var bar: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(trackColor ?? palette.rowProgressTrack)
                Capsule()
                    .fill(tint)
                    // 1件でも進んでいれば、丸い端が見える最小幅を確保する
                    .frame(width: progress.done == 0 ? 0 : max(geo.size.width * progress.fraction, 4))
            }
        }
        .frame(height: 3)
        // 名前の書き出しから行の右端まで伸ばし、数値は右端にそろえる
        .frame(maxWidth: .infinity)
    }
}
