//  アイテム編集画面
//  名称、メモ、数量、移動、複製、前後移動をまとめる
//

import SwiftUI
import SwiftData
import UIKit
import AZDial

private enum PacklinDialSettings {
    static let styleKey = AppStorageKey.dialStyle
    static let tuningKey = AppStorageKey.dialTuning
    static let defaultTuning = AZDialInteractionTuningPreset.mild.tuning

    static func loadTuning(from data: Data) -> AZDialInteractionTuning {
        guard !data.isEmpty,
              let tuning = try? JSONDecoder().decode(AZDialInteractionTuning.self, from: data) else {
            // 未設定時の感度は「控えめ」を既定値にする
            return defaultTuning
        }
        return tuning
    }

    static func encodeTuning(_ tuning: AZDialInteractionTuning) -> Data {
        (try? JSONEncoder().encode(tuning)) ?? Data()
    }
}

/// 画面遷移用のアイテム編集ビュー
struct ItemEditView: View {
    let pack: M1Pack
    let group: M2Group
    @Bindable var item: M3Item
    let onDismiss: () -> Void
    let onSelectItem: (M3Item) -> Void
    let adjacentItemProvider: ((M3Item, Int) -> M3Item?)?

    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject private var history: UndoStackService
    @EnvironmentObject private var navigationStore: NavigationStore

    @State private var focusedField: Field?
    /// 名前の候補のもと（名前の欄に入ったときに全パックのアイテムから作る）
    @State private var nameCatalog: [ItemNameSuggestion] = []
    /// 増やすと名前の欄を入力中に戻す（候補を選んだあとも続けて入力できるように）
    @State private var nameRefocusRequest = 0
    /// 改行で続けて追加したアイテムと、その前のアイテム（空のまま改行したら追加をやめて前に戻る）
    /// 続けて追加したアイテムと、その前のアイテム。initial は作ったときの中身（空欄のまま終えたかを比べる）
    @State private var continuousAdd: (addedID: M3Item.ID, previousID: M3Item.ID, initial: M3ItemContent)?
    @AppStorage(AppStorageKey.weightDisplayInKg) private var weightDisplayInKg: Bool = DEF_weightDisplayInKg
    @Query(sort: [SortDescriptor(\M1Pack.order)]) private var packs: [M1Pack]
    // PackListViewと同じ表示モードを共有し、初心者向け説明の表示を切り替える
    @AppStorage(AppStorageKey.displayMode) private var displayMode: DisplayMode = .default
    @AppStorage(AppStorageKey.fontScale) private var fontScale: FontScale = .default
    // 不揮発保存
    @AppStorage(AppStorageKey.insertionPosition) private var insertionPosition: InsertionPosition = .default
    @AppStorage(AppStorageKey.linkCheckWithStock) private var linkCheckWithStock: Bool = DEF_linkCheckWithStock
    @AppStorage(AppStorageKey.linkCheckOffWithZero) private var linkCheckOffWithZero: Bool = DEF_linkCheckOffWithZero
    // 不揮発保存：itemEdit.move用
    @AppStorage("itemEdit.move.lastPackID") private var lastMovePackID: String = ""
    @AppStorage("itemEdit.move.lastGroupID") private var lastMoveGroupID: String = ""
    @AppStorage("itemEdit.move.lastInsertPosition") private var lastMoveInsertPositionRawValue: String = MoveInsertPosition.end.rawValue
    @AppStorage("itemEdit.move.lastKeepOriginal") private var lastMoveKeepOriginal: Bool = false

    @State private var canUndo = false
    @State private var canRedo = false
    @State private var isShowingMoveSheet = false
    @State private var selectedPackID: String
    @State private var selectedGroupID: String
    @State private var keepSourceItem = false
    @State private var moveInsertPosition: MoveInsertPosition = .end
    @State private var isDraggingInsideQuantitySection = false
    /// タグ一覧を出すか。画面遷移を速く始めるため、開いた直後は出さず、遷移が終わる頃に出す
    @State private var showsTagEditor = false
    /// 数量の操作をダイアルにするか（既定はステッパ）。右上のボタンでタップの都度切り替える
    @AppStorage(AppStorageKey.itemQuantityUsesDial) private var quantityUsesDial = false
    /// 画面のデザイン（設定で旧デザインと新デザイン V3.6 を切り替える）
    @AppStorage(AppStorageKey.editLayout) private var editLayout: EditLayout = .default
    private var usesNewEditLayout: Bool { editLayout == .v36 }
    @State private var isShowingDialSettings = false

    /// === Fix 7: Undo グループ開閉のバランス保証フラグ ===
    /// onAppear / onDisappear は NavigationStack の遷移や iOS のシート再描画で
    /// 必ずしも 1:1 に呼ばれない。アンバランスになると UndoStackService の
    /// transactionDepth が破綻して、それ以降の操作が履歴に記録されなくなる。
    /// このフラグで「begin したかどうか」を覚えておき、end は対応する begin が
    /// あった場合のみ呼ぶ（再入時の二重 begin / 不対応 end を防止）。
    @State private var isUndoGroupingActive: Bool = false

    @AppStorage(PacklinDialSettings.styleKey) private var dialStyleID = DialStyle.shape.id
    @AppStorage(PacklinDialSettings.tuningKey) private var dialTuningData = Data()

    private let sectionCornerRadius: CGFloat = EditStyle.cornerRadius
    /// タグの編集シート（タグ欄の「編集」から開く）
    @State private var isShowingTagManager = false
    /// タグの編集シートで行った名前の変更・削除（タグ欄は作り直さず、これだけを反映する）
    /// 作り直すと、どのアイテムにも付いていないタグが一覧から消えてしまうため
    @State private var tagManageEdits: [TagManageEdit] = []
    /// タグ欄に出しているタグ（どのアイテムにも付いていないものを編集シートに出すため）
    @State private var shownTags: [String] = []
    /// タグ欄にあって、どのアイテムにも付いていないタグ
    private var unusedShownTags: [String] {
        let counts = pack.tagItemCounts
        return shownTags.filter { (counts[$0] ?? 0) == 0 }
    }
    /// タグ欄の入力欄からタグ一覧の2行目まで（入力欄にフォーカスが入ったら、ここがキーボードの上に来るまでスクロールする）
    private let tagScrollAnchorID = "itemEdit.tagScrollAnchor"

    /// アクションボタンの理想幅
    private var idealActionButtonWidth: CGFloat {
        switch fontScale {
        case .system, .standard:
            return 90
        case .large, .xLarge:
            return 100
        }
    }

    // MARK: - 操作ボタン（グループ式・タグ式で並べ方を変えるため部品にする）

    private func previousItemButton(width buttonWidth: CGFloat) -> some View {
        Button {
            // (-1) 1つ前のアイテムを編集対象に切り替える
            selectAdjacentItem(by: -1)
        } label: {
            actionButtonFrame(actionButtonContent("back", systemImage: "arrow.up.circle"),
                              width: buttonWidth,
                              tint: .accentColor)
        }
        .accessibilityLabel(Text("back"))
        .disabled(!canSelectPreviousItem)
    }

    private func nextItemButton(width buttonWidth: CGFloat) -> some View {
        Button {
            // (+1) 1つ次のアイテムを編集対象に切り替える
            selectAdjacentItem(by: 1)
        } label: {
            actionButtonFrame(actionButtonContent("next", systemImage: "arrow.down.circle"),
                              width: buttonWidth,
                              tint: .accentColor)
        }
        .accessibilityLabel(Text("next"))
        .disabled(!canSelectNextItem)
    }

    private func copyItemButton(width buttonWidth: CGFloat) -> some View {
        Button {
            if let copied = item.duplicate() {
                if adjacentItemProvider != nil {
                    // 縦覧から開いたときだけ、戻ったときにコピー元の直下へ並べる
                    // （グループ式のアイテム一覧は order どおりなので、もともと直下に並ぶ）
                    navigationStore.pendingDuplicateSources[copied.id] = item.id
                }
                ToastCenter.shared.show(.copied(name: item.name, placeholder: "new.item"))
            }
            onDismiss()
        } label: {
            actionButtonFrame(actionButtonContent("copy", systemImage: "plus.square.on.square"),
                              width: buttonWidth,
                              tint: .accentColor)
        }
        .disabled(!pack.canAddItems())
        .accessibilityLabel(Text("copy"))
    }

    private func deleteItemButton(width buttonWidth: CGFloat) -> some View {
        Button(role: .destructive) {
            // 消したら名前が読めなくなるので、先に控えておく
            let name = item.name
            item.delete()
            onDismiss()
            ToastCenter.shared.show(.deleted(name: name, placeholder: "new.item"))
        } label: {
            actionButtonFrame(actionButtonContent("delete", systemImage: "trash"),
                              width: buttonWidth,
                              tint: .red)
        }
        .accessibilityLabel(Text("delete"))
    }

    /// 操作ボタンの見た目（幅・高さ・下地）
    /// 枠線は付けず、ボタンの色を淡く敷いて塗りだけで見せる（削除は赤、追加は追加の色）
    private func actionButtonFrame<Content: View>(_ content: Content,
                                                  width buttonWidth: CGFloat,
                                                  tint: Color = .accentColor) -> some View {
        content
            .frame(width: buttonWidth, height: 44)
            .background(
                RoundedRectangle(cornerRadius: sectionCornerRadius, style: .continuous)
                    .fill(tint.opacity(EditStyle.actionFillOpacity))
            )
    }

    /// 先頭に追加
    private func addHeadButton(width buttonWidth: CGFloat) -> some View {
        Button {
            addItemEdit(at: .head)
        } label: {
            actionButtonFrame(actionButtonContent("top", systemImage: "plus.circle")
                                .foregroundStyle(COLOR_ADD_ACTION),
                              width: buttonWidth,
                              tint: COLOR_ADD_ACTION)
        }
        .accessibilityLabel(Text("top"))
        .disabled(!pack.canAddItems())
    }

