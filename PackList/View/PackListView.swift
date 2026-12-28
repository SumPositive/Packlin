//  パック一覧画面
//  パック表示、末尾追加、設定、Undo/Redo、編集シートをまとめる
//

import SwiftUI
import SwiftData
import UIKit


// 閲覧中は親画面の設定シートの表示状態だけを共有する
extension EnvironmentValues {
    @Entry var cloudSettingsPresented: Binding<Bool>? = nil
}

struct PackListView: View {
    @Environment(\.cloudSettingsPresented) private var cloudSettingsPresented
    // 閲覧用のコピーから端末設定や公開操作へ進ませない
    var isCloudPreview = false

    @Environment(\.packlinPalette) private var palette
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var history: UndoStackService
    @EnvironmentObject private var navigationStore: NavigationStore

    @AppStorage(AppStorageKey.insertionPosition) private var insertionPosition: InsertionPosition = .default
    @AppStorage(AppStorageKey.appearanceMode) private var appearanceMode: AppearanceMode = .default
    @AppStorage(AppStorageKey.fontScale) private var fontScale: FontScale = .default

    @State private var editingPack: M1Pack?
    @State private var popupAnchor: CGPoint?
    @State private var isShowSetting: Bool = false
    @State private var showExternalAI = false
    @State private var isShowingPackAddPopover = false
    // 合成前の選択は専用シート内だけで管理する
    @State private var isCombiningPacks = false
    // 合成シートが閉じた後に開くパック
    @State private var combinedPackID: M1Pack.ID?
    // 追加メニューを閉じても利用プランの案内は一覧側で表示し続ける
    @State private var isShowingUsagePlan = false
    @State private var isShowPublicGallery = false
    @State private var scrollTargetPackID: M1Pack.ID?
    @State private var scrollTargetPackAnchor: UnitPoint = .bottom

    @Query(sort: [SortDescriptor(\M1Pack.order)]) private var sortedPacks: [M1Pack]

    private let rowHeight: CGFloat = 44
    private var headerHeight: CGFloat {
        appHeaderHeight(fontScale, hasBreadcrumb: false)
    }
    // 編集シート表示中はナビバーボタンを非活性にするためのフラグ
    private var isShowingEditSheet: Bool { editingPack != nil }
    // シート表示時は自動モードも現在の外観へ解決して渡し、切り替え反映の遅れを避ける
    private var settingSheetColorScheme: ColorScheme? {
        appearanceMode.colorScheme ?? colorScheme
    }

