//
//  BulkCheckRow.swift
//  PackList
//
//  パック・グループ編集シート（新デザイン V3.6）の「全部チェック」の欄（メモの下に置く）
//  1行目に「全部チェックする」「全部外す」の2つのボタンを横に並べ、2行目に一覧の行と同じ進み具合のバーを出す
//  押す前に、何個がまだかが見えるようにする
//

import SwiftUI

struct BulkCheckRow: View {
    /// 中のアイテムの進み具合（一覧の行と同じ数え方）
    let progress: RowProgress
    /// 必要なアイテムが全部チェック済みか（「全部チェックする」を押せなくする）
    let allChecked: Bool
    /// 外すものがあるか（チェック済み、または在庫が入っているアイテムがある）
    let canUncheck: Bool
    /// 処理中（スピナーを出して押せなくする）
    var isBusy: Bool = false
    /// true で全部チェック、false で全部外す
    let action: (Bool) -> Void

    /// 押した回数（増えたときに手応えを返す）
    @State private var tapCount = 0

    var body: some View {
        VStack(spacing: 10) {
            // 1行目：2つのボタンを横1行に並べる。長い方が広く取る
            // 収まらないときは2つとも同じだけ文字サイズを下げる（欠けさせない）
            ShrinkToFitRow {
                HStack(spacing: 8) {
                    checkAllButton
                    uncheckAllButton
                }
            }
            .overlay {
                if isBusy {
                    ProgressView()
                        .controlSize(.small)
                }
            }

            // 2行目：進み具合のバー（必要数のあるアイテムが無いときは出さない）
            if 0 < progress.total {
                RowProgressBar(progress: progress,
                               trackColor: Color(.systemGray5))
            }
        }
        // 押したときの手応え
        .sensoryFeedback(.impact(weight: .medium), trigger: tapCount)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: EditStyle.cornerRadius, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private var checkAllButton: some View {
        button(title: "bulk.check.all",
               systemImage: "checkmark.circle.fill",
               isPrimary: true) {
            tapCount += 1
            action(true)
        }
        .disabled(isBusy || allChecked || progress.total == 0)
    }

    private var uncheckAllButton: some View {
        button(title: "bulk.uncheck.all",
               systemImage: "circle",
               isPrimary: false) {
            tapCount += 1
            action(false)
        }
        .disabled(isBusy || !canUncheck)
    }

    /// 文字は縮めない・省略しない（文字サイズは ShrinkToFitRow が2つまとめて決める）。余った幅は2つで分け合う
    private func button(title: LocalizedStringKey,
                        systemImage: String,
                        isPrimary: Bool,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .symbolRenderingMode(.hierarchical)
                .font(.body.weight(.semibold))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .frame(maxWidth: .infinity)
        }
        // 主（全部チェックする）は青の塗りつぶし、副（全部外す）は灰色の枠だけにする
        .buttonStyle(BulkCheckButtonStyle(isPrimary: isPrimary))
    }
}

/// 「全部チェックする」「全部外す」のボタンの見た目。2つの高さがそろうよう、同じ余白で描く
private struct BulkCheckButtonStyle: ButtonStyle {
    // 操作色で塗った部分の文字色を切り替える
    @Environment(\.packlinPalette) private var palette
    let isPrimary: Bool
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        configuration.label
            .foregroundStyle(isPrimary ? palette.onAction : Color.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(shape.fill(isPrimary ? Color.accentColor : Color.clear))
            .overlay(shape.strokeBorder(isPrimary ? Color.clear : Color(.separator), lineWidth: 1))
            .contentShape(shape)
            .opacity(configuration.isPressed ? 0.6 : (isEnabled ? 1 : 0.4))
    }
}