    /// 末尾に追加
    private func addTailButton(width buttonWidth: CGFloat) -> some View {
        Button {
            addItemEdit(at: .tail)
        } label: {
            actionButtonFrame(actionButtonContent("bottom", systemImage: "plus.circle")
                                .foregroundStyle(COLOR_ADD_ACTION),
                              width: buttonWidth,
                              tint: COLOR_ADD_ACTION)
        }
        .accessibilityLabel(Text("bottom"))
        .disabled(!pack.canAddItems())
    }

    /// 移動（移動先を選ぶシートを開く）
    private func moveItemButton(width buttonWidth: CGFloat) -> some View {
        Button {
            prepareMoveSheet()
            isShowingMoveSheet = true
        } label: {
            actionButtonFrame(actionButtonContent("move", systemImage: "hand.point.up.left.and.text"),
                              width: buttonWidth)
        }
        .accessibilityLabel(Text("move"))
    }

    /// アイテムを初期値に戻す（「消す」）
    private func resetItemButton(width buttonWidth: CGFloat, title: LocalizedStringKey) -> some View {
        Button(role: .destructive) {
            resetItemToInitialState()
        } label: {
            actionButtonFrame(actionButtonContent(title, systemImage: "eraser"),
                              width: buttonWidth,
                              tint: Color(.systemPink))
        }
        .accentColor(Color(.systemPink))
        .accessibilityLabel(Text(title))
    }

    private func actionButtonWidth(for availableWidth: CGFloat) -> CGFloat {
        // 4列ボタンが画面幅を超えないよう、実表示幅から1ボタン幅を逆算する
        let fittedWidth = (availableWidth - actionButtonSpacing * 3) / 4
        return min(idealActionButtonWidth, max(58, fittedWidth))
    }

    private func actionButtonContent(_ title: LocalizedStringKey, systemImage: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: systemImage)
                .symbolRenderingMode(.hierarchical)
                .fixedSize()
            Text(title)
                // 狭い端末では文字だけ縮小し、アイコンサイズは維持する
                .lineLimit(1)
                .minimumScaleFactor(0.55)
                .allowsTightening(true)
        }
        // ボタン枠に文字が張り付かないよう、内容側に最小余白を持たせる
        .padding(.horizontal, 2)
    }

    private var contentHorizontalPadding: CGFloat {
        switch fontScale {
        case .large, .xLarge:
            // 大きい文字でも他画面と揃うよう左右に8pt残す
            return 8
        default:
            return 20
        }
    }

    private var actionButtonSpacing: CGFloat {
        switch fontScale {
        case .large, .xLarge:
            // 大きい文字ではボタン間隔を詰めて横欠けを防ぐ
            return 6
        default:
            return 6
        }
    }

    private var headerHorizontalPadding: CGFloat {
        switch fontScale {
        case .large, .xLarge:
            // ヘッダーも大きい文字では本文と同じ余白に揃える
            return 8
        default:
            return 16
        }
    }

    private var dialSettingsFontScale: FontScale {
        switch fontScale {
        case .xLarge:
            // AZDial設定は横幅固定のプリセットがあるため「特大」を「大」に丸める
            return .large
        default:
            return fontScale
        }
    }

    private var isBeginnerMode: Bool { displayMode == .beginner }
    // ヘッダーの高さを表示モードで変える
    private var headerHeight: CGFloat {
        // 初心者ヘルプを欠けさせないよう、文字サイズに応じてヘッダーを高くする
        isBeginnerMode ? appHeaderHeightForBeginner(fontScale) : appHeaderHeightForExpert(fontScale)
    }