    var body: some View {
        ZStack {
            ScrollViewReader { scrollProxy in
                List {
                    Section {
                        ForEach(sortedPacks, id: \.id) { pack in
                            VStack(spacing: 0) {
                            ZStack {
                                PackRowView(pack: pack) { selected, point in
                                    // Pack行のタップ位置はシートでは使用しないが、今後の拡張に備えて保持
                                    guard !isCloudPreview else { return }
                                    editingPack = selected
                                    popupAnchor = point
                                }
                                .disabled(isCloudPreview)

                                GeometryReader { geo in
                                    // 閲覧中は行全体をパックの中身を開くボタンにする
                                    let editWidth = isCloudPreview ? 0 : geo.size.width / 3.0
                                    let navigationLinkWidth = max(0, geo.size.width - editWidth - 4)
                                    HStack(spacing: 0) {
                                        if !isCloudPreview {
                                            Button {
                                                editingPack = pack
                                                popupAnchor = CGPoint(
                                                    x: geo.frame(in: .global).minX + geo.size.width / 6.0,
                                                    y: geo.frame(in: .global).minY
                                                )
                                            } label: {
                                                Color.clear
                                                    .contentShape(Rectangle())
                                            }
                                            .buttonStyle(.plain)
                                            .frame(width: editWidth)
                                        }

                                        NavigationLink(value: AppDestination.groupList(packID: pack.id)) {
                                            Color.clear
                                                .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .frame(width: navigationLinkWidth)
                                        // スクショ撮影用: 先頭パックの識別子（UIテストは座標タップで補完する）
                                        .accessibilityIdentifier(pack.id == sortedPacks.first?.id ? "packRow_first_open" : "")
                                    }
                                }
                            }
                            }
                            .id(pack.id)
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                            .listRowBackground(Rectangle().fill(palette.rowStyle))
                        }
                        .onMove(perform: isCloudPreview ? nil : movePack)

                        if !isCloudPreview {
                            AppendAtEndRowView(systemImage: "case",
                                               usesPackAddIcon: true) {
                                addPackAtEndAndEdit()
                            }
                            // 購入確認中も既存パックの閲覧と編集は続けられる
                            .disabled(UsagePlanStore.shared.isChecking)
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                            .listRowBackground(Color.clear)
                            // 高さは AppendAtEndRowView 内側の padding(.vertical, 8) で自動調整される
                            .environment(\.defaultMinListRowHeight, 0)
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(palette.usesSystemColors ? .automatic : .hidden)
                .background(palette.usesSystemColors ? Color.clear : palette.canvas)
                // List の規定最小行高さを 0 にして、AppendAtEndRowView が
                // 自然サイズ（コンテンツ + 上下8pt）で収まるようにする。
                // パック行自体は PackRowView 内の minHeight で最低高さを確保している
                .environment(\.defaultMinListRowHeight, 0)
                // スクロール位置表示は全画面で出さない
                .scrollIndicators(.hidden)
                .listRowSeparator(.hidden)
                // 行の区切りはセルのグラデーションで見せる
                .padding(.horizontal, 0)
                .onChange(of: scrollTargetPackID) { _, _ in
                    scrollToNewPackIfReady(scrollProxy)
                }
                .onChange(of: sortedPacks.map(\.id)) { _, _ in
                    scrollToNewPackIfReady(scrollProxy)
                }
                .onChange(of: navigationStore.packListScrollTargetID) { _, packID in
                    applyExternalScrollTarget(packID)
                }
                .onAppear {
                    // コールドスタートで先に届いた表示要求も取りこぼさない
                    applyExternalScrollTarget(navigationStore.packListScrollTargetID)
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) { // 広告帯の下に操作ヘッダーを固定する
                HStack(spacing: 0) {
                    // 設定ボタン
                    Button {
                        // 閲覧中は実データを管理する親画面から設定を開く
                        if isCloudPreview {
                            cloudSettingsPresented?.wrappedValue = true
                            return
                        }
                        GALogger.log(.feature_use(name: "settings", source: "pack_list_header", detail: "open"))
                        popupAnchor = nil // 中央
                        isShowSetting = true
                    } label: {
                        Image(systemName: "gearshape")
                            .imageScale(.large)
                            .symbolRenderingMode(.hierarchical)
                            .symbolEffect(.rotate.byLayer, options: .repeat(.periodic(delay: 3.0))) // 回転
                    }
                    .buttonStyle(.borderless)
                    .disabled(isShowingEditSheet || (isCloudPreview && cloudSettingsPresented == nil))
                    .accessibilityLabel(Text("open.settings"))
                    .frame(width: 44)

                    // Undoボタン
                    Button {
                        // 履歴サービスへ委譲して巻き戻す
                        GALogger.log(.operation(name: "undo", target: "history", source: "pack_list_header", detail: nil, count: nil))
                        history.undo(context: modelContext)
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                            .imageScale(.small)
                            .symbolRenderingMode(.hierarchical) // 奥行きや立体感のある見た目になる
                    }
                    .buttonStyle(.borderless)
                    .disabled(!history.canUndo || isShowingEditSheet)
                    .accessibilityLabel(Text("undo.last.change"))
                    .frame(maxWidth: 44)

                    Spacer(minLength: 0)

                    // 購入確認後に目印とVoiceOverの案内を同じ条件で切り替える
                    let showsSearchPremiumIcon = !UsagePlanStore.shared.isChecking && UsagePlanStore.shared.plan != .plus
                    NavigationLink(value: AppDestination.packSearch) {
                        Image(systemName: "magnifyingglass")
                            .overlay(alignment: .bottomTrailing) {
                                if showsSearchPremiumIcon {
                                    Image(systemName: PremiumBadge.symbolName)
                                        .font(.system(size: 9))
                                        .offset(x: 6, y: 2)
                                }
                            }
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .disabled(isShowingEditSheet)
                    .accessibilityLabel(showsSearchPremiumIcon ? Text("search.allPacks.premium") : Text("search.allPacks"))
                    .accessibilityIdentifier("packSearch_button")

                    ScreenHeaderTitle(title: "app.title")
                    ScreenHelpButton(page: .packs)

                    Spacer(minLength: 0)

                    // Redoボタン
                    Button {
                        // 履歴サービスを用いて直前の変更にやり直す
                        GALogger.log(.operation(name: "redo", target: "history", source: "pack_list_header", detail: nil, count: nil))
                        history.redo(context: modelContext)
                    } label: {
                        Image(systemName: "arrow.uturn.forward")
                            .imageScale(.small)
                            .symbolRenderingMode(.hierarchical) // 奥行きや立体感のある見た目になる
                    }
                    .buttonStyle(.borderless)
                    .disabled(!history.canRedo || isShowingEditSheet)
                    .accessibilityLabel(Text("redo.undone.change"))
                    .frame(maxWidth: 44)

                    // 新しいパック追加
                    Button {
                        // 標準Menuは文字サイズ対応しにくいため、独自popoverで選択肢を表示する
                        isShowingPackAddPopover = true
                    } label: {
                        // パック追加はカバン＋プラスの合成アイコンにする（末尾に追加と共通）
                        PackAddIcon()
                    }
                    .buttonStyle(.borderless)
                    .disabled(isShowingEditSheet || isCloudPreview || UsagePlanStore.shared.isChecking)
                    // スクショ撮影用: パック追加ポップオーバーを開くボタン
                    .accessibilityIdentifier("packAdd_button")
                    .popover(
                        isPresented: $isShowingPackAddPopover,
                        attachmentAnchor: .point(.bottom),
                        arrowEdge: .top
                    ) {
                        PackAddPopoverView(
                            fontScale: fontScale,
                            onExternalAI: {
                                isShowingPackAddPopover = false
                                showExternalAI = true
                            },
                            onManual: {
                                isShowingPackAddPopover = false
                                // これまで通り自分で項目を入力して作成するパターン
                                addPack()
                            },
                            onCombine: {
                                isShowingPackAddPopover = false
                                isCombiningPacks = true
                            },
                            onPublicGallery: {
                                isShowingPackAddPopover = false
                                // 公開パックの一覧・検索から取り込むフローへ誘導
                                GALogger.log(.feature_use(name: "public_pack", source: "pack_list_add_popover", detail: "open_gallery"))
                                isShowPublicGallery = true
                            }
                        )
                        .presentationCompactAdaptation(.popover)
                    }
                    .accessibilityLabel(Text("add.new.pack"))
                    .frame(width: 44)
                }
                // iPadのマルチウィンドウで左上のシステムアイコンに隠れないよう、ヘッダー全体を右へずらす
                .padding(.leading, ipadWindowControlInset())
                .tint(palette.headerTint)
                .frame(height: headerHeight)
                .padding(.horizontal, 8)
                // ライトの操作帯を選択中の配色に揃える
                .background(palette.headerStyle)
                // タイトル・パンくずを「大」までで頭打ち
                .cappedAtLargeFontSize()
            }
        }
        .sheet(isPresented: $isCombiningPacks, onDismiss: {
            // 作成時だけ通常のパックと同じ画面で中身を確認する
            guard let id = combinedPackID else { return }
            combinedPackID = nil
            navigationStore.path.append(AppDestination.groupList(packID: id))
        }) {
            PackCombinationSheet(onCreate: createCombinedPack)
                .appFontScale(fontScale)
        }
        .sheet(isPresented: $isShowingUsagePlan) {
            UsagePlanSheet(addingPacks: 1, addingItems: 1)
                .appFontScale(fontScale)
        }
        #if DEBUG
        // シートを閉じる場合はナビの経路が変わらないため別に保存する
        .onChange(of: isShowingEditSheet) { _, showing in
            if !isCloudPreview && !showing { DebugCloudSync.shared.requestSave(context: modelContext, history: history) }
        }
        #endif
        // Pack編集はポップアップからシート表示へ移行
        .sheet(item: $editingPack) { pack in
            // シートの高さとハンドル表示は PackEditView 側で中身に合わせて決める
            PackEditView(pack: pack)
                .appFontScale(fontScale)
        }
        // 設定画面もシート表示へ変更
        .sheet(isPresented: $isShowSetting) {
            SettingView()
                .appFontScale(fontScale)
                .preferredColorScheme(settingSheetColorScheme)
                .presentationDetents([.height(SettingView_HEIGHT), .large])
                .opaqueSheetBackground()
                .presentationDragIndicator(.visible)
        }
        // AIに作ってもらうシート
        .sheet(isPresented: $showExternalAI) {
            ExternalPackSheet().appFontScale(fontScale)
        }
        // 公開パックから取得するシート
        .sheet(isPresented: $isShowPublicGallery) {
            PublicPackGalleryView()
                .appFontScale(fontScale)
                // スワイプダウンでは閉じない（左上の閉じるボタンでのみ閉じる）。
                // 取込中の誤操作を防ぐため。ドラッグインジケーターも非表示にする。
                .presentationDragIndicator(.hidden)
                .interactiveDismissDisabled()
        }
    }

    // 保存直前にも購入状態を確認し、合成全体を一度の操作で取り消せるようにする
    private func createCombinedPack(name: String, result: PackCombination) {
        guard UsagePlanStore.shared.plan == .plus else { return }
        let atHead = insertionPosition == .head
        let packs = Array(sortedPacks)
        history.perform(context: modelContext) {
            let order = sparseOrderForInsertion(items: packs, index: atHead ? 0 : packs.count) {
                normalizeSparseOrders(packs)
            }
            let pack = result.insert(name: name, order: order, into: modelContext)
            combinedPackID = pack.id
            scrollTargetPackAnchor = atHead ? .top : .bottom
            scrollTargetPackID = pack.id
        }
    }

    // ヘッダーと末尾のどちらから追加しても、最初のアイテム1件を含めて判定する
    private func canAddPack() -> Bool {
        UsagePlanStore.shared.allow(modelContext, packs: 1, items: 1) {
            isShowingUsagePlan = true
        }
    }

    private func addPack() {
        guard canAddPack() else { return }
        // 新規追加の位置設定ごとの利用頻度を匿名で集計する
        GALogger.log(.operation(name: "add", target: "pack", source: "header", detail: insertionPosition.rawValue, count: nil))
        var newPackID: M1Pack.ID?
        let scrollAnchor: UnitPoint = insertionPosition == .head ? .top : .bottom

        // 履歴サービスを利用して新規作成を1アクションとして記録する
        history.perform(context: modelContext) {
            let orderedPacks = Array(sortedPacks)
            let insertionIndex: Int = {
                switch insertionPosition {
                case .head:
                    return 0
                case .tail:
                    return orderedPacks.count
                }
            }()

            let newOrder = sparseOrderForInsertion(items: orderedPacks, index: insertionIndex) {
                normalizeSparseOrders(orderedPacks)
            }

            let newPack = M1Pack(name: "", order: newOrder)
            // 新規パックはタグ式で始める（既存パックはグループ式のまま）
            newPack.classifyMode = .tag
            modelContext.insert(newPack)
            // 新しいアイテムを1つ入れておく（作成と同じ1アクションで、Undo でまとめて消える）
            newPack.addInitialContent()

            // 追加後のスクロール対象として新規Pack IDだけ保持する
            newPackID = newPack.id
        }

        popupAnchor = nil
        scrollTargetPackAnchor = scrollAnchor
        // 新規Packが見える位置までスクロールする
        scrollTargetPackID = newPackID
    }

    /// 末尾追加セル用：常に末尾へ追加して編集シートを開く
    private func addPackAtEndAndEdit() {
        guard canAddPack() else { return }
        // 末尾追加専用セルの利用頻度を集計する
        GALogger.log(.operation(name: "add", target: "pack", source: "append_end_row", detail: "tail", count: nil))
        var newPack: M1Pack?

        history.perform(context: modelContext) {
            let orderedPacks = Array(sortedPacks)
            let newOrder = sparseOrderForInsertion(items: orderedPacks, index: orderedPacks.count) {
                normalizeSparseOrders(orderedPacks)
            }

            let pack = M1Pack(name: "", order: newOrder)
            // 新規パックはタグ式で始める（既存パックはグループ式のまま）
            pack.classifyMode = .tag
            modelContext.insert(pack)
            // 新しいアイテムを1つ入れておく（作成と同じ1アクションで、Undo でまとめて消える）
            pack.addInitialContent()

            newPack = pack
        }

        popupAnchor = nil
        if let newPack {
            scrollTargetPackAnchor = .bottom
            scrollTargetPackID = newPack.id
            editingPack = newPack
        }
    }

    /// 新規PackがListに反映されてからスクロールする
    private func scrollToNewPackIfReady(_ scrollProxy: ScrollViewProxy) {
        guard let packID = scrollTargetPackID,
              sortedPacks.contains(where: { $0.id == packID }) else { return }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            withAnimation {
                scrollProxy.scrollTo(packID, anchor: scrollTargetPackAnchor)
            }
            scrollTargetPackID = nil
        }
    }

    /// Universal Link取込で追加されたパックを既存スクロール処理へ渡す
    private func applyExternalScrollTarget(_ packID: M1Pack.ID?) {
        guard let packID else { return }
        scrollTargetPackAnchor = insertionPosition == .head ? .top : .bottom
        scrollTargetPackID = packID
        navigationStore.packListScrollTargetID = nil
    }

    /// Drag-Drop-Move
    private func movePack(from source: IndexSet, to destination: Int) {
        // 並べ替えも1アクションにまとめる
        history.perform(context: modelContext) {
            var packs = Array(sortedPacks)
            let movedIDs = Set(source.map { sortedPacks[$0].id })
            packs.move(fromOffsets: source, toOffset: destination)

            var index = 0
            while index < packs.count {
                if movedIDs.contains(packs[index].id) {
                    var end = index
                    while end + 1 < packs.count, movedIDs.contains(packs[end + 1].id) {
                        end += 1
                    }
                    assignSparseOrders(nodes: packs, range: index...end) {
                        normalizeSparseOrders(packs)
                    }
                    index = end + 1
                } else {
                    index += 1
                }
            }
        }
    }
}

private struct PackAddPopoverView: View {
    let fontScale: FontScale
    let onExternalAI: () -> Void
    let onManual: () -> Void
    let onCombine: () -> Void
    let onPublicGallery: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            optionButton(
                title: "make.yourself",
                systemImage: "hand.tap",
                action: onManual
            )

            Divider()

            // 撮影時も言語に依存せずAIの依頼画面を開く
            optionButton(title: "external.create", systemImage: "wand.and.stars",
                         identifier: "packAdd_externalAI", action: onExternalAI)
            Divider()

            // 公開パックから取得するフローへ誘導
            // iOS26 などで追加されたシンボルが古いOSで空白にならないよう代替を用意
            optionButton(
                title: "public.pack.gallery.title",
                systemImage: sfSymbolName("square.and.arrow.down.on.square", fallback: "square.and.arrow.down"),
                identifier: "packAdd_publicGallery",  // スクショ撮影用
                action: onPublicGallery
            )
            Divider()

            // 公開パックの下にプレミアムの合成機能を置く
            optionButton(title: "combine.title", systemImage: "square.stack.3d.up",
                         identifier: "packAdd_combine", requiresPremium: true, action: onCombine)
        }
        .padding(14)
        .frame(minWidth: 260, idealWidth: 300, maxWidth: 340)
        .appFontScale(fontScale)
    }

    private func optionButton(
        title: LocalizedStringKey,
        systemImage: String,
        identifier: String = "",
        requiresPremium: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: systemImage)
                    .imageScale(.large)
                    .symbolRenderingMode(.hierarchical)
                    .frame(width: 28)

                Text(title)
                    .font(.body.weight(.semibold))
                    // 大きい文字でも吹き出し内で欠けずに読めるよう折り返す
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)

                Spacer(minLength: 0)
                if requiresPremium && UsagePlanStore.shared.plan != .plus {
                    Image(systemName: PremiumBadge.symbolName)
                        .font(.caption)
                        .accessibilityLabel(Text("plan.plus"))
                }
            }
            .contentShape(Rectangle())
            .padding(.vertical, 10)
            .padding(.horizontal, 8)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }
}

/// 共有メニュー画面
struct ActivityView: UIViewControllerRepresentable {
    let activityItems: [Any]
    // 共有が成立した場合だけ呼び出し元に通知する
    var onShared: (@MainActor () -> Void)? = nil

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
        if let onShared {
            controller.completionWithItemsHandler = { _, completed, _, error in
                guard completed, error == nil else { return }
                Task { @MainActor in onShared() }
            }
        }
        // SwiftUIの.sheet上でUIActivityViewControllerを表示すると背景が透過してしまうため、ここで背景色を明示的に塗りつぶす
        // systemBackgroundを指定することでダークモード・ライトモード双方で自然な色になる
        controller.view.backgroundColor = UIColor.systemBackground
        // isModalInPresentationをfalseにしておき、ユーザーが上スワイプで閉じられる通常動作を維持する
        controller.isModalInPresentation = false
        return controller
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}


#Preview {
    PackListView()
    //    EditPackView(pack: M1Pack(name: "TEST"))
}
