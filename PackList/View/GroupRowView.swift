//
//  GroupRowView.swift
//  PackList
//
//  Created by sumpo on 2025/09/05.
//

import SwiftUI
import SwiftData
import UIKit

struct GroupRowView: View {
    let group: M2Group
    let isHeader: Bool
    let onEdit: (M2Group, CGPoint) -> Void

    @Environment(\.modelContext) private var modelContext

    @AppStorage(AppStorageKey.showNeedWeight) private var showNeedWeight: Bool = DEF_showNeedWeight
    @AppStorage(AppStorageKey.weightDisplayInKg) private var weightDisplayInKg: Bool = DEF_weightDisplayInKg
    // 表示モード（初心者／達人）を同じキーで共有し、ヘッダー表示を切り替える
    @AppStorage(AppStorageKey.displayMode) private var displayMode: DisplayMode = .default
    @AppStorage(AppStorageKey.fontScale) private var fontScale: FontScale = .default
    @AppStorage(AppStorageKey.rowTextLines) private var rowTextLines: RowTextLines = .default

    @State private var rowFrame: CGRect?
    /// 名前の書き出し位置（アイコンボタンの幅）。2行目のメモをここへそろえる
    @State private var nameIndent: CGFloat = 30

    private var rowHeight: CGFloat { appRowHeight(fontScale) }
    /// 行の左右の余白。遷移アクセサリとの最小間隔を確保するため、右だけ4pt多く空ける
    private let rowLeadingPadding: CGFloat = 16
    private let rowTrailingPadding: CGFloat = 20
    private var isNamePlaceholder: Bool { group.name.isEmpty }
    private var weightLabel: RowWeightLabel? {
        RowWeightFormatter.label(stock: group.stockWeight,
                                 need: group.needWeight,
                                 showNeed: showNeedWeight,
                                 inKg: weightDisplayInKg)
    }
    private var weightCapsuleState: QuantityCapsuleState {
        if allSufficientStock { return .just }
        return .over
    }
    // 全チェック済み
    private var allItemsChecked: Bool {
        !group.child.isEmpty && group.child.allSatisfy { $0.check || $0.need == 0 }
    }
    // 全充足（不足なし）  "Sufficient stock"
    private var allSufficientStock: Bool {
        !group.child.isEmpty && group.child.allSatisfy { $0.need == 0 || $0.need <= $0.stock }
    }
    // 全アイテム数
    private var allItems: Int {
        return group.child.count
    }
    // 進み具合（必要数のあるアイテムのうち、チェック済み・充足の割合）
    private var progress: RowProgress { RowProgress(items: group.child) }
    // 説明文を出すかどうかのフラグを共通にまとめる
    private var isBeginnerMode: Bool { displayMode == .beginner }
    // 行数設定をまとめた補助値
    // アイテム行とそろえて「1行目：名称・重量」を基本にし、「タグ・メモ付き」の設定のときだけ2行目にメモを足す
    // （グループにはタグが無いので、「タグ付き」は名称のみと同じ）
    private var nameLineLimit: Int { 1 }
    private var memoLineLimit: Int { 1 }
    private var showMemo: Bool {
        guard rowTextLines.itemShowsMemoLine else { return false }
        // 初心者で名称・メモとも空のときは、メモ行に説明を出す
        return !group.memo.isEmpty || (isBeginnerMode && group.name.isEmpty)
    }
    private var limitedName: String {
        // 改行を基準に上限行だけ残し、末尾は標準のトランケートに任せる
        group.name.limitedByNewlines(maxLines: nameLineLimit)
    }
    private var limitedMemo: String {
        group.memo.limitedByNewlines(maxLines: memoLineLimit)
    }
    private var detailRowNeeded: Bool {
        // 重量は常に1行目なので、メモ行を出すときだけ必要
        showMemo
    }


    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                // 編集
                Button {
                    guard let rf = rowFrame else { return }
                    let po = CGPoint(x: rf.width / 2.0,
                                     y: rf.minY)
                    onEdit(group, po)
                } label: {
                    Image(systemName
                          : allItemsChecked ? "checkmark.square"
                          : allSufficientStock ? "circle.square"
                          : "square")
                    .imageScale(.large)
                    .symbolRenderingMode(.hierarchical) // 奥行きや立体感のある見た目になる
                    .padding(.leading, 0)
                    .padding(.trailing, 8)
                    .padding(.vertical, 8)
                }
                .buttonStyle(BorderlessButtonStyle())
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                    nameIndent = width
                }

                // 名前 + 重量バッジ：横幅に余裕があれば1行、被るときは2行レイアウトに切り替える
                ViewThatFits(in: .horizontal) {
                    // Layout 1: 1行レイアウト（従来通り）— 横幅に余裕があるとき
                    HStack(spacing: 0) {
                        groupNameView
                        Spacer(minLength: 8)
                        if weightLabel != nil {
                            weightBadge
                                .padding(.horizontal, 8)
                        }
                    }

                    // Layout 2: 2行レイアウト — 横幅が足りず1行に収まらないとき
                    // 名前は1行目左寄せ、重量バッジは2行目右寄せ
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 0) {
                            groupNameView
                            Spacer(minLength: 0)
                        }
                        if weightLabel != nil {
                            HStack(spacing: 0) {
                                Spacer(minLength: 0)
                                weightBadge
                                    .padding(.horizontal, 8)
                            }
                        }
                    }
                }
            }

            if detailRowNeeded {
                // メモ。書き出しは名前の左端にそろえる
                HStack(spacing: 0) {
                    if isBeginnerMode, group.name.isEmpty, group.memo.isEmpty {
                        Text("groups.split.gear.into.pouches.such")
                            .font(FONT_MEMO)
                            .multilineTextAlignment(.leading)
                            .lineLimit(memoLineLimit)
                            .foregroundStyle(.secondary)
                            // 初心者ヘルプ（プレースホルダー説明文）を「大」までで頭打ち
                            .cappedAtLargeFontSize()
                    } else {
                        Text(verbatim: limitedMemo)
                            .font(FONT_MEMO)
                            .multilineTextAlignment(.leading)
                            // 改行で指定行数まで切り、残りは末尾トランケートに任せる
                            .lineLimit(memoLineLimit, reservesSpace: false)
                            .foregroundStyle(COLOR_MEMO)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.leading, nameIndent)
            }
            // 進み具合のバー（行の最後。下線のすぐ上に置き、グループの区切りを分かりやすくする。パックの行と同じ）
            progressBar

            // DEBUG Line
            if DEBUG_SHOW_ORDER_ID {
                Text("group (\(group.order)) [\(group.id)]")
            }
        }
        .frame(minHeight: rowHeight)
        // 行コンテナの上下余白を文字サイズに合わせて広げる（大: 12pt、特大: 16pt）
        .padding(.vertical, appRowVerticalPadding(fontScale))
        // 遷移アクセサリとの最小間隔を確保するため、右だけ4pt多く空ける
        .padding(.leading, rowLeadingPadding)
        .padding(.trailing, rowTrailingPadding)
        //.contentShape(Rectangle()) // 全体をタップ可能領域にする
        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))// List標準余白を無くす
        // 見出し（アイテム一覧の上のグループ）は、ごく薄く上から下へ濃くなる塗りにして見出しらしく見せる
        .background(isHeader ? AnyShapeStyle(COLOR_ROW_GROUP.gradient) : AnyShapeStyle(COLOR_ROW_BACK))
        .background(
            // Row本体に置くとRowサイズが固定化されてしまうため
            GeometryReader { geo in
                Color.clear
                    .onAppear {
                        rowFrame = geo.frame(in: .global)
                    }
                    .onChange(of: geo.frame(in: .global)) { oldFrame, newFrame in
                        rowFrame = newFrame
                    }
            }
        )
        .overlay(alignment: .bottom) {
            if !isHeader {
                COLOR_LIST_SEPARATOR
                    .frame(height: LIST_SEPARATOR_THICKNESS)
                    .ignoresSafeArea(edges: .horizontal)
                    .padding(.horizontal, LIST_SEPARATOR_INSET)
            }
        }
    }

}

