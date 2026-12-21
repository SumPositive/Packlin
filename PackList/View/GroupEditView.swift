//  グループ編集シート
//  名称、メモ、移動、複製、削除をまとめる
//

import SwiftUI
import SwiftData

struct GroupEditView: View {
    @Environment(\.packlinPalette) private var palette
    @Bindable var group: M2Group

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    // 不揮発保存：チェックと在庫数を連動させる
    @AppStorage(AppStorageKey.linkCheckWithStock) private var linkCheckWithStock: Bool = DEF_linkCheckWithStock
    @AppStorage(AppStorageKey.linkCheckOffWithZero) private var linkCheckOffWithZero: Bool = DEF_linkCheckOffWithZero
    @AppStorage(AppStorageKey.fontScale) private var fontScale: FontScale = .default
    /// 編集画面のデザイン（新デザイン V3.6 は「全部チェック」の行を上に、操作を最後に置き、シートを中身ぴったりで開く）
    @AppStorage(AppStorageKey.editLayout) private var editLayout: EditLayout = .default
    private var usesNewEditLayout: Bool { editLayout == .v36 }

    /// 測っていない部分の高さ（ナビゲーションバーとシート上端の余白）
    private let sheetChromeHeight: CGFloat = 64

    /// 中身ぴったりで開ける上限（これを超えたら .large へ引き上げられるようにする）
    private var sheetMaxFittedHeight: CGFloat {
        UIScreen.main.bounds.height * 0.85
    }

    /// 「下に続きがある」矢印の位置（中身の上端から）。新デザインで、シートをこの矢印がギリギリ見える高さで開くために使う
    @State private var moreArrowFrame: CGRect = .zero
    /// 下矢印を弾ませる合図（開いた直後に1回だけ増やす）
    @State private var moreArrowHint = 0
    /// 矢印をどこまで見せるか（上端からの割合）。パック編集シートと同じ値にそろえる
    private let moreArrowVisibleRatio: CGFloat = 0.6
    /// 中身の上端を測る座標の名前
    private let contentCoordinateSpace = "groupEditContent"

    /// ハンドルを出して引き上げられるようにするか
    /// 新デザインは全部チェックを矢印の下に隠して開くので、いつも引き上げられるようにする（旧デザインは高さ 500 固定）
    private var isSheetOverflowing: Bool {
        usesNewEditLayout
    }

    /// シートを開く高さ。旧デザインは従来どおり 500
    /// 新デザインは、操作の行の下の下矢印がギリギリ見える高さで開く（全部チェックはその下に隠れる）
    private var sheetHeight: CGFloat {
        guard usesNewEditLayout, 0 < moreArrowFrame.maxY else { return 500 }
        let visibleBottom = moreArrowFrame.minY + moreArrowFrame.height * moreArrowVisibleRatio
        return min(visibleBottom + sheetChromeHeight, sheetMaxFittedHeight)
    }

    private var sheetDetents: Set<PresentationDetent> {
        isSheetOverflowing ? [.height(sheetHeight), .large] : [.height(sheetHeight)]
    }
    // 不揮発保存：移動シート用の最終選択状態
    @AppStorage("groupEdit.move.lastPackID") private var lastMovePackID: String = ""
    @AppStorage("groupEdit.move.lastInsertPosition") private var lastMoveInsertPositionRawValue: String = MoveInsertPosition.end.rawValue
    @AppStorage("groupEdit.move.lastKeepOriginal") private var lastMoveKeepOriginal: Bool = false

    @State private var nameIsFocused: Bool = false
    @State private var memoIsFocused: Bool = false
    @Query(sort: [SortDescriptor(\M1Pack.order)]) private var packs: [M1Pack]

    @State private var isShowingMoveSheet = false
    @State private var selectedPackID: String
    @State private var keepSourceGroup = false
    @State private var moveInsertPosition: MoveInsertPosition = .end

