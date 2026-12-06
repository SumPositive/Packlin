//
//  PackRowView.swift
//  PackList
//
//  Created by sumpo on 2025/09/05.
//

import SwiftUI
import SwiftData
import UIKit

struct PackRowView: View {
    let pack: M1Pack
    let onEdit: (M1Pack, CGPoint) -> Void

    @Environment(\.modelContext) private var modelContext
    @AppStorage(AppStorageKey.showNeedWeight) private var showNeedWeight: Bool = DEF_showNeedWeight
    @AppStorage(AppStorageKey.weightDisplayInKg) private var weightDisplayInKg: Bool = DEF_weightDisplayInKg
    // 表示モード（初心者／達人）を同じキーで共有し、ヘッダー表示を切り替える
    @AppStorage(AppStorageKey.displayMode) private var displayMode: DisplayMode = .default
    // 文字サイズ設定。「特大」のときだけ重量とメモを縦に分離する
    @AppStorage(AppStorageKey.fontScale) private var fontScale: FontScale = .default

    @State private var rowFrame: CGRect?
    /// 名前の書き出し位置（アイコンボタンの幅）。2行目の重量・メモをここへそろえる
    @State private var nameIndent: CGFloat = 30

    private var rowHeight: CGFloat { appRowHeight(fontScale) }
    /// 行の左右の余白
    private let rowHorizontalPadding: CGFloat = 16
    private var weightLabel: RowWeightLabel? {
        RowWeightFormatter.label(stock: pack.stockWeight,
                                 need: pack.needWeight,
                                 showNeed: showNeedWeight,
                                 inKg: weightDisplayInKg)
    }
    private var weightCapsuleState: QuantityCapsuleState {
        if allSufficientStock { return .just }
        return .over
    }
    // 全チェック済み
    private var allItemsChecked: Bool {
        let items = pack.child.flatMap { $0.child }
        return !items.isEmpty && items.allSatisfy { $0.check || $0.need == 0 }
    }
    // 全充足（不足なし）  "Sufficient stock"
    private var allSufficientStock: Bool {
        let items = pack.child.flatMap { $0.child }
        return !items.isEmpty && items.allSatisfy { $0.need == 0 || $0.need <= $0.stock }
    }
    // 全アイテム数
    private var allItems: Int {
        let items = pack.child.flatMap { $0.child }
        return items.count
    }
    // 進み具合（必要数のあるアイテムのうち、チェック済み・充足の割合）
    private var progress: RowProgress { RowProgress(items: pack.child.flatMap { $0.child }) }
    // 説明文を出すかどうかのフラグを共通にまとめる
    private var isBeginnerMode: Bool { displayMode == .beginner }
    // 公開中かどうか（publishedId があれば公開中）
    private var isPublished: Bool { pack.publishedId != nil }
    // タグ式かどうか（パックアイコン下に目印を出す）
    private var isTagMode: Bool { pack.classifyMode == .tag }

    
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                // 編集
                Button {
                    guard let rf = rowFrame else { return }
                    let po = CGPoint(x: rf.width / 2.0,
                                     y: rf.minY)
                    onEdit(pack, po)
                } label: {
                    packIcon
                    // 公開中バッジはアイコン下端にオーバーレイで重ねる。
                    // 行の高さを増やさないため、VStackで縦積みにはしない（name/memo間に隙間ができるのを防ぐ）。
                    // タグ式はバッグの取っ手にタグがぶら下がった形にする
                    .overlay(alignment: .top) {
                        if isTagMode {
                            PackTagModeHangingIcon()
                        }
                    }
                    .overlay(alignment: .bottom) {
                        if isPublished {
                            publishedBadge
                                .offset(y: 9) // アイコンのすぐ下にはみ出させる
                        }
                    }
                    .padding(.leading, 0)
                    .padding(.trailing, 8)
                    .padding(.vertical, 8)
                }
                .buttonStyle(BorderlessButtonStyle())
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                    nameIndent = width
                }
                // 名称
                pack.name.placeholderText("new.pack")
                    .lineLimit(3, reservesSpace: false)
                    .font(FONT_NAME)
                    .foregroundStyle(pack.name.isEmpty ? .secondary : COLOR_NAME)
                Spacer()
            }

            // 文字サイズ「特大」のときだけ、重量とメモを上下に分離して欠落を防ぐ
            if fontScale == .xLarge {
                // 「特大」: 2行目に重量（左寄せ）、3行目にメモ（左寄せ）
                if weightLabel != nil {
                    HStack(spacing: 0) {
                        weightBadge
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, nameIndent)
                }
                HStack(spacing: 0) {
                    memoView
                    Spacer(minLength: 0)
                }
                .padding(.leading, nameIndent)
            } else {
                // 「自動」「標準」「大」: 重量バッジとメモを同じ行に並べる
                // 書き出しは名前の左端にそろえる
                HStack(spacing: 8) {
                    weightBadge
                    memoView
                    Spacer(minLength: 0)
                }
                .padding(.leading, nameIndent)
            }
            // 進み具合のバー（行の最後。下線のすぐ上に置き、パックの区切りを分かりやすくする）
            progressBar

            // DEBUG Line
            if DEBUG_SHOW_ORDER_ID {
                Text("pack (\(pack.order)) [\(pack.id)]")
            }
        }
        .frame(minHeight: rowHeight)
        // 行コンテナの上下余白を文字サイズに合わせて広げる（大: 12pt、特大: 16pt）
        .padding(.vertical, appRowVerticalPadding(fontScale))
        .padding(.horizontal, rowHorizontalPadding)
        .background(COLOR_ROW_BACK)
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
            // 独自の下線
            COLOR_LIST_SEPARATOR
                .frame(height: LIST_SEPARATOR_THICKNESS)
                .ignoresSafeArea(edges: .horizontal)
                .padding(.horizontal, LIST_SEPARATOR_INSET)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) { // 左スワイプ・アクション（フルスワイプ即削除を無効化）
            // パック削除（ワンタップでのみ削除されるようにして事故を防ぐ）
            Button {
                // 消したら名前が読めなくなるので、先に控えておく
                let name = pack.name
                pack.delete()
                ToastCenter.shared.show(.deleted(name: name, placeholder: "new.pack"))
            } label: {
                Label("delete", systemImage: "trash")
            }
            .tint(.red)
            
            // パック複製
            Button {
                if pack.duplicate() {
                    ToastCenter.shared.show(.copied(name: pack.name, placeholder: "new.pack"))
                }
            } label: {
                Label("copy", systemImage: "plus.square.on.square")
            }
            .tint(.blue)
        }
    }

}