//    private var nameFieldMinHeight: CGFloat {
//        UIFont.preferredFont(forTextStyle: .title2).lineHeight * 2 + 16
//    }

    private var canSelectPreviousItem: Bool {
        adjacentItem(offset: -1) != nil
    }

    private var canSelectNextItem: Bool {
        adjacentItem(offset: 1) != nil
    }
    
    private enum Field: Hashable {
        case name
        case memo
    }

    private func focusBinding(for field: Field) -> Binding<Bool> {
        Binding(
            get: { focusedField == field },
            set: { newValue in
                if newValue {
                    focusedField = field
                } else if focusedField == field {
                    focusedField = nil
                }
            }
        )
    }

    enum MoveInsertPosition: String, CaseIterable, Identifiable {
        case start
        case end

        var id: String { rawValue }

        var titleKey: LocalizedStringKey {
            switch self {
            case .start:
                return "top.group"
            case .end:
                return "bottom.group"
            }
        }
    }

    init(pack: M1Pack,
         group: M2Group,
         item: M3Item,
         onDismiss: @escaping () -> Void,
         onSelectItem: @escaping (M3Item) -> Void,
         adjacentItemProvider: ((M3Item, Int) -> M3Item?)? = nil) {
        self.pack = pack
        self.group = group
        self._item = Bindable(item)
        self.onDismiss = onDismiss
        self.onSelectItem = onSelectItem
        self.adjacentItemProvider = adjacentItemProvider
        self._selectedPackID = State(initialValue: pack.id)
        self._selectedGroupID = State(initialValue: group.id)
    }

    var body: some View {
        ScrollViewReader { scrollProxy in
            ScrollView {
                VStack(alignment: .leading, spacing: EditStyle.cardSpacing) {
                    //    // 見出し
                    //    VStack(alignment: .leading, spacing: 4) {
                    //        // パック名 表示
                    //        pack.name.placeholderText("新しいパック")
                    //            .font(.caption)
                    //            .foregroundStyle(.secondary)
                    //        // グループ名 表示
                    //        group.name.placeholderText("新しいグループ")
                    //            .font(.headline)
                    //    }
                    if usesNewEditLayout {
                        // 新しい並び：中身（名称・数量・タグ・メモ）を先に、操作は最後に置く
                        // 前へ・次へは画面下に固定する（bottomNavigationBar）
                        nameSection
                        quantitySection
                        tagSection(scrollProxy: scrollProxy)
                        memoSection
                        newActionsSection
                    } else {
                        legacyActionsSection
                        nameSection
                        quantitySection
                        memoSection
                        tagSection(scrollProxy: scrollProxy)
                    }
                }
                .padding(.horizontal, contentHorizontalPadding)
                .padding(.vertical, 12)
            }
        }
        // スクロール位置表示は全画面で出さない
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        // 新しい画面：前へ・次へを画面下に固定する（入力中はキーボードの上に出さない）
        .safeAreaInset(edge: .bottom) {
            if usesNewEditLayout && focusedField == nil {
                bottomNavigationBar
            }
        }
        // パックのタグを一覧で名前の変更・削除する
        .sheet(isPresented: $isShowingTagManager) {
            TagManageSheet(pack: pack, unusedTags: unusedShownTags) { edit in
                tagManageEdits.append(edit)
            }
            .appFontScale(fontScale)
        }
        .background(COLOR_ROW_GROUP)
        //.navigationTitle("アイテム編集")
        .navigationBarBackButtonHidden(true)
        //.navigationBarTitleDisplayMode(.inline)
        //.toolbar(.hidden, for: .navigationBar)
        .safeAreaInset(edge: .top) {
            // 編集画面でもPackListView風のヘッダーを共通化し、タイトルを下段へ移動
            // 中央揃えのタイトルで、長い名称でも視線が中央に集まり読みやすくなるようにする
            // spacingを詰めて上下の余白を半分程度に抑え、編集領域を広く確保する
            VStack(alignment: .center, spacing: 6) {
                HStack(spacing: 0) {
                    // 戻る＋説明
                    VStack(spacing: 6) {
                        Button {
                            onDismiss()
                        } label: {
                            Image(systemName: "chevron.backward")
                                .imageScale(.large)
                                .symbolRenderingMode(.hierarchical)
                        }
                        .buttonStyle(.borderless)

                        if isBeginnerMode {
                            Text("back.items")
                                .font(.caption2)
                                .lineLimit(3)
                                .minimumScaleFactor(0.7)
                                .allowsTightening(true)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                    }
                    .frame(width: 50)
                    .padding(.horizontal, 4)

                    // Undo＋説明
                    VStack(spacing: 6) {
                        Button {
                            canUndo = false
                            modelContext.undoManager?.performUndo()
                        } label: {
                            Image(systemName: "arrow.uturn.backward")
                                .imageScale(.small)
                                .symbolRenderingMode(.hierarchical)
                        }
                        .buttonStyle(.borderless)
                        .disabled(!canUndo)

                        if isBeginnerMode {
                            Text("undo.last.change")
                                .font(.caption2)
                                .lineLimit(3)
                                .minimumScaleFactor(0.7)
                                .allowsTightening(true)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                    }
                    .frame(maxWidth: 55)
                    .padding(.horizontal, 4)

                    Spacer()
                    
                    if isBeginnerMode {
                        Text("item.edit")
                            .font(.system(size: 15))
                            .lineLimit(3)
                            .minimumScaleFactor(0.7)
                            .allowsTightening(true)
                            .frame(minWidth: 50)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        Spacer()
                    }
                    
                    // Redo＋説明
                    VStack(spacing: 6) {
                        Button {
                            canRedo = false
                            modelContext.undoManager?.performRedo()
                        } label: {
                            Image(systemName: "arrow.uturn.forward")
                                .imageScale(.small)
                                .symbolRenderingMode(.hierarchical)
                        }
                        .buttonStyle(.borderless)
                        .disabled(!canRedo)

                        if isBeginnerMode {
                            Text("redo.undone.change")
                                .font(.caption2)
                                .lineLimit(3)
                                .minimumScaleFactor(0.7)
                                .allowsTightening(true)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                    }
                    .frame(maxWidth: 55)
                    .padding(.horizontal, 4)

                    // 追加＋説明
                    VStack(spacing: 6) {
                        Button {
                            addItemEdit()
                        } label: {
                            Image(systemName: "plus.circle")
                                .imageScale(.large)
                                .symbolRenderingMode(.hierarchical)
                                .foregroundStyle(COLOR_ADD_ACTION)
                        }
                        .buttonStyle(.borderless)
                        .disabled(!pack.canAddItems())

                        if isBeginnerMode {
                            Text("add.new.item")
                                .font(.caption2)
                                .lineLimit(3)
                                .minimumScaleFactor(0.7)
                                .allowsTightening(true)
                                .foregroundStyle(COLOR_ADD_ACTION)
                                .multilineTextAlignment(.center)
                        }
                    }
                    .frame(width: 74)
                    .padding(.horizontal, 4)
                }

                // パック＞グループ＞アイテムのパンくずを並べ、各名称は画面幅の1/4までに抑える
                BreadcrumbView(
                    packName: pack.name.placeholder("new.pack"),
                    // タグ式はグループを見せないのでパンくずからも外す
                    groupName: pack.classifyMode == .tag ? nil : group.name.placeholder("new.group"),
                    itemName: item.name.placeholder("new.item"),
                    rootAction: { navigationStore.path = NavigationPath() },
                    packAction: { navigationStore.path = NavigationPath([AppDestination.groupList(packID: pack.id)]) },
                    groupAction: pack.classifyMode == .tag ? nil : { navigationStore.path = NavigationPath([AppDestination.groupList(packID: pack.id), AppDestination.itemList(packID: pack.id, groupID: group.id)]) },
                    itemAction: nil
                )
            }
            // iPadマルチウィンドウ時の左上システムアイコンに隠れないよう、ヘッダー全体を右へ寄せる
            .padding(.leading, ipadWindowControlInset())
            .tint(.primary)
            .frame(height: headerHeight)
            .padding(.horizontal, headerHorizontalPadding)
            // ヘッダーの上下余白を控えめにして編集フォームを広く見せる
            .padding(.vertical, 3)
            .background(.thinMaterial)
            // 初心者ヘルプ・タイトル・パンくずを「大」までで頭打ち
            .cappedAtLargeFontSize()
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 30, coordinateSpace: .local)
                .onEnded { value in
                    let horizontal = value.translation.width
                    let vertical = value.translation.height
                    if !(horizontal <= 80 || abs(vertical) >= abs(horizontal)) {
                        guard !isDraggingInsideQuantitySection else {
                            // ダイアル範囲を除外して閉じられないようにする
                            return
                        }
                        // 右へスワイプしたときに閉じる
                        onDismiss()
                    }
                    else if vertical < -20, abs(horizontal) < abs(vertical) {
                        // 下へスワイプ時、キーボードを隠す
                        dismissKeyboard()
                    }
                }
        )
        .onAppear {
            // === Fix 7: lifecycle 不均衡対策 ===
            // 二重 onAppear（戻り遷移時など）を考慮し、未開始のときだけ begin する
            beginUndoGroupingIfNeeded()
            // 名前が空でも自動でフォーカスしない（キーボードで画面が隠れるため。入力欄をタップしたときだけ出す）
            // ただし追加したばかりのアイテムは、名前から入れるので名前の欄にフォーカスする
            if navigationStore.pendingNameFocusItemID == item.id {
                navigationStore.pendingNameFocusItemID = nil
                focusedField = .name
            }
        }
        .onDisappear {
            // === Fix 7: lifecycle 不均衡対策 ===
            // Trim：末尾の空白・改行を正規化
            item.name = item.name.trimTrailSpacesAndNewlines
            item.memo = item.memo.trimTrailSpacesAndNewlines
            // チェックと在庫数を連動させる
            // 数が足りなくなったときだけチェックを外す。充足しただけでは自動でチェックしない（○ のまま、確かめてから ✔︎ を付けてもらう）
            if linkCheckWithStock, item.check, !(0 < item.need && item.need <= item.stock) {
                item.check = false
            }
            // begin したときだけ end する。transactionDepth の破綻を防ぐ
            endUndoGroupingIfNeeded()
        }
        .onReceive(NotificationCenter.default.publisher(for: .updateUndoRedo, object: nil)) { _ in
            updateUndoRedo()
        }
        .sheet(isPresented: $isShowingMoveSheet) {
            // 移動 設定シート
            ItemMoveSheetView(
                packs: sortedPacks,
                itemName: item.name,
                fontScale: fontScale,
                selectedPackID: $selectedPackID,
                selectedGroupID: $selectedGroupID,
                keepOriginal: $keepSourceItem,
                insertPosition: $moveInsertPosition,
                disableConfirm: selectedDestinationGroup.map { destination in
                    // 同じパック内の移動だけは総数を増やさない
                    !(destination.parent?.id == pack.id && !keepSourceItem) &&
                    destination.parent?.canAddItems() != true
                } ?? true,
                onConfirm: handleMoveConfirmation,
                onCancel: { isShowingMoveSheet = false }
            )
            .appFontScale(fontScale)
            .presentationDetents([.height(moveSheetHeight)])
            .presentationBackground(Color(.systemGroupedBackground))
        }
        .sheet(isPresented: $isShowingDialSettings) {
            NavigationStack {
                AZDialSettingsView(
                    tuning: dialTuningBinding,
                    style: dialStyleBinding
                )
                .toolbar {
                    // 閉じる（ほかのシートと同じ左上の下向きの山型。設定はその場で反映済み）
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            isShowingDialSettings = false
                        } label: {
                            Image(systemName: "chevron.down")
                                .imageScale(.large)
                                .symbolRenderingMode(.hierarchical)
                        }
                    }
                }
            }
            // AZDial設定はプリセットボタンの文字欠けを防ぐため「大」までで頭打ち
            .cappedAtLargeFontSize()
            .appFontScale(dialSettingsFontScale)
        }
        .onChange(of: selectedPackID) { _, _ in
            guard isShowingMoveSheet else { return }
            syncGroupSelection(useStoredPreference: false)
        }
    }

    // MARK: - 画面の部品（新旧の並べ方で共通に使う）

    /// 操作（今の並べ方。画面の一番上に置く）
    @ViewBuilder
    private var legacyActionsSection: some View {
        // 操作
        EditorSection(title: "actions") {
            GeometryReader { proxy in
                let buttonWidth = actionButtonWidth(for: proxy.size.width)
                if pack.classifyMode == .tag {
                    // タグ式はグループを見せないので、先頭/末尾追加・移動・消すを省いて1段にする
                    HStack(spacing: actionButtonSpacing) {
                        previousItemButton(width: buttonWidth)
                        nextItemButton(width: buttonWidth)
                        copyItemButton(width: buttonWidth)
                        deleteItemButton(width: buttonWidth)
                    }
                    .frame(width: proxy.size.width, alignment: .leading)
                } else {
                    VStack {
                        HStack(spacing: actionButtonSpacing) {
                            // 上・前へ
                            previousItemButton(width: buttonWidth)

                            // 先頭に追加
                            addHeadButton(width: buttonWidth)
                    
                            // 複製
                            copyItemButton(width: buttonWidth)
                    
                            // 削除
                            deleteItemButton(width: buttonWidth)
                        }
                        // 2段目
                        HStack(spacing: actionButtonSpacing) {
                            // 下・次へ
                            nextItemButton(width: buttonWidth)

                            // 末尾に追加
                            addTailButton(width: buttonWidth)

                            // 移動
                            moveItemButton(width: buttonWidth)

                            // 消す
                            resetItemButton(width: buttonWidth, title: "erase")
                        }
                    }
                    .frame(width: proxy.size.width, alignment: .leading)
                }
            }
            .frame(height: pack.classifyMode == .tag ? 44 : 100)
            // 固定枠ボタンの文字が欠けないよう「大」までで頭打ち
            .cappedAtLargeFontSize()
        }
    }

    @ViewBuilder
    private var nameSection: some View {
        // 名称
        EditorSection(title: "name") {
            PacklinMemoEditor(
                placeholder: "new.item",
                text: $item.name,
                isFocused: focusBinding(for: .name),
                maxLength: APP_MAX_NAME_INPUT_LEN,
                backgroundColor: COLOR_BACK_INPUT,
                cornerRadius: sectionCornerRadius,
                // 改行で次のアイテムを追加する（空のまま改行で終える）
                onReturn: continueWithNextItem,
                refocusRequest: nameRefocusRequest
            )
            if focusedField == .name {
                // 入力中の名前に合う、ほかのアイテムの名前
                let suggestions = ItemNameCatalog.matches(in: nameCatalog, for: item.name)
                if !suggestions.isEmpty {
                    ItemNameSuggestionRow(suggestions: suggestions,
                                          weightInKg: weightDisplayInKg,
                                          onSelect: applyNameSuggestion)
                }
                if displayMode == .beginner {
                    Text("item.name.returnHint")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .onChange(of: focusedField) { _, newValue in
            // 名前の欄に入るたびに候補を作り直す（ほかの画面で増えたアイテムも入れる）
            if newValue == .name {
                nameCatalog = ItemNameCatalog.build(context: modelContext, excluding: item.id)
            }
        }

    }

    @ViewBuilder
    private var quantitySection: some View {
        // 数量
        EditorSection {
            HStack(spacing: 8) {
                // 数量
                EditSectionTitle("quantity")
                // 新しい画面では、チェックは下の行の大きなボタンにする
                if !usesNewEditLayout {
                    quantityCheckButton
                }
                Spacer()
                // ダイアル設定はダイアル表示のときだけ出す
                if quantityUsesDial {
                    Button {
                        isShowingDialSettings = true
                    } label: {
                        Label("item.quantity.dialSettings", systemImage: "slider.horizontal.3")
                            .font(.caption.weight(.semibold))
                            .iconOnlyLabel(displayMode == .expert)
                    }
                    .buttonStyle(.borderless)
                }
                // ダイアル／ステッパの切り替え。ボタンには「切り替え先」を出す
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        quantityUsesDial.toggle()
                    }
                } label: {
                    Label(quantityUsesDial ? "item.quantity.mode.stepper" : "item.quantity.mode.dial",
                          systemImage: quantityUsesDial ? "plus.forwardslash.minus" : "dial.medium")
                        .font(.caption.weight(.semibold))
                        // 達人はアイコンだけにする（文字は VoiceOver には読まれる）
                        .iconOnlyLabel(displayMode == .expert)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            if usesNewEditLayout {
                checkStatusRow
            }
            // 新デザインはチェックの行の右端に置くので、旧デザインだけ用意数の列の上に出す
            ItemQuantityEditor(item: item, showsStockFillButton: !usesNewEditLayout)
                // 在庫・必要数を増減したときの手応え（ダイアルでは1目盛りごと）
                .sensoryFeedback(.selection, trigger: item.stock)
                .sensoryFeedback(.selection, trigger: item.need)
        }
        // ダイアル操作中は右スワイプで閉じないよう、数量欄でのドラッグを記録する
        // minimumDistance を 0 にするとタップまで奪い、ステッパ（UIKit）が反応しなくなるので 1 にする
        // （閉じるスワイプの判定は 30pt からなので、それより先にここが立つ）
        .simultaneousGesture(
            DragGesture(minimumDistance: 1)
                .onChanged { _ in
                    isDraggingInsideQuantitySection = true
                }
                .onEnded { _ in
                    isDraggingInsideQuantitySection = false
                }
        )

    }

    @ViewBuilder
    private var memoSection: some View {
        // メモ
        EditorSection(title: "memo") {
            PacklinMemoEditor(
                placeholder: nil,
                text: $item.memo,
                isFocused: focusBinding(for: .memo),
                maxLength: APP_MAX_MEMO_LEN,
                backgroundColor: COLOR_BACK_INPUT,
                cornerRadius: sectionCornerRadius
            )
        }
    }

    @ViewBuilder
    private func tagSection(scrollProxy: ScrollViewProxy) -> some View {
        // タグ（パック内のタグから複数選択。無ければ追加）
        // 見出しの右端の「編集」で、パックのタグを一覧で名前の変更・削除する
        EditorSection(title: "tags", helpText: "help.tags",
                      actionTitle: "tag.manage.button",
                      actionSystemImage: "square.and.pencil",
                      action: { isShowingTagManager = true }) {
            if showsTagEditor {
                ItemTagEditor(pack: pack, item: item, cornerRadius: sectionCornerRadius,
                              scrollAnchorID: tagScrollAnchorID,
                              tagManageEdits: tagManageEdits,
                              shownTags: $shownTags) { focused in
                    guard focused else { return }
                    // キーボードで検索結果が隠れないよう、入力欄からタグ一覧の2行目までをキーボードの上に出す
                    // （キーボードが出て表示領域が縮んでから動かす）
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(300))
                        withAnimation(.easeInOut(duration: 0.25)) {
                            scrollProxy.scrollTo(tagScrollAnchorID, anchor: .bottom)
                        }
                    }
                }
                .transition(.opacity)
            } else {
                // 出るまでの間は同じ形の枠だけ置いて、下の余白が跳ねないようにする
                RoundedRectangle(cornerRadius: sectionCornerRadius, style: .continuous)
                    .fill(COLOR_BACK_INPUT)
                    .frame(height: 120)
            }
        }
        .task {
            // 画面遷移のアニメーション（約0.35秒）が終わる頃にタグ一覧を作る
            guard !showsTagEditor else { return }
            try? await Task.sleep(for: .milliseconds(350))
            withAnimation(.easeOut(duration: 0.15)) {
                showsTagEditor = true
            }
        }
    }

    // MARK: - 新しい画面デザインの部品

    /// 操作（新デザイン V3.6。画面の最後に置く）
    /// グループ式もタグ式にそろえ、複製と削除を基本にする（先頭/末尾追加・消すは出さない）
    /// グループ式だけ、ほかのグループへ移す「移動」を複製の隣に足す
    /// 前へ・次へは画面下に固定したので外し、削除は押し間違えないよう右端に離して置く
    @ViewBuilder
    private var newActionsSection: some View {
        EditorSection(title: "actions") {
            GeometryReader { proxy in
                let buttonWidth = actionButtonWidth(for: proxy.size.width)
                HStack(spacing: actionButtonSpacing) {
                    copyItemButton(width: buttonWidth)
                    if pack.classifyMode != .tag {
                        moveItemButton(width: buttonWidth)
                    }
                    Spacer(minLength: 0)
                    deleteItemButton(width: buttonWidth)
                }
                .frame(width: proxy.size.width, alignment: .leading)
            }
            .frame(height: 44)
            // 固定枠ボタンの文字が欠けないよう「大」までで頭打ち
            .cappedAtLargeFontSize()
        }
    }

    /// チェックの大きなボタンと、在庫と必要数の関係（あと何個・充足など）
    private var checkStatusRow: some View {
        // 左右のボタンが並んで入らないときは、両方の文字を同じ大きさのまま一段ずつ縮める（欠けさせない・アイコンだけにしない）
        ShrinkToFitRow {
            HStack(spacing: 8) {
                Button {
                    toggleCheck()
                } label: {
                    // 今の状態を出す。押すとチェックが切り替わる
                    //  充足：◎ 充足／不足：○ 不足 あとN個／チェック済み：✔︎ チェック済み
                    Label {
                        Text(Self.tightKatakana(String(localized: checkStatusTitle)))
                            // 縮めるのは ShrinkToFitRow に任せ、ここでは縮めない・省略しない
                            .fixedSize()
                    } icon: {
                        Image(systemName: checkStatusSymbol)
                            // 未チェックの丸は、数量カプセルと同じ色（充足は青、不足はオレンジ）
                            .foregroundStyle(item.check ? Color.white
                                             : (item.isStockFilled ? QuantityCapsuleState.just : QuantityCapsuleState.under).foregroundStyle)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .font(.body.weight(.semibold))
                    .lineLimit(1)
                }
                // チェック済みは青で塗りつぶし、未チェックは枠だけにして、状態の違いをはっきりさせる
                .buttonStyle(CheckStateButtonStyle(isOn: item.check))
                .accessibilityAddTraits(item.check ? .isSelected : [])
                // 押したときの手応え（チェックを入れたときは少し強め）
                .sensoryFeedback(trigger: item.check) { _, checked in
                    checked ? .impact(weight: .medium) : .impact(weight: .light)
                }

                Spacer(minLength: 8)

                // 用意数を必要数にそろえる「充足にする」／0に戻す「不足にする」
                StockFillButton(item: item, font: .body.weight(.semibold))
            }
        }
    }

    private var checkStatusTitle: String.LocalizationValue {
        if item.check { return "item.edit.checked" }
        if item.isStockFilled { return "item.edit.unchecked.filled" }
        return "item.edit.unchecked.short \(max(item.need - item.stock, 0))"
    }

    private var checkStatusSymbol: String {
        if item.check { return "checkmark.circle.fill" }
        return item.isStockFilled ? "circle.circle" : "circle"
    }

    /// カタカナ（チェック など）の字間を詰める。全角のままでは小書きの ェ ッ の前後が空いて間延びするため
    static func tightKatakana(_ text: String) -> AttributedString {
        var attributed = AttributedString(text)
        var index = attributed.characters.startIndex
        while index < attributed.characters.endIndex {
            let next = attributed.characters.index(after: index)
            if attributed.characters[index].unicodeScalars.allSatisfy({ (0x30A0...0x30FF).contains($0.value) }) {
                attributed[index..<next].tracking = -1.5
            }
            index = next
        }
        return attributed
    }

    /// 画面下に固定する前へ・次へ。どのパックでも同じ場所に出す
    private var bottomNavigationBar: some View {
        HStack(spacing: 12) {
            Button {
                selectAdjacentItem(by: -1)
            } label: {
                Label("back", systemImage: "chevron.up")
                    .frame(maxWidth: .infinity)
            }
            .disabled(!canSelectPreviousItem)

            Button {
                selectAdjacentItem(by: 1)
            } label: {
                Label("next", systemImage: "chevron.down")
                    .frame(maxWidth: .infinity)
            }
            .disabled(!canSelectNextItem)
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .padding(.horizontal, contentHorizontalPadding)
        .padding(.vertical, 8)
        .background(.thinMaterial)
        // すりガラスの上端に細い線を引き、中身との境目を見せる
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color(.separator))
                .frame(height: 0.5)
        }
        // ボタンの文字が大きくなりすぎないよう「大」までで頭打ち
        .cappedAtLargeFontSize()
    }

    private var moveSheetHeight: CGFloat {
        switch fontScale {
        case .large:
            return 540
        case .xLarge:
            return 620
        default:
            return 440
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
    /// onAppear なしの onDisappear や二重 onDisappear で transactionDepth が
    /// 負方向に進むのを防ぐ。
    private func endUndoGroupingIfNeeded() {
        guard isUndoGroupingActive else { return }
        modelContext.undoManager?.groupingEnd()
        isUndoGroupingActive = false
    }

    /// アイテム追加し、そのアイテムを編集状態にする
    private func addItemEdit() {
        addItemEdit(at: insertionPosition)
    }

    /// 指定位置にアイテムを追加し、そのアイテムを編集状態にする
    private func addItemEdit(at position: InsertionPosition) {
        insertNewItem { items in
            switch position {
                case .head:
                    return 0
                case .tail:
                    return items.count
            }
        }
    }

    /// 改行で続けて追加する（名前の欄で改行したとき）
    /// 名前があれば、今のアイテムのすぐ下に新しいアイテムを入れて、名前の入力を続ける
    /// 空のまま改行したら追加を終える。続けて追加したばかりの空のアイテムなら消して、前のアイテムに戻る
    private func continueWithNextItem() {
        if item.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            finishContinuousAdd()
            return
        }
        guard pack.canAddItems() else {
            focusedField = nil
            return
        }
        let previousID = item.id
        // 編集するアイテムが替わるのは次の描画からなので、追加したアイテムは戻り値で受け取る
        guard let added = insertNewItem(at: { items in
            (items.firstIndex { $0.id == previousID } ?? (items.count - 1)) + 1
        }) else { return }
        continuousAdd = (addedID: added.id, previousID: previousID, initial: M3ItemContent(added))
        // 新しいアイテムの名前をそのまま入力できるようにする
        focusedField = .name
    }

    /// 続けて追加を終える
    private func finishContinuousAdd() {
        focusedField = nil
        defer { continuousAdd = nil }
        // 続けて追加したばかりで、作ったときから何も変えていないアイテムだけを消す
        // （名前のほか、メモ・個重量・用意数・必要数・チェック・タグのどれかを変えていたら残す）
        guard let continuousAdd, continuousAdd.addedID == item.id,
              M3ItemContent(item) == continuousAdd.initial,
              let previous = group.child.first(where: { $0.id == continuousAdd.previousID }) else { return }
        let emptyItem = item
        history.perform(context: modelContext) {
            onSelectItem(previous)
            emptyItem.delete()
        }
    }

    /// 名前の候補を選んだ：名前と一緒に個重量・必要数・タグも入れる
    private func applyNameSuggestion(_ suggestion: ItemNameSuggestion) {
        // 入力欄を通らないので、ここで1行にして入力できる文字数（50文字）までにする
        // （ほかのパックから取り込んだ長い名前や改行入りの名前でも、新しく入れる名前は上限を守る）
        item.name = suggestion.name.asNameInput
        if 0 < suggestion.weight {
            item.weight = suggestion.weight
        }
        if 0 < suggestion.need {
            item.need = suggestion.need
        }
        // タグは、このパックにあるものだけを足す（ほかのパックのタグを持ち込まない）
        // 既存のタグ追加と同じく sanitizedTags に通し、1アイテムのタグ数の上限・重複・文字数を守る
        let packTags = Set(pack.allTags)
        let addedTags = suggestion.tags.filter { packTags.contains($0) }
        let merged = M3Item.sanitizedTags(item.tags + addedTags)
        if merged != item.tags {
            item.tags = merged
        }
        // キーボードを閉じずに名前の欄のままにして、続けて入力（改行で次へ）できるようにする
        focusedField = .name
        nameRefocusRequest += 1
    }

    /// アイテムを追加し、そのアイテムを編集状態にする
    /// - insertionIndex: 今の並び（order 順）を受け取り、入れる位置を返す
    /// - Returns: 追加したアイテム（追加できなかったときは nil）
    @discardableResult
    private func insertNewItem(at insertionIndex: ([M3Item]) -> Int) -> M3Item? {
        // 直前のタグを引き継いでも、パック全体の件数上限を超えないようにする
        guard pack.canAddItems() else { return nil }
        var addedItem: M3Item?
        // 履歴サービスを利用して新規追加を1つのアクションとして記録する
        history.perform(context: modelContext) {
            let items = group.child.sorted { $0.order < $1.order }
            let insertionIndex = min(max(insertionIndex(items), 0), items.count)
            
            let newOrder = sparseOrderForInsertion(items: items, index: insertionIndex) {
                // order のみを整え、child 配列を並べ替えない
                normalizeSparseOrders(items)
            }
            // 新しいアイテム（続けて同じ分類のアイテムを入れやすいよう、直前のタグ選択を引き継ぐ）
            let newItem = M3Item(name: "",
                                 tags: item.tags,
                                 order: newOrder,
                                 parent: group)
            // DB追加
            modelContext.insert(newItem)
            addedItem = newItem
            // ReOrder 不要
            
            // 新しいアイテムを編集対象にする
            withAnimation {
                onSelectItem(newItem)
            }
        }
        // 追加したアイテムは名前から入れるので、名前の欄にフォーカスする（続けて追加・先頭/末尾に追加の共通）
        if addedItem != nil {
            focusedField = .name
        }
        return addedItem
    }
    
    /// 現在のアイテムを初期値にリセットする
    private func resetItemToInitialState() {
        // Undo grouping BEGIN
        modelContext.undoManager?.groupingBegin()
        defer {
            // Undo grouping END
            modelContext.undoManager?.groupingEnd()
        }
        // 初期値をセット
        item.name = ""
        item.memo = ""
        item.check = false
        item.stock = 0
        item.need = 1
        item.weight = 0
        item.tags = []
        // フォーカスを.nameへ
        //focusedField = .name
    }

    private func updateUndoRedo() {
        // === Fix 10 関連: hasChanges 連動を撤去 ===
        // 旧版は `um.canUndo && modelContext.hasChanges` で「保存待ちの変更が無ければ
        // Undo も無効」というつもりだった。しかし Fix 2 で Undo/Redo 後に
        // context.save() を呼ぶようにしたため、Redo 直後は hasChanges が false に
        // 戻り、canUndo も常に false になる不具合が出ていた。
        //
        // UndoStackManager.canUndo は UndoStackService.canUndo を委譲しており、
        // 履歴スタックの実状態を反映する唯一の真実源。これだけを参照する。
        // （PackListView/GroupListView は元から history.canUndo を直接見ているため
        //  この問題は発生していなかった）
        if let um = modelContext.undoManager {
            canUndo = um.canUndo
            canRedo = um.canRedo
        } else {
            canUndo = false
            canRedo = false
        }
    }
    /// order順のPackリストを返す
    private var sortedPacks: [M1Pack] {
        packs.sorted { $0.order < $1.order }
    }
    /// selectedPackIDのPackを返す
    private var selectedPack: M1Pack? {
        sortedPacks.first(where: { $0.id == selectedPackID })
    }

    private var selectedDestinationGroup: M2Group? {
        guard let pack = selectedPack else { return nil }
        return pack.child.sorted { $0.order < $1.order }
            .first(where: { $0.id == selectedGroupID })
    }

    /// 移動　シート
    private func prepareMoveSheet() {
        keepSourceItem = lastMoveKeepOriginal
        if let storedInsertPosition = MoveInsertPosition(rawValue: lastMoveInsertPositionRawValue) {
            moveInsertPosition = storedInsertPosition
        } else {
            moveInsertPosition = .end
        }

        if let storedPack = sortedPacks.first(where: { $0.id == lastMovePackID }) {
            selectedPackID = storedPack.id
        } else if sortedPacks.contains(where: { $0.id == pack.id }) {
            selectedPackID = pack.id
        } else if let firstPack = sortedPacks.first {
            selectedPackID = firstPack.id
        } else {
            selectedPackID = ""
        }

        syncGroupSelection(useStoredPreference: true)
    }

    private func syncGroupSelection(useStoredPreference: Bool) {
        guard let pack = selectedPack else {
            selectedGroupID = ""
            return
        }

        let groups = pack.child.sorted { $0.order < $1.order }

        if useStoredPreference,
           let storedGroup = groups.first(where: { $0.id == lastMoveGroupID }) {
            selectedGroupID = storedGroup.id
            return
        }

        if let currentSelection = groups.first(where: { $0.id == selectedGroupID }) {
            selectedGroupID = currentSelection.id
            return
        }

        if pack.id == group.parent?.id,
           let currentGroup = groups.first(where: { $0.id == group.id }) {
            selectedGroupID = currentGroup.id
            return
        }

        if let firstGroup = groups.first {
            selectedGroupID = firstGroup.id
        } else {
            selectedGroupID = ""
        }
    }

    private func handleMoveConfirmation() {
        guard let destinationGroup = selectedDestinationGroup else { return }

        performMoveOrCopy(to: destinationGroup, copy: keepSourceItem)
        lastMovePackID = selectedPackID
        lastMoveGroupID = destinationGroup.id
        lastMoveInsertPositionRawValue = moveInsertPosition.rawValue
        lastMoveKeepOriginal = keepSourceItem
        isShowingMoveSheet = false
        onDismiss()
    }
    /// 移動 or 複写を実行する
    private func performMoveOrCopy(to destinationGroup: M2Group, copy: Bool) {
        // 同一パック内の移動だけは総数が変わらない
        guard let destinationPack = destinationGroup.parent,
              (!copy && destinationPack.id == pack.id) || destinationPack.canAddItems() else { return }
        // Undo grouping BEGIN
        modelContext.undoManager?.groupingBegin()
        defer {
            // Undo grouping END
            modelContext.undoManager?.groupingEnd()
        }

        // 移動時も order のみを真実とするため、sourceGroup.child には触れない

        let destinationItems = destinationGroup.child.sorted { $0.order < $1.order }
        let insertIndex: Int
        switch moveInsertPosition {
        case .start:
            insertIndex = 0
        case .end:
            insertIndex = destinationItems.count
        }
        let clampedIndex = max(0, min(insertIndex, destinationItems.count))

        let newOrder = sparseOrderForInsertion(items: destinationItems, index: clampedIndex) {
            // child を再代入せずに order のみ補正する
            normalizeSparseOrders(destinationItems)
        }

        if copy {
            let newItem = M3Item(name: item.name,
                                 memo: item.memo,
                                 stock: item.stock,
                                 need: item.need,
                                 weight: item.weight,
                                 tags: item.tags,
                                 order: newOrder,
                                 parent: destinationGroup)
            modelContext.insert(newItem)
        } else {
            item.parent = destinationGroup
            item.order = newOrder
        }
    }

    /// 編集対象のアイテムを選択する（前へ、次へ）
    /// - Parameter offset: 移動量 (-1)1つ前へ　(+1)1つ次へ
    private func selectAdjacentItem(by offset: Int) {
        guard let target = adjacentItem(offset: offset) else { return }
        withAnimation {
            onSelectItem(target)
        }
    }
    /// 前後のアイテムを取得する
    /// - Parameter offset: 移動量 (-1)1つ前のアイテム　(+1)1つ次のアイテム
    private func adjacentItem(offset: Int) -> M3Item? {
        if let provider = adjacentItemProvider {
            return provider(item, offset)
        }

        guard offset != 0,
              let parent = item.parent else { return nil }

        let orderedItems = parent.child.sorted { lhs, rhs in
            if lhs.order != rhs.order {
                return lhs.order < rhs.order
            }
            return lhs.id < rhs.id
        }

        guard let currentIndex = orderedItems.firstIndex(where: { $0.id == item.id }) else {
            return nil
        }

        let destinationIndex = currentIndex + offset
        guard orderedItems.indices.contains(destinationIndex) else {
            return nil
        }

        return orderedItems[destinationIndex]
    }
    
    /// キーボードを隠す
    private func dismissKeyboard() {
        focusedField = nil
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    /// チェックを切り替える（設定に応じて在庫も連動させる）
    private func toggleCheck() {
        item.check.toggle()
        if item.check {
            if linkCheckWithStock {
                item.stock = item.need
            }
        } else {
            if linkCheckOffWithZero {
                item.stock = 0
            }
        }
    }

    private var quantityCheckButton: some View {
        Button {
            toggleCheck()
        } label: {
            Image(systemName:
                    item.check ? "checkmark.circle"
                    : item.need == 0 ? "circle.dashed"
                    : item.need <= item.stock ? "circle.circle"
                    : "circle")
                .imageScale(.large)
                .tint(item.need == 0 ? .secondary : .accentColor)
                .symbolRenderingMode(.hierarchical)
        }
        .buttonStyle(.borderless)
    }

    private var dialStyleBinding: Binding<DialStyle> {
        Binding(
            get: { DialStyle.builtin(id: dialStyleID) ?? .shape },
            set: { dialStyleID = $0.id }
        )
    }

    private var dialTuningBinding: Binding<AZDialInteractionTuning> {
        Binding(
            get: { PacklinDialSettings.loadTuning(from: dialTuningData) },
            set: { dialTuningData = PacklinDialSettings.encodeTuning($0) }
        )
    }

}

/// Popup用の簡易編集ビュー（数量のみ）
struct ItemQuickEditView: View {
    @Bindable var item: M3Item

    @Environment(\.modelContext) private var modelContext
    // 不揮発保存：チェックと在庫数を連動させる
    @AppStorage(AppStorageKey.linkCheckWithStock) private var linkCheckWithStock: Bool = DEF_linkCheckWithStock

    /// === Fix 7: Undo グループ開閉のバランス保証フラグ ===
    /// ポップアップ表示でも onAppear / onDisappear が常に 1:1 とは限らないため、
    /// フラグで begin/end の対応を保証する。詳細は ItemEditView.swift の
    /// `isUndoGroupingActive` のコメント参照。
    @State private var isUndoGroupingActive: Bool = false

    init(item: M3Item) {
        self._item = Bindable(item)
    }

    /// アイテム名称
    private var nameText: some View {
        item.name.placeholderText("new.item")
            .font(FONT_NAME)
            .foregroundStyle(item.name.isEmpty ? COLOR_NAME_EMPTY : COLOR_NAME)
            .multilineTextAlignment(.leading)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // 名称と、右上のボタン（用意数を必要数にそろえる「充足にする」／0に戻す「不足にする」）
            // 名称が1行で並べきれないほど長いときは、名称を優先してボタンをアイコン（◎ ○）だけにする
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 8) {
                    nameText
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 0)
                    StockFillButton(item: item, iconOnly: false)
                }
                HStack(alignment: .top, spacing: 8) {
                    nameText
                        .lineLimit(3)
                        .minimumScaleFactor(0.7)
                        .allowsTightening(true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    StockFillButton(item: item, iconOnly: true)
                }
            }
            .padding(.horizontal, 8)
            // メモ（あれば名称の下に表示のみ）
            if !item.memo.isEmpty {
                Text(item.memo)
                    .font(FONT_MEMO)
                    .foregroundStyle(COLOR_MEMO)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                    .padding(.horizontal, 8)
                    .padding(.top, -6)
            }
            // 数量 編集
            ItemQuantityEditor(item: item)
            // タグ（あれば数量の下に表示のみ。アイテム行のタグと同じ小さなカプセル）
            if !item.tags.isEmpty {
                AZFlowLayout(spacing: 4, rowSpacing: 4, alignment: .leading, packToFill: true) {
                    ForEach(item.tags, id: \.self) { tag in
                        Text(tag)
                            .font(.caption)
                            .foregroundStyle(COLOR_TAG_TEXT)
                            .lineLimit(1)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(COLOR_TAG.opacity(0.16)))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .cappedAtLargeFontSize()
            }
        }
        .padding(8)
        // ダイアル（最小幅80pt）が3列ゆったり収まる幅にする。最大460pt、最低300pt
        // 吹き出しの内側の余白（左右8pt）と画面端の余白（左右16pt）を引いて、画面からはみ出さないようにする
        .frame(width: max(300, min(UIScreen.main.bounds.width - 48, 460)))
        .onAppear {
            // === Fix 7: lifecycle 不均衡対策 ===
            // 二重 onAppear（ポップアップ再描画時など）でも 1 回だけ begin する
            beginUndoGroupingIfNeeded()
        }
        .onDisappear {
            // === Fix 7: lifecycle 不均衡対策 ===
            // チェックと在庫数を連動させる
            // 数が足りなくなったときだけチェックを外す。充足しただけでは自動でチェックしない（○ のまま、確かめてから ✔︎ を付けてもらう）
            if linkCheckWithStock, item.check, !(0 < item.need && item.need <= item.stock) {
                item.check = false
            }
            // begin したときだけ end する
            endUndoGroupingIfNeeded()
        }
    }

    /// === Fix 7: Undo グループの安全な開始 ===
    /// `isUndoGroupingActive` フラグで再入を防止する。
    private func beginUndoGroupingIfNeeded() {
        guard !isUndoGroupingActive else { return }
        modelContext.undoManager?.groupingBegin()
        isUndoGroupingActive = true
    }

    /// === Fix 7: Undo グループの安全な終了 ===
    /// `isUndoGroupingActive` が立っているときだけ end を呼ぶ。
    private func endUndoGroupingIfNeeded() {
        guard isUndoGroupingActive else { return }
        modelContext.undoManager?.groupingEnd()
        isUndoGroupingActive = false
    }
}