    /// === Fix 7: Undo グループ開閉のバランス保証フラグ ===
    /// onAppear / onDisappear は iOS のシート遷移や NavigationStack の
    /// プッシュ/ポップで必ずしも 1:1 に呼ばれないため、グルーピングの begin/end が
    /// アンバランスになり UndoStackService.transactionDepth が破綻するリスクがある。
    /// このフラグで「begin したかどうか」を覚えておき、end は対応する begin が
    /// あった場合のみ呼ぶ（再入時の二重 begin / 不対応 end を防止）。
    @State private var isUndoGroupingActive: Bool = false

    private var allItemsChecked: Bool {
        !group.child.isEmpty && group.child.allSatisfy { $0.check || $0.need == 0 }
    }

    private var sortedPacks: [M1Pack] {
        // orderを唯一の真実とするため、毎回並べ替えてから扱う
        packs.sorted { $0.order < $1.order }
    }

    private var selectedPack: M1Pack? {
        // 現在の選択IDに一致するPackを取得
        sortedPacks.first(where: { $0.id == selectedPackID })
    }

    enum MoveInsertPosition: String, CaseIterable, Identifiable {
        case start
        case end

        var id: String { rawValue }

        var titleKey: LocalizedStringKey {
            switch self {
            case .start:
                return "top.pack"
            case .end:
                return "bottom.pack"
            }
        }
    }