private extension GroupRowView {
    /// 名前テキスト（ViewThatFits の両レイアウトで共通利用するため切り出し）
    @ViewBuilder
    var groupNameView: some View {
        Group {
            if group.name.isEmpty {
                Text("new.group")
            } else {
                Text(verbatim: limitedName)
            }
        }
        .font(FONT_NAME)
        .multilineTextAlignment(.leading)
        // 行数上限までは折り返し、それ以降は標準の末尾トランケートに任せる
        .lineLimit(nameLineLimit, reservesSpace: false)
        .foregroundStyle(isNamePlaceholder ? .secondary : COLOR_NAME)
    }

    /// 進み具合のバー。必要数のあるアイテムが無いときは出さない
    /// 見出し行は背景が灰色なので、下地は白（行の背景色）にする
    @ViewBuilder
    var progressBar: some View {
        let progress = self.progress
        if 0 < progress.total {
            RowProgressBar(progress: progress,
                           trackColor: isHeader ? COLOR_ROW_BACK : COLOR_ROW_GROUP)
                // 下線と同じ幅にそろえる（行の余白の内側にあるので、その分を差し引く）
                // 見出し行には下線が無いが、ふつうの行と同じ幅にする
                .padding(.leading, LIST_SEPARATOR_INSET - rowLeadingPadding)
                .padding(.trailing, LIST_SEPARATOR_INSET - rowTrailingPadding)
                // 名前・メモとの間を少し空ける（数値の文字の分だけ高さが増えるので、控えめにする）
                .padding(.top, 4)
        }
    }

    /// 重量バッジ（重量がないときは何も出さない）
    @ViewBuilder
    var weightBadge: some View {
        if let weightLabel {
            RowCapsule(weightLabel,
                       state: weightCapsuleState,
                       defaultBackground: isHeader ? COLOR_ROW_BACK : COLOR_ROW_GROUP)
        }
    }
}