// 数量 編集
/// タグ式のアイテムシート（小さい状態）でも使うので private にしない
struct ItemQuantityEditor: View {
    @AppStorage(AppStorageKey.fontScale) private var fontScale: FontScale = .default
    @Bindable var item: M3Item
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @AppStorage(PacklinDialSettings.styleKey) private var dialStyleID = DialStyle.shape.id
    @AppStorage(PacklinDialSettings.tuningKey) private var dialTuningData = Data()
    /// ダイアルのみ／ステッパのみを切り替える（既定はステッパ）
    @AppStorage(AppStorageKey.itemQuantityUsesDial) private var usesDial = false
    /// 手元にある数の呼び方（在庫数／用意数／準備数／所持数）
    @AppStorage(AppStorageKey.stockTerm) private var stockTerm: StockTerm = .default
    /// ステッパ・ダイアルを出すか。画面遷移を速く始めるため、開いた直後は出さず、遷移が終わる頃に出す
    @State private var showsControls = false
    /// 用意数の列の上に「充足にする／不足にする」ボタンを出す（アイテム編集画面。吹き出しは名前の横に出すので出さない）
    private let showsStockFillButton: Bool

    init(item: M3Item, showsStockFillButton: Bool = false) {
        self._item = Bindable(item)
        self.showsStockFillButton = showsStockFillButton
    }