    init(group: M2Group) {
        self._group = Bindable(group)
        // グループが属しているPackを初期選択として保持する
        self._selectedPackID = State(initialValue: group.parent?.id ?? "")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: EditStyle.cardSpacing) {
                    if !usesNewEditLayout {
                        actionBar
                    }

                    // 新デザインは名称・メモを1行分から始め、入力に応じて広げる（パック編集と同じ）
                    editCard(title: "group.name", minHeight: usesNewEditLayout ? 0 : 74, isFocused: nameIsFocused) {
                        if usesNewEditLayout {
                            PacklinMemoEditor(
                                placeholder: nil,
                                text: $group.name,
                                isFocused: nameFocusBinding,
                                maxLength: APP_MAX_NAME_INPUT_LEN
                            )
                        } else {
                            PacklinMemoEditor(
                                placeholder: nil,
                                text: $group.name,
                                isFocused: nameFocusBinding,
                                minHeight: 58,
                                maxLength: APP_MAX_NAME_INPUT_LEN
                            )
                        }
                    }

                    editCard(title: "memo", minHeight: usesNewEditLayout ? 0 : 112, isFocused: memoIsFocused) {
                        if usesNewEditLayout {
                            PacklinMemoEditor(
                                placeholder: nil,
                                text: $group.memo,
                                isFocused: memoFocusBinding,
                                maxLength: APP_MAX_MEMO_LEN
                            )
                        } else {
                            PacklinMemoEditor(
                                placeholder: nil,
                                text: $group.memo,
                                isFocused: memoFocusBinding,
                                minHeight: 96,
                                maxLength: APP_MAX_MEMO_LEN
                            )
                        }
                    }

                    if usesNewEditLayout {
                        // 新デザイン V3.6：操作の行の下に下矢印だけを見せ、全部チェックは矢印の下（開いた高さでは隠れる所）に置く
                        // ハンドルで引き上げると見える（パック編集シートと同じ形）
                        actionBar

                        Image(systemName: "chevron.compact.down")
                            .font(.title2)
                            .foregroundStyle(.tertiary)
                            // 開いた直後に1回だけゆっくり下へ弾ませ、下に続きがあることを知らせる
                            .symbolEffect(.bounce.down, options: .speed(0.5), value: moreArrowHint)
                            .task {
                                try? await Task.sleep(for: .milliseconds(600))
                                moreArrowHint += 1
                            }
                            .frame(maxWidth: .infinity)
                            .accessibilityHidden(true)
                            .onGeometryChange(for: CGRect.self) { proxy in
                                proxy.frame(in: .named(contentCoordinateSpace))
                            } action: { frame in
                                moreArrowFrame = frame
                            }

                        BulkCheckRow(progress: RowProgress(items: group.child),
                                     allChecked: allItemsChecked,
                                     // 在庫は「チェックOFFで在庫を0にする」がオンのときだけ外す対象になる（オフなら押しても何も変わらない）
                                     canUncheck: group.child.contains { $0.check || (linkCheckOffWithZero && 0 < $0.stock) },
                                     action: updateChecks)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 20)
                .coordinateSpace(.named(contentCoordinateSpace))
            }
            // スクロール位置表示は全画面で出さない
            .scrollIndicators(.hidden)
            .background(palette.canvas)
            .navigationTitle(Text("edit.group"))
            .navigationBarTitleDisplayMode(.inline)
            // タイトルの左に小さなアイコンを付け、パックとグループのどちらを編集しているかを見て分かるようにする
            .toolbar {
                // 編集画面の右上から、表示中のレイアウトに合う操作説明を開く
                ToolbarItem(placement: .navigationBarTrailing) {
                    ScreenHelpButton(page: .groupEdit(usesNewLayout: usesNewEditLayout))
                }
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 6) {
                        Image(systemName: "square")
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(Color.accentColor)
                            .accessibilityHidden(true)
                        Text("edit.group")
                            .font(.headline)
                    }
                }
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        // 閉じる
                        dismiss()
                    } label: {
                        Image(systemName: "chevron.down")
                            .imageScale(.large)
                            .symbolRenderingMode(.hierarchical)
                    }
                }
            }
        }
        // 旧デザインは従来どおり高さ 500、新デザインは中身ぴったりで開く（収まらないときだけ全画面へ引き上げられる）
        .presentationDetents(sheetDetents)
        .presentationDragIndicator(isSheetOverflowing ? .visible : .hidden)
        .onAppear {
            // === Fix 7: lifecycle 不均衡対策 ===
            // 二重 onAppear（NavigationStack のプッシュ復帰時など）を考慮し、
            // 未開始のときだけ groupingBegin する。
            // 通常の編集開始時はここで Undo グループが 1 つ開かれ、
            // 編集内容全体が「1 つの Undo」として扱われる。
            beginUndoGroupingIfNeeded()
            // 名前が空でも自動でフォーカスしない（キーボードで画面が隠れるため。入力欄をタップしたときだけ出す）
        }
        .onDisappear() {
            // === Fix 7: lifecycle 不均衡対策 ===
            // 末尾のスペースと改行を除去（編集内容の正規化）
            group.name = group.name.trimTrailSpacesAndNewlines
            group.memo = group.memo.trimTrailSpacesAndNewlines
            // begin したときだけ end する。これにより onAppear なしの onDisappear や
            // 二重 onDisappear でも transactionDepth が壊れない。
            endUndoGroupingIfNeeded()
        }
        .sheet(isPresented: $isShowingMoveSheet) {
            GroupMoveSheetView(packs: sortedPacks,
                               groupName: group.name,
                               fontScale: fontScale,
                               selectedPackID: $selectedPackID,
                               keepOriginal: $keepSourceGroup,
                               insertPosition: $moveInsertPosition,
                               disableConfirm: selectedPack.map { destination in
                                   // 同じパック内の移動以外は両方の上限を確認する
                                   !(destination.id == group.parent?.id && !keepSourceGroup) &&
                                   (!destination.canAddRegularGroup || !destination.canAddItems(group.child.count))
                               } ?? true,
                               onConfirm: handleMoveConfirmation,
                               onCancel: { isShowingMoveSheet = false })
                .appFontScale(fontScale)
                .presentationDetents([.height(moveSheetHeight)])
                .presentationBackground(palette.canvas)
        }
    }

    private var moveSheetHeight: CGFloat {
        switch fontScale {
        case .large:
            return 430
        case .xLarge:
            return 500
        default:
            return 360
        }
    }

    /// === Fix 7: Undo グループの安全な開始 ===
    /// `isUndoGroupingActive` フラグで再入を防止する。既に開いていれば何もしない。
    /// onAppear が複数回呼ばれた場合でも、グルーピングは 1 回だけ開始される。
    private func beginUndoGroupingIfNeeded() {
        guard !isUndoGroupingActive else { return }
        modelContext.undoManager?.groupingBegin()
        isUndoGroupingActive = true
    }

    /// === Fix 7: Undo グループの安全な終了 ===
    /// `isUndoGroupingActive` が立っているときだけ end を呼ぶ。
    /// これにより、onAppear なしの onDisappear、または onDisappear の二重呼び出しで
    /// `UndoStackService.transactionDepth` が負方向に進むのを防ぐ。
    private func endUndoGroupingIfNeeded() {
        guard isUndoGroupingActive else { return }
        modelContext.undoManager?.groupingEnd()
        isUndoGroupingActive = false
    }

    private var actionBar: some View {
        Group {
            if usesNewEditLayout {
                // 新デザイン：文字を欠けさせず、全部同じ文字サイズのまま1行に収める
                ShrinkToFitRow {
                    actionBarButtons
                }
            } else {
                actionBarButtons
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: EditStyle.cornerRadius, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .buttonStyle(.borderless)
    }

    private var actionBarButtons: some View {
        HStack(spacing: 6) {
            // 新デザインでは、チェックは上の「全部チェック」の行で行う
            if !usesNewEditLayout {
                compactActionButton(title: LocalizedStringKey(allItemsChecked ? "check.off" : "check"),
                                    fixedWidth: 108,
                                    twoLineTitle: checkTwoLineTitle,
                                    systemImage: allItemsChecked ? "checkmark.square" : "square",
                                    tint: .accentColor,
                                    action: checkToggle)
            }

            compactActionButton(title: "copy",
                                systemImage: "plus.square.on.square",
                                tint: .accentColor) {
                // 複製する全件が入る場合だけ追加する
                guard UsagePlanStore.shared.allow(modelContext, items: group.child.count) else { return }
                if group.duplicate() {
                    ToastCenter.shared.show(.copied(name: group.name, placeholder: "new.group"))
                }
            }
            .disabled(group.parent.map { !$0.canAddRegularGroup || !$0.canAddItems(group.child.count) } ?? true)

            compactActionButton(title: "move",
                                systemImage: "hand.point.up.left.and.text",
                                tint: .blue) {
                prepareMoveSheet()
                isShowingMoveSheet = true
            }

            Spacer(minLength: 0)

            compactActionButton(title: "delete",
                                systemImage: "trash",
                                tint: .red) {
                // シートを閉じてから削除処理を行う
                dismiss()
                // 消したら名前が読めなくなるので、先に控えておく
                let name = group.name
                group.delete()
                ToastCenter.shared.show(.deleted(name: name, placeholder: "new.group"))
            }
        }
    }

    private func compactActionButton(title: LocalizedStringKey,
                                     fixedWidth: CGFloat? = nil,
                                     twoLineTitle: (LocalizedStringKey, LocalizedStringKey)? = nil,
                                     systemImage: String,
                                     tint: Color,
                                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                // アイコンは同じ大きさ・太さにそろえ、ボタンの色を淡く敷いた丸に載せる
                EditActionIcon(systemName: systemImage, tint: tint)
                if let twoLineTitle {
                    VStack(spacing: 0) {
                        Text(twoLineTitle.0)
                        Text(twoLineTitle.1)
                    }
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .multilineTextAlignment(.center)
                } else {
                    // 幅の狭い端末（SE など）で長い言語が入りきらないときは、はみ出さずに文字を縮める
                    // （はみ出すとシートの中身ごと横に広がり、左右の余白が無くなるため）
                    // 新デザインは縮めず省略もしない（文字サイズは ShrinkToFitRow が全ボタンまとめて下げる）
                    if usesNewEditLayout {
                        Text(title)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    } else {
                        Text(title)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                }
            }
            // 幅に余裕があれば fixedWidth まで広げ、足りなければ縮める（チェックの文字切り替えでボタン幅が揺れないよう上限で揃える）
            .frame(minWidth: 52, idealWidth: fixedWidth, maxWidth: fixedWidth)
            .padding(.vertical, 6)
            .padding(.horizontal, 6)
            .contentShape(Rectangle())
        }
        .tint(tint)
    }

    private var checkTwoLineTitle: (LocalizedStringKey, LocalizedStringKey)? {
        if fontScale == .large || fontScale == .xLarge {
            return ("check.label", allItemsChecked ? "check.off.state" : "check.on.state")
        }
        return nil
    }

    private func editCard<Content: View>(title: LocalizedStringKey,
                                         minHeight: CGFloat,
                                         isFocused: Bool = false,
                                         @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            EditSectionTitle(title)

            content()
                .frame(minHeight: minHeight)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: EditStyle.cornerRadius, style: .continuous)
                        .fill(Color(.secondarySystemGroupedBackground))
                )
                // 入力中のカードだけ青い枠で囲む
                .overlay(
                    RoundedRectangle(cornerRadius: EditStyle.cornerRadius, style: .continuous)
                        .strokeBorder(Color.accentColor,
                                      lineWidth: isFocused ? EditStyle.focusBorderWidth : 0)
                        .allowsHitTesting(false)
                )
                .animation(.easeOut(duration: 0.15), value: isFocused)
        }
    }

    private var nameFocusBinding: Binding<Bool> {
        Binding(
            get: { nameIsFocused },
            set: { nameIsFocused = $0 }
        )
    }

    private var memoFocusBinding: Binding<Bool> {
        Binding(
            get: { memoIsFocused },
            set: { memoIsFocused = $0 }
        )
    }

    /// 従来どおり、配下の全item.checkを現在の全チェック状態から反転する（旧デザインのチェックON／OFF）
    private func checkToggle() {
        updateChecks(!allItemsChecked)
    }

    /// 配下の全item.checkを指定状態へ揃える（true で全部チェック、false で全部外す）。.stockは設定に応じて連動する
    private func updateChecks(_ checked: Bool) {
        // Undo grouping BEGIN
        modelContext.undoManager?.groupingBegin()
        defer {
            // Undo grouping END
            modelContext.undoManager?.groupingEnd()
        }
        let items = group.child
        for item in items {
            if checked {
                // OFF --> ON
                item.check = (0 < item.need)
                // チェックと在庫数を連動させる
                if linkCheckWithStock {
                    item.stock = item.need
                }
            } else {
                // ON --> OFF
                item.check = false
                if linkCheckOffWithZero {
                    // チェックOFF時の在庫クリアは新設フラグで制御
                    item.stock = 0
                }
            }
        }
    }

    /// 移動シートを表示する前に前回の選択内容を同期する
    private func prepareMoveSheet() {
        keepSourceGroup = lastMoveKeepOriginal
        if let storedInsertPosition = MoveInsertPosition(rawValue: lastMoveInsertPositionRawValue) {
            moveInsertPosition = storedInsertPosition
        } else {
            moveInsertPosition = .end
        }

        // 前回選択したPackが存在すれば再利用する。無ければ現在所属Packを使う
        if let storedPack = sortedPacks.first(where: { $0.id == lastMovePackID }) {
            selectedPackID = storedPack.id
        } else if let currentPackID = group.parent?.id,
                  sortedPacks.contains(where: { $0.id == currentPackID }) {
            selectedPackID = currentPackID
        } else if let firstPack = sortedPacks.first {
            selectedPackID = firstPack.id
        } else {
            selectedPackID = ""
        }
    }

    /// 移動確定時の処理
    private func handleMoveConfirmation() {
        guard let destinationPack = selectedPack else { return }

        // 移動では合計が変わらないのでコピーだけを確認する
        guard !keepSourceGroup || UsagePlanStore.shared.allow(modelContext, items: group.child.count) else { return }
        performMoveOrCopy(to: destinationPack, copy: keepSourceGroup)
        lastMovePackID = destinationPack.id
        lastMoveInsertPositionRawValue = moveInsertPosition.rawValue
        lastMoveKeepOriginal = keepSourceGroup
        isShowingMoveSheet = false
        dismiss()
    }

    /// Groupを移動または複製する
    private func performMoveOrCopy(to destinationPack: M1Pack, copy: Bool) {
        // 同一パック内の移動以外は、通常グループ数と総アイテム数を確認する
        guard let sourcePack = group.parent,
              (!copy && destinationPack.id == sourcePack.id) ||
              (destinationPack.canAddRegularGroup && destinationPack.canAddItems(group.child.count)) else { return }
        // Undo grouping BEGIN
        modelContext.undoManager?.groupingBegin()
        defer {
            // Undo grouping END
            modelContext.undoManager?.groupingEnd()
        }

        let destinationGroups = destinationPack.child.sorted { $0.order < $1.order }
        let insertIndex: Int
        switch moveInsertPosition {
        case .start:
            insertIndex = 0
        case .end:
            insertIndex = destinationGroups.count
        }
        let clampedIndex = max(0, min(insertIndex, destinationGroups.count))

        let newOrder = sparseOrderForInsertion(items: destinationGroups, index: clampedIndex) {
            // child配列は触らずorderのみ補正
            normalizeSparseOrders(destinationGroups)
        }

        if copy {
            // グループ本体を複製して新しいPackへ追加する
            let newGroup = M2Group(name: group.name,
                                   memo: group.memo,
                                   order: newOrder,
                                   parent: destinationPack)
            modelContext.insert(newGroup)

            // アイテムも順番を保ったまま複製する
            let orderedItems = group.child.sorted { lhs, rhs in
                if lhs.order != rhs.order {
                    return lhs.order < rhs.order
                }
                return lhs.id < rhs.id
            }
            for item in orderedItems {
                let newItem = M3Item(name: item.name,
                                     memo: item.memo,
                                     stock: item.stock,
                                     need: item.need,
                                     weight: item.weight,
                                     tags: item.tags,
                                     order: item.order,
                                     parent: newGroup)
                modelContext.insert(newItem)
            }
        } else {
            // グループを別Packへ移動し、orderを更新する
            group.parent = destinationPack
            group.order = newOrder
        }
    }
}

