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

    // パック名とメモに選択中の配色を使う
    @Environment(\.packlinPalette) private var palette
    @Environment(\.modelContext) private var modelContext
    @AppStorage(AppStorageKey.showNeedWeight) private var showNeedWeight: Bool = DEF_showNeedWeight
    @AppStorage(AppStorageKey.weightDisplayInKg) private var weightDisplayInKg: Bool = DEF_weightDisplayInKg
    // 文字サイズ設定。「特大」のときだけ重量とメモを縦に分離する
    @AppStorage(AppStorageKey.fontScale) private var fontScale: FontScale = .default

    @State private var rowFrame: CGRect?
    // スワイプした行のパックを削除する前に確認する
    @State private var showDeleteConfirmation = false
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
                    PackStatusIcon(allItemsChecked: allItemsChecked, allSufficientStock: allSufficientStock)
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
                    .foregroundStyle(pack.name.isEmpty ? palette.secondaryText : palette.nameText)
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
            // 進み具合のバー（行の最後に置き、パックの区切りを分かりやすくする）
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
        // 右へスワイプすると、かばんのタップと同じパック編集を開く
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button {
                onEdit(pack, CGPoint(x: rowFrame?.midX ?? 0, y: rowFrame?.minY ?? 0))
            } label: {
                Label("edit.pack", systemImage: "square.and.pencil")
            }
            .tint(.blue)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) { // 左スワイプ・アクション（フルスワイプ即削除を無効化）
            // 確認が済むまで行を残す
            Button {
                // 確認画面は下からスライドさせずに表示する
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) { showDeleteConfirmation = true }
            } label: {
                Label("delete", systemImage: "trash")
            }
            .tint(.red)
            
            // パック複製
            Button {
                // 複製する全件が入る場合だけ追加する
                guard UsagePlanStore.shared.allow(modelContext, packs: 1, items: pack.itemCount) else { return }
                if pack.duplicate() {
                    ToastCenter.shared.show(.copied(name: pack.name, placeholder: "new.pack"))
                }
            } label: {
                Label("copy", systemImage: "plus.square.on.square")
            }
            // 購入確認後に複製の上限を判定する
            .disabled(UsagePlanStore.shared.isChecking)
            .tint(.blue)
        }
        .packDeletionAlert(for: pack, isPresented: $showDeleteConfirmation)
    }

}

extension View {
    // 一覧と編集画面で削除の確認と取り消し処理を共通化する
    func packDeletionAlert(for pack: M1Pack, isPresented: Binding<Bool>,
                           beforeDelete: @escaping () -> Void = {}) -> some View {
        modifier(PackDeletionAlert(pack: pack, isPresented: isPresented, beforeDelete: beforeDelete))
    }
}

// 標準アラートの本文で画像が失われないよう、SwiftUIで確認画面を描画する
private struct PackDeletionAlert: ViewModifier {
    let pack: M1Pack
    @Binding var isPresented: Bool
    let beforeDelete: () -> Void
    @State private var confirmed = false

    func body(content: Content) -> some View {
        content.fullScreenCover(isPresented: $isPresented, onDismiss: deleteIfConfirmed) {
            ZStack {
                Color.black.opacity(0.4).ignoresSafeArea()
                VStack(alignment: .leading, spacing: 16) {
                    // 削除対象を明示し、未入力なら一覧と同じ仮の名前を使う
                    let name = pack.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    let title = name.isEmpty ? String(localized: "new.pack") : name
                    Text("pack.delete.title \(title)")
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    // 一覧の取り消しボタンと同じ画像を各言語の文中に配置する
                    Text("pack.delete.undo \(Image(systemName: "arrow.uturn.backward"))")
                        .font(.body)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.secondary)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { actions }
                        VStack(spacing: 8) { actions }
                    }
                }
                .padding(20)
                .frame(maxWidth: 340)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 32))
                .padding(.horizontal, 16)
            }
            .presentationBackground(.clear)
            .accessibilityAction(.escape) { close() }
        }
    }

    // 文字が大きい場合はボタンを縦に並べる
    @ViewBuilder private var actions: some View {
        Button(role: .cancel) { close() } label: {
            Text("cancel").fixedSize(horizontal: true, vertical: false).frame(maxWidth: .infinity)
        }
        .keyboardShortcut(.cancelAction)
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        Button(role: .destructive) { close(confirm: true) } label: {
            Text("delete").fixedSize(horizontal: true, vertical: false).frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
    }

    // 確認画面だけを先に閉じ、編集シートの終了と重ならないようにする
    private func close(confirm: Bool = false) {
        confirmed = confirm
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { isPresented = false }
    }

    private func deleteIfConfirmed() {
        guard confirmed else { return }
        confirmed = false
        guard let context = pack.modelContext else { return }
        let name = pack.name
        beforeDelete()
        // 配下のグループとアイテムもまとめて復元できるようにする
        let undoManager = context.undoManager
        undoManager?.groupingBegin()
        // 削除後に開けなくなる修正用の依頼文を端末に残さない
        ExternalRequestDraft.discardEdit(for: pack.id)
        pack.delete()
        undoManager?.groupingEnd()
        ToastCenter.shared.show(.deleted(name: name, placeholder: "new.pack"))
    }
}

/// タグ式パックの目印。バッグ（case、imageScale .large）の上端にオーバーレイで重ねる
/// パック一覧の行と、まとめて操作のコピー先パックの一覧で使う
/// 穴を上にして、取っ手の右端から少し傾いて垂れ下がるように置く
/// 位置や傾きを調整するときは offset と rotationEffect の値を変える
struct PackTagModeHangingIcon: View {
    @Environment(\.packlinPalette) private var palette
    /// タグの縁取りの色（置く場所の背景色に合わせる）
    var outlineColor = Color(.systemBackground)

    var body: some View {
        // 選択中のタグボタンと同じ見せ方にそろえる（薄いタグ色の塗り＋濃いタグ色の線）
        ZStack {
            Image(systemName: "tag.fill")
                .foregroundStyle(palette.tag.opacity(0.35))
            Image(systemName: "tag")
                .foregroundStyle(palette.tagText)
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
                // 行の余白の内側にあるので、その分を差し引く
                .padding(.horizontal, ROW_PROGRESS_INSET - rowHorizontalPadding)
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

    /// パックのメモ
    var memoView: some View {
        Text(pack.memo)
            .lineLimit(3, reservesSpace: false)
            .font(FONT_MEMO)
            .foregroundStyle(palette.memoText)
    }
}

/// 一覧とヘルプで同じ状態アイコンを使う
struct PackStatusIcon: View {
    @Environment(\.packlinPalette) private var palette
    let allItemsChecked: Bool
    let allSufficientStock: Bool

    /// パックのアイコン
    /// 途中：鞄を淡く塗り、線で縁取る（全部充足なら中に○）
    /// 完了：鞄を操作色で塗りつぶし、背景に合わせた色のチェックを入れる（進み具合のバーの完了と同じ色）
    var body: some View {
        ZStack {
            if allItemsChecked {
                Image(systemName: "case.fill")
                    .foregroundStyle(palette.action)
                Image(systemName: "checkmark")
                    .imageScale(.small)
                    .fontWeight(.bold)
                    .foregroundStyle(palette.onAction)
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
}