    private struct FieldConfig {
        let title: LocalizedStringKey
        let unit: LocalizedStringKey
        let maxValue: Int
        let step: Int       // AZDial のドラッグ1単位あたりの変化量
        let binding: Binding<Int>
    }

    private var fields: [FieldConfig] {
        [
            // 個重量
            FieldConfig(title: "weight.per.item", unit: "g",
                        maxValue: APP_MAX_WEIGHT_NUM, step: 1, binding: weightBinding),
            // 在庫数（呼び方は設定に合わせる）
            FieldConfig(title: stockTerm.countKey, unit: "pcs",
                        maxValue: APP_MAX_STOCK_NUM, step: 1, binding: stockBinding),
            // 必要数
            FieldConfig(title: "needed", unit: "pcs",
                        maxValue: APP_MAX_NEED_NUM, step: 1, binding: needBinding)
        ]
    }

    private var weightBinding: Binding<Int> {
        Binding(get: { item.weight }, set: { newValue in
            let value = max(0, newValue)
            if APP_MAX_WEIGHT_NUM < value {
                item.weight = APP_MAX_WEIGHT_NUM
            } else {
                item.weight = value
            }
        })
    }

    private var stockBinding: Binding<Int> {
        Binding(get: { item.stock }, set: { newValue in
            let value = max(0, newValue)
            if APP_MAX_STOCK_NUM < value {
                item.stock = APP_MAX_STOCK_NUM
            } else {
                item.stock = value
            }
            //連動しない item.check = (0 < item.stock && item.need <= item.stock)
        })
    }