/// タグ式パックの目印。バッグ（case、imageScale .large）の上端にオーバーレイで重ねる
/// パック一覧の行と、まとめて操作のコピー先パックの一覧で使う
/// 穴を上にして、取っ手の右端から少し傾いて垂れ下がるように置く
/// 位置や傾きを調整するときは offset と rotationEffect の値を変える
struct PackTagModeHangingIcon: View {
    /// タグの縁取りの色（置く場所の背景色に合わせる）
    var outlineColor = Color(.systemBackground)

    var body: some View {
        // 選択中のタグボタンと同じ見せ方にそろえる（薄いタグ色の塗り＋濃いタグ色の線）
        ZStack {
            Image(systemName: "tag.fill")
                .foregroundStyle(COLOR_TAG.opacity(0.35))
            Image(systemName: "tag")
                .foregroundStyle(COLOR_TAG_TEXT)
        }
            .font(.system(size: 10, weight: .semibold))
            // バッグの線と重なっても形が分かるよう、背景色で縁取る
            .background(
                Image(systemName: "tag.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(outlineColor)
                    .scaleEffect(1.35)
            )
            // tag.fill は穴の側が右上を向いた斜めの形なので、左へ45°回すと穴が真上になる
            // さらに少し左へ回して、本体が右下へ振れて垂れ下がるように見せる
            .rotationEffect(.degrees(-50))
            // 穴が取っ手の右端に掛かる位置
            .offset(x: 8, y: 4)
            .allowsHitTesting(false)
    }
}

private extension PackRowView {
    /// 「公開中」を示す小さなバッジ。バッグアイコンの真下に控えめに表示する。
    /// 文字は折り返さず、極小フォントで幅を取らないようにする。
    @ViewBuilder
    var publishedBadge: some View {
        Text("pack.published.badge")
            .font(.system(size: 9, weight: .semibold))
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(COLOR_PUBLISHED_BADGE)
    }

    /// 進み具合のバー。必要数のあるアイテムが無いときは出さない
    @ViewBuilder
    var progressBar: some View {
        let progress = self.progress
        if 0 < progress.total {
            RowProgressBar(progress: progress)
                // 下線と同じ幅にそろえる（行の余白の内側にあるので、その分を差し引く）
                .padding(.horizontal, LIST_SEPARATOR_INSET - rowHorizontalPadding)
                // 名前・重量・メモとの間を少し空ける（数値の文字の分だけ高さが増えるので、控えめにする）
                .padding(.top, 4)
        }
    }

    /// 重量バッジ（重量がないときは何も出さない）
    @ViewBuilder
    var weightBadge: some View {
        if let weightLabel {
            RowCapsule(weightLabel, state: weightCapsuleState)
        }
    }

    /// パックのアイコン
    /// 途中：鞄を淡く塗り、線で縁取る（全部充足なら中に○）
    /// 完了：鞄を青で塗りつぶし、白いチェックを入れる（進み具合のバーの完了と同じ青）
    var packIcon: some View {
        ZStack {
            if allItemsChecked {
                Image(systemName: "case.fill")
                    .foregroundStyle(Color.blue)
                Image(systemName: "checkmark")
                    .imageScale(.small)
                    .fontWeight(.bold)
                    .foregroundStyle(Color.white)
                    .padding(.top, 5)
                    .transition(.scale.combined(with: .opacity))
            } else {
                Image(systemName: "case")
                    .symbolRenderingMode(.hierarchical) // 奥行きや立体感のある見た目になる
                    .foregroundStyle(Color.accentColor)
                if allSufficientStock {
                    // バッグの胴の中に収まる大きさにする（小さめ・太めにして、バッグの線とぶつからないようにする）
                    Image(systemName: "circle")
                        .imageScale(.small)
                        .fontWeight(.bold)
                        .scaleEffect(0.7)
                        .foregroundStyle(Color.accentColor)
                        .padding(.top, 5)
                }
            }
        }
        .imageScale(.large)
        .symbolEffect(.bounce.up.byLayer, options: .nonRepeating) // Once
        // 完了した瞬間にふわっと塗りが変わるようにする
        .animation(.snappy(duration: 0.3), value: allItemsChecked)
    }

    /// メモ（または初心者向けの空アイテム説明）
    @ViewBuilder
    var memoView: some View {
        if isBeginnerMode, pack.name.isEmpty, pack.memo.isEmpty {
            Text("packs.gather.everything.bag.backpack")
                .lineLimit(3)
                .font(FONT_MEMO)
                .foregroundStyle(.secondary)
                // 初心者ヘルプ（プレースホルダー説明文）を「大」までで頭打ち
                .cappedAtLargeFontSize()
        } else {
            Text(pack.memo)
                .lineLimit(3, reservesSpace: false)
                .font(FONT_MEMO)
                .foregroundStyle(COLOR_MEMO)
        }
    }
}