/// グループ移動用のシート
private struct GroupMoveSheetView: View {
    @Environment(\.packlinPalette) private var palette
    let packs: [M1Pack]
    let groupName: String
    let fontScale: FontScale
    @Binding var selectedPackID: String
    @Binding var keepOriginal: Bool
    @Binding var insertPosition: GroupEditView.MoveInsertPosition
    let disableConfirm: Bool
    let onConfirm: () -> Void
    let onCancel: () -> Void

    private var sortedPacks: [M1Pack] {
        // パック一覧もorder順で扱う
        packs.sorted { $0.order < $1.order }
    }

    private var titleText: Text {
        groupName.isEmpty ? Text("new.group") : Text(verbatim: groupName)
    }

    private var titleFont: Font {
        switch fontScale {
        case .large:
            return .title3.weight(.semibold)
        case .xLarge:
            return .title2.weight(.semibold)
        default:
            return .headline.weight(.semibold)
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("to") {
                    // 送り先のパック選択
                    Picker(selection: $selectedPackID) {
                        ForEach(sortedPacks, id: \.id) { pack in
                            pack.name.truncTail(20)
                                .placeholderText("new.pack")
                                .tag(pack.id)
                        }
                    } label: {
                        Label("", systemImage: "case")
                            .foregroundStyle(.secondary)
                    }
                    .pickerStyle(.menu)

                    // 挿入位置（先頭 or 末尾）
                    Picker("insert.position", selection: $insertPosition) {
                        ForEach(GroupEditView.MoveInsertPosition.allCases) { position in
                            Text(position.titleKey)
                                .tag(position)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section("from") {
                    // 元のグループを残す（複製）かどうか
                    Toggle("make.copy", isOn: $keepOriginal)
                }
            }
            // スクロール位置表示は全画面で出さない
            .scrollIndicators(.hidden)
            .scrollContentBackground(.hidden)
            .background(palette.canvas)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        onCancel()
                    } label: {
                        Image(systemName: "chevron.down")
                            .imageScale(.large)
                            .symbolRenderingMode(.hierarchical)
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(LocalizedStringKey(keepOriginal ? "copy.2" : "move.2"), action: onConfirm)
                        .disabled(disableConfirm)
                        .buttonStyle(.borderedProminent)
                        .tint(.accentColor)
                        .padding(.horizontal, 16)
                }
                ToolbarItem(placement: .principal) {
                    titleText
                        .font(titleFont)
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                        .frame(maxWidth: .infinity)
                }
            }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