    private var needBinding: Binding<Int> {
        Binding(get: { item.need }, set: { newValue in
            let value = max(0, newValue)
            if APP_MAX_NEED_NUM < value {
                item.need = APP_MAX_NEED_NUM
            } else {
                item.need = value
            }
            //連動しない item.check = (0 < item.stock && item.need <= item.stock)
        })
    }

    @State private var activeFieldIndex: Int? = nil

    private var usesCompactMetrics: Bool {
        horizontalSizeClass == .compact
    }

    private var valueHorizontalPadding: CGFloat {
        usesCompactMetrics ? 6 : 10
    }

    /// 用意数の列（fields の並び：個重量・用意数・必要数）
    private let stockFieldIndex = 1

    /// 用意数の列を囲む枠線の色
    /// 増減ボタンの青を沈ませないよう、下地は敷かずに線だけで囲む（ダークでは淡すぎて見えないので少し濃くする）
    private let stockColumnHighlight = Color(UIColor { traitCollection in
        traitCollection.userInterfaceStyle == .dark
            ? UIColor.systemBlue.withAlphaComponent(0.55)
            : UIColor.systemBlue.withAlphaComponent(0.35)
    })

    /// 数量の数字。この画面でいちばん触る所なので、一段大きく太くする
    private var numberFont: Font {
        usesCompactMetrics ? .title2.weight(.semibold) : .title.weight(.semibold)
    }

    private var dialStyle: DialStyle {
        DialStyle.builtin(id: dialStyleID) ?? .shape
    }

    private var dialTuning: AZDialInteractionTuning {
        PacklinDialSettings.loadTuning(from: dialTuningData)
    }

    var body: some View {
        // 個重量・在庫数・必要数を均等幅の3列に並べ、各列は 見出し → 入力欄 → ダイアル の縦積みにする
        // Grid の行で揃えるので、見出しが2行に折り返す言語でも入力欄とダイアルの高さが列間で揃う
        Grid(horizontalSpacing: 8, verticalSpacing: 6) {
            // 用意数の列の上：「充足にする／不足にする」（列の幅に入らなければアイコンだけにする）
            if showsStockFillButton {
                GridRow {
                    ForEach(Array(fields.indices), id: \.self) { index in
                        if index == stockFieldIndex {
                            ViewThatFits(in: .horizontal) {
                                StockFillButton(item: item, iconOnly: false)
                                StockFillButton(item: item, iconOnly: true)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.bottom, 4)
                        } else {
                            Color.clear
                                .frame(maxWidth: .infinity, maxHeight: 0)
                        }
                    }
                }
            }
            // 見出し（個重量・在庫数・必要数 / Weight per item など）
            // 「大」までで頭打ちにし、長い名前（英語の "Weight per item"）は2行で折り返して欠落を防ぐ
            GridRow(alignment: .bottom) {
                ForEach(Array(fields.enumerated()), id: \.offset) { index, field in
                    let isStock = index == stockFieldIndex
                    Text(field.title)
                        // 用意数の見出しは青の太字にして、囲みと合わせて目立たせる
                        .font((usesCompactMetrics ? Font.caption2 : Font.caption).weight(isStock ? .semibold : .regular))
                        .foregroundStyle(isStock ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                        .allowsTightening(true)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .cappedAtLargeFontSize()
                        .markStockColumn(index == stockFieldIndex)
                }
            }

            // 入力欄。タップでテンキーシートを開く（数値はユーザー設定の文字サイズそのまま）
            GridRow {
                ForEach(Array(fields.enumerated()), id: \.offset) { index, field in
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Button {
                            // テンキーはクレメモと同じく画面下へ即座に出す（下からせり上がるアニメーションなし）
                            var transaction = Transaction()
                            transaction.disablesAnimations = true
                            withTransaction(transaction) {
                                activeFieldIndex = index
                            }
                        } label: {
                            Text("\(field.binding.wrappedValue)")
                                .font(numberFont)
                                .monospacedDigit()
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                                .allowsTightening(true)
                                .multilineTextAlignment(.trailing)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                                .padding(.vertical, 6)
                                .padding(.horizontal, valueHorizontalPadding)
                                .background(COLOR_BACK_INPUT)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                // 細い縁取りで、白い欄の輪郭をはっきりさせる
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
                                )
                                // テンキーで入力中の欄は青い枠で囲む
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(Color.accentColor,
                                                      lineWidth: activeFieldIndex == index ? EditStyle.focusBorderWidth : 0)
                                )
                                // ほんの少し浮かせる
                                .shadow(color: .black.opacity(0.06), radius: 3, y: 1)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.primary)
                        // 単位（「大」までで頭打ち）
                        Text(field.unit)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .fixedSize()
                            .cappedAtLargeFontSize()
                    }
                    .frame(maxWidth: .infinity)
                    .markStockColumn(index == stockFieldIndex)
                }
            }

            // 入力欄の下に、ダイアルのみ／ステッパのみのどちらかを列幅いっぱいで置く
            GridRow {
                ForEach(Array(fields.enumerated()), id: \.offset) { index, field in
                    if !showsControls {
                        // 出るまでの間は同じ高さだけ空けて、下の欄が跳ねないようにする
                        Color.clear
                            .frame(maxWidth: .infinity)
                            .frame(height: usesDial ? 44 : 32)
                            .markStockColumn(index == stockFieldIndex)
                    } else if usesDial {
                        GeometryReader { geo in
                            AZDialView(
                                value: field.binding,
                                min: 0,
                                max: field.maxValue,
                                step: field.step,
                                stepperStep: 0,
                                style: dialStyle,
                                dialWidth: geo.size.width,
                                tuning: dialTuning
                            )
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, maxHeight: 44)
                        .markStockColumn(index == stockFieldIndex)
                    } else {
                        // 増減は丸い淡色のボタン（長押しで連続して増減する）
                        QuantityStepButtons(title: field.title,
                                            unit: field.unit,
                                            value: field.binding,
                                            range: 0...field.maxValue,
                                            step: field.step)
                            .frame(maxWidth: .infinity)
                            .markStockColumn(index == stockFieldIndex)
                    }
                }
            }
        }
        // 用意数の列（見出し・入力欄・増減ボタン）だけを、淡い青の枠線で囲んで僅かに目立たせる
        // （いちばん触る欄なので。列は Grid の3行にまたがるので、各セルの位置を集めて1枚の下地にする）
        .backgroundPreferenceValue(StockColumnBoundsKey.self) { anchors in
            GeometryReader { geo in
                if let first = anchors.first {
                    let rect = anchors.dropFirst().reduce(geo[first]) { $0.union(geo[$1]) }
                        .insetBy(dx: -4, dy: -5)
                    let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
                    shape
                        // 上だけ淡く青を差し、下（増減ボタンのあたり）は透かしてボタンを沈ませない
                        .fill(LinearGradient(colors: [stockColumnHighlight.opacity(0.22), .clear],
                                             startPoint: .top, endPoint: .center))
                        // 枠線も上を濃く、下へ向かって淡くする
                        .overlay(
                            shape.strokeBorder(LinearGradient(colors: [stockColumnHighlight,
                                                                       stockColumnHighlight.opacity(0.35)],
                                                              startPoint: .top, endPoint: .bottom),
                                               lineWidth: 1.2)
                        )
                        // 少しだけ浮かせる
                        .shadow(color: stockColumnHighlight.opacity(0.35), radius: 6, y: 2)
                        .frame(width: rect.width, height: rect.height)
                        .offset(x: rect.minX, y: rect.minY)
                }
            }
        }
        .padding(8)
        .task {
            // 画面遷移のアニメーション（約0.35秒）が終わる頃にステッパ・ダイアルを作る
            guard !showsControls else { return }
            try? await Task.sleep(for: .milliseconds(350))
            withAnimation(.easeOut(duration: 0.15)) {
                showsControls = true
            }
        }
        // クレメモの金額テンキー（簡易電卓付き）を流用。背面を薄く暗くして画面下部に固定表示する
        .fullScreenCover(isPresented: Binding(
            get: { activeFieldIndex != nil },
            set: { shown in if !shown { closeKeypad() } }
        )) {
            if let idx = activeFieldIndex {
                let field = fields[idx]
                NumericKeypadOverlay(
                    title: field.title,
                    unit: field.unit,
                    placeholder: field.binding.wrappedValue,
                    maxValue: field.maxValue,
                    onCancel: closeKeypad
                ) { newValue in
                    field.binding.wrappedValue = newValue
                    closeKeypad()
                }
                .appFontScale(fontScale)
                .presentationBackground(.clear)
            }
        }
    }

    /// テンキーを閉じる（出すときと同じくアニメーションなし）
    private func closeKeypad() {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            activeFieldIndex = nil
        }
    }
}

/// アイテム移動 設定シート
struct ItemMoveSheetView: View {
    let packs: [M1Pack]
    let itemName: String
    let fontScale: FontScale
    @Binding var selectedPackID: String
    @Binding var selectedGroupID: String
    @Binding var keepOriginal: Bool
    @Binding var insertPosition: ItemEditView.MoveInsertPosition
    let disableConfirm: Bool
    let onConfirm: () -> Void
    let onCancel: () -> Void

    private var sortedPacks: [M1Pack] {
        packs.sorted { $0.order < $1.order }
    }

    private var selectedPack: M1Pack? {
        sortedPacks.first(where: { $0.id == selectedPackID })
    }

    private var availableGroups: [M2Group] {
        guard let pack = selectedPack else { return [] }
        return pack.child.sorted { $0.order < $1.order }
    }

    private var titleText: Text {
        itemName.isEmpty ? Text("new.item") : Text(verbatim: itemName)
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
                // 移動先
                Section("to") {
                    // 移動先のPack
                    Picker(selection: $selectedPackID) {
                        ForEach(sortedPacks, id: \.id) { pack in
                            pack.name.truncTail(20)
                                .placeholderText("new.pack")
                                .tag(pack.id)
                        }
                    } label: {
                        Label("", systemImage: "case")
                            .foregroundStyle(.secondary) // ← ここで色を変更
                    }
                    .pickerStyle(.menu)  // メニュー型

                    
                    // 移動先のGroup
                    Picker(selection: $selectedGroupID) {
                        ForEach(availableGroups, id: \.id) { group in
                            group.name.truncTail(20)
                                .placeholderText("new.group")
                                .tag(group.id)
                        }
                    } label: {
                        Label("", systemImage: "square")
                            .foregroundStyle(.secondary) // ← ここで色を変更
                    }
                    .pickerStyle(.menu)  // メニュー型
                    .disabled(availableGroups.isEmpty)

                    // 移動先は先頭か末尾か
                    Picker("insert.position", selection: $insertPosition) {
                        ForEach(ItemEditView.MoveInsertPosition.allCases) { position in
                            Text(position.titleKey)
                                .tag(position)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                // 移動元
                Section("from") {
                    // コピーを作成する
                    Toggle("make.copy", isOn: $keepOriginal)
                }
            }
            // スクロール位置表示は全画面で出さない
            .scrollIndicators(.hidden)
            .scrollContentBackground(.hidden)
            .background(Color(.systemGroupedBackground))
            //.listSectionSpacing(.compact)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        // 閉じる
                        //dismiss()
                        onCancel()
                    } label: {
                        Image(systemName: "chevron.down")
                            .imageScale(.large)
                            .symbolRenderingMode(.hierarchical)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    // 移動 or 複写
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

private struct EditorSection<Content: View>: View {
    @AppStorage(AppStorageKey.fontScale) private var fontScale: FontScale = .default
    private let title: LocalizedStringKey?
    /// 指定するとタイトルの右に (?) を置き、押すとこの説明をシートで出す
    private let helpText: LocalizedStringKey?
    /// 指定するとタイトル行の右端にボタンを置く（タグの「編集」など）
    private let actionTitle: LocalizedStringKey?
    /// 右寄せボタンの先頭に付けるアイコン（SF Symbols 名）
    private let actionSystemImage: String?
    private let action: (() -> Void)?
    private let content: Content
    @State private var showHelp = false

    init(title: LocalizedStringKey? = nil,
         helpText: LocalizedStringKey? = nil,
         actionTitle: LocalizedStringKey? = nil,
         actionSystemImage: String? = nil,
         action: (() -> Void)? = nil,
         @ViewBuilder content: () -> Content) {
        self.title = title
        self.helpText = helpText
        self.actionTitle = actionTitle
        self.actionSystemImage = actionSystemImage
        self.action = action
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let title {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    EditSectionTitle(title)
                    if helpText != nil {
                        HelpQuestionButton(accessibilityLabel: title) {
                            showHelp = true
                        }
                    }
                    if let actionTitle, let action {
                        Spacer(minLength: 8)
                        Button(action: action) {
                            if let actionSystemImage {
                                // Label だとアイコンと文字の間が広いので、HStack で詰める
                                HStack(spacing: 2) {
                                    Image(systemName: actionSystemImage)
                                    Text(actionTitle)
                                }
                            } else {
                                Text(actionTitle)
                            }
                        }
                            .font(.footnote)
                            .buttonStyle(.borderless)
                    }
                }
            }
            content
        }
        .helpTextSheet(isPresented: $showHelp,
                       text: helpText ?? "",
                       fontScale: fontScale)
    }
}

private extension View {
    /// isOn のときラベルをアイコンだけにする
    @ViewBuilder
    func iconOnlyLabel(_ isOn: Bool) -> some View {
        if isOn {
            labelStyle(.iconOnly)
        } else {
            self
        }
    }
}

/// チェックの切り替えボタン（アイテム編集）
/// チェック済み：青で塗りつぶし、白い文字　未チェック：枠だけ、灰色の文字
private struct CheckStateButtonStyle: ButtonStyle {
    let isOn: Bool
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        configuration.label
            .foregroundStyle(isOn ? Color.white : Color.secondary)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(shape.fill(isOn ? Color.accentColor : Color.clear))
            .overlay(shape.strokeBorder(isOn ? Color.clear : Color(.separator), lineWidth: 1))
            .contentShape(shape)
            .opacity(configuration.isPressed ? 0.6 : (isEnabled ? 1 : 0.4))
            .animation(.easeOut(duration: 0.15), value: isOn)
    }
}

/// 数量の増減ボタン（− と ＋ の丸い淡色ボタン）
/// 押すと1つ増減し、押したままにすると早めに（約0.3秒で）続けて増減を始め、だんだん速くなる
/// （標準の長押し連続は始まるまでが長いので、自前で数える）
/// 端の値では押せなくする
private struct QuantityStepButtons: View {
    /// 何の数か（個重量・在庫数・必要数）。見出しは別の要素なので、VoiceOver にはこちらで名前を渡す
    let title: LocalizedStringKey
    /// 単位（g・個）。VoiceOver で数のあとに読ませる
    let unit: LocalizedStringKey
    @Binding var value: Int
    let range: ClosedRange<Int>
    let step: Int

    @ScaledMetric(relativeTo: .body) private var diameter: CGFloat = 32
    @State private var repeatTask: Task<Void, Never>?

    /// 押したままにしてから、続けて増減を始めるまでの時間
    private let repeatDelay: Duration = .milliseconds(300)

    /// 丸の下地。ダークでは淡すぎて見えないので濃くする
    private let circleFill = Color(UIColor { traitCollection in
        traitCollection.userInterfaceStyle == .dark
            ? UIColor.systemBlue.withAlphaComponent(0.32)
            : UIColor.systemBlue.withAlphaComponent(0.12)
    })
    /// 丸の上側（少し明るく濃くして、ふくらみを出す）
    private let circleFillTop = Color(UIColor { traitCollection in
        traitCollection.userInterfaceStyle == .dark
            ? UIColor.systemBlue.withAlphaComponent(0.42)
            : UIColor.systemBlue.withAlphaComponent(0.20)
    })

    var body: some View {
        HStack(spacing: 12) {
            stepButton(systemImage: "minus",
                       isEnabled: range.lowerBound < value,
                       action: decrement)
            stepButton(systemImage: "plus",
                       isEnabled: value < range.upperBound,
                       action: increment)
        }
        // VoiceOver では標準のステッパと同じく、上下スワイプで増減する1つの部品として読ませる
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(verbatim: "\(value) ") + Text(unit))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: increment()
            case .decrement: decrement()
            @unknown default: break
            }
        }
        .onDisappear { stopRepeat() }
    }

    private func increment() {
        value = min(range.upperBound, value + step)
    }

    private func decrement() {
        value = max(range.lowerBound, value - step)
    }

    private func stepButton(systemImage: String,
                            isEnabled: Bool,
                            action: @escaping () -> Void) -> some View {
        Image(systemName: systemImage)
            .font(.body.weight(.semibold))
            .foregroundStyle(isEnabled ? Color.accentColor : Color.secondary)
            .frame(width: diameter, height: diameter)
            // 上から下へ淡くなる丸に、上の縁だけ白い光を入れて、ふっくらした押しボタンに見せる
            .background(
                Circle()
                    .fill(LinearGradient(colors: [circleFillTop, circleFill],
                                         startPoint: .top, endPoint: .bottom))
                    .overlay(
                        Circle()
                            .strokeBorder(LinearGradient(colors: [.white.opacity(0.55), .white.opacity(0)],
                                                         startPoint: .top, endPoint: .center),
                                          lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(isEnabled ? 0.10 : 0), radius: 2, y: 1)
            )
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(Circle())
            // 軽く押して離したら1つだけ増減する
            .onTapGesture {
                guard isEnabled else { return }
                action()
            }
            // 押したままなら、少し待ってから続けて増減する（離すか指がずれたら止める）
            .onLongPressGesture(minimumDuration: 0.3, maximumDistance: 30) {
                // 続けて増減は onPressingChanged 側で行う
            } onPressingChanged: { pressing in
                if pressing {
                    guard isEnabled else { return }
                    startRepeat(action)
                } else {
                    stopRepeat()
                }
            }
    }

    private func startRepeat(_ action: @escaping () -> Void) {
        stopRepeat()
        repeatTask = Task { @MainActor in
            try? await Task.sleep(for: repeatDelay)
            var count = 0
            while !Task.isCancelled {
                action()
                count += 1
                // 最初はゆっくり、続けるほど速くする
                let interval: Duration = count < 5 ? .milliseconds(120)
                    : count < 15 ? .milliseconds(70)
                    : .milliseconds(40)
                try? await Task.sleep(for: interval)
            }
        }
    }

    private func stopRepeat() {
        repeatTask?.cancel()
        repeatTask = nil
    }
}

/// 数量の吹き出しの右上のボタン
/// 用意数が必要数に足りなければ「◎ 充足」：押すと用意数を必要数にそろえる
/// 届いていれば「○ 不足」：押すと用意数を0にする
/// （アイコンはアイテム行の ◎（そろった）○（足りない）と同じ。押した後になる状態を出す）
private struct StockFillButton: View {
    @Bindable var item: M3Item
    /// アイコン（◎ ○）だけにする（名称が長いとき）。文字は VoiceOver には読まれる
    var iconOnly = false
    /// 文字の大きさ（アイテム編集では隣のチェックのボタンにそろえる）
    var font: Font = .subheadline.weight(.semibold)

    /// そろえた回数・0にした回数（手応えを返すため）
    @State private var fillCount = 0
    @State private var clearCount = 0

    private var isFilled: Bool { item.isStockFilled }
    /// ボタンの色は、押した後になる状態の数量カプセルと同じにする（充足は青、不足はオレンジ）
    private var colorState: QuantityCapsuleState { isFilled ? .under : .just }

    var body: some View {
        Button {
            withAnimation(.snappy(duration: 0.2)) {
                if isFilled {
                    item.clearStock()
                    clearCount += 1
                } else {
                    item.fillStockToNeed()
                    fillCount += 1
                }
            }
        } label: {
            Label(isFilled ? "quantity.empty" : "quantity.fill",
                  systemImage: isFilled ? "circle" : "circle.circle")
                .iconOnlyLabel(iconOnly)
                .font(font)
                .foregroundStyle(colorState.foregroundStyle)
                .contentTransition(.symbolEffect(.replace))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, iconOnly ? 8 : 12)
                .padding(.vertical, 7)
                .background(
                    Capsule(style: .continuous)
                        .fill(colorState.backgroundStyle(defaultColor: .clear))
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        // 必要数0で用意数も0のときは、どちらにしても変わらないので押せなくする
        .disabled(isFilled && item.stock == 0)
        .opacity(isFilled && item.stock == 0 ? 0.4 : 1)
        .sensoryFeedback(.success, trigger: fillCount)
        .sensoryFeedback(.impact(weight: .light), trigger: clearCount)
        .accessibilityHint(Text(isFilled ? "quantity.empty.hint" : "quantity.fill.hint"))
        .cappedAtLargeFontSize()
    }
}

/// 用意数の列のセルの位置を集める（ItemQuantityEditor で列全体に下地を敷くため）
private struct StockColumnBoundsKey: PreferenceKey {
    static var defaultValue: [Anchor<CGRect>] = []
    static func reduce(value: inout [Anchor<CGRect>], nextValue: () -> [Anchor<CGRect>]) {
        value.append(contentsOf: nextValue())
    }
}

private extension View {
    /// 用意数の列のセルなら、位置を StockColumnBoundsKey に出す
    func markStockColumn(_ isStock: Bool) -> some View {
        anchorPreference(key: StockColumnBoundsKey.self, value: .bounds) { isStock ? [$0] : [] }
    }
}
