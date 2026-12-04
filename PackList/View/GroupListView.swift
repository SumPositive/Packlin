//  グループ一覧画面
//  グループ表示、末尾追加、アイテム縦覧、チャッピー導線をまとめる
//

import SwiftUI
import SwiftData

struct GroupListView: View {
    let pack: M1Pack

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var history: UndoStackService
    @EnvironmentObject private var navigationStore: NavigationStore
    /// AI利用券の残り（チャッピーのボタンを出すかの判断に使う）
    @EnvironmentObject private var creditStore: CreditStore

    @AppStorage(AppStorageKey.insertionPosition) private var insertionPosition: InsertionPosition = .default
    // 表示モード（初心者／上級者）をPackListと同じキーで共有し、ヘッダー表示を切り替える
    @AppStorage(AppStorageKey.displayMode) private var displayMode: DisplayMode = .default
    @AppStorage(AppStorageKey.fontScale) private var fontScale: FontScale = .default

    @State private var editingGroup: M2Group?
    @State private var popupAnchor: CGPoint?
    @State private var showAiCreateSheet = false // AI修正シートの表示状態を保持（ボタンタップで開く）
    @State private var scrollTargetGroupID: M2Group.ID?
    @State private var scrollTargetGroupAnchor: UnitPoint = .bottom

    // ヘッダーの高さを表示モードで変える
    private var headerHeight: CGFloat {
        // 初心者ヘルプを欠けさせないよう、文字サイズに応じてヘッダーを高くする
        isBeginnerMode ? appHeaderHeightForBeginner(fontScale) : appHeaderHeightForExpert(fontScale)
    }
    // 説明文を出すかどうかのフラグを共通にまとめる
    private var isBeginnerMode: Bool { displayMode == .beginner }

    private var sortedGroups: [M2Group] {
        pack.child.sorted { $0.order < $1.order }
    }
    
    // Group編集はシート表示へ移行したため、Popupは利用しない
    // それでも編集中はツールバー操作を抑制したいので、フラグ名は流用
    private var isShowingPopup: Bool { editingGroup != nil }

    // Group一覧の下に固定表示するメニュー（縦幅を抑えてアイコン＋短文を横並びに）
    private var footerMenu: some View {
        VStack(spacing: 0) {
            COLOR_LIST_SEPARATOR
                .frame(height: LIST_SEPARATOR_THICKNESS)
                .ignoresSafeArea(edges: .horizontal)

            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 6) {
                    NavigationLink(value: AppDestination.itemSortList(packID: pack.id, sort: .unchecked)) {
                        // アイコン右に短いテキストを並べ、カプセル風の縁取りで押しやすさを残す
                        HStack(spacing: 10) {
                            Image(systemName: "list.bullet.rectangle")
                                .imageScale(.large)
                                .symbolRenderingMode(.hierarchical)
                                .foregroundStyle(Color.accentColor)

                            Text(LocalizedStringKey("item.browse.2"))
                                // フォントを小さく軽めにして縦幅を抑える
                                .font(.footnote.weight(.regular))
                                .foregroundStyle(Color.primary)
                        }
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 4)
                        // 薄い塗りと境界線でカプセル風に仕上げる
                        .background(
                            RoundedRectangle(cornerRadius: 16)
                                .fill(Color(.systemBackground).opacity(0.6))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 16)
                                .stroke(Color.accentColor.opacity(0.4), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)

                    if isBeginnerMode {
                        // 以前の長文ラベルはここで補足として表示し、ボタン内は短い語句で理解しやすくする
                        Text(LocalizedStringKey("list.sort.search.all.items"))
                            .font(.caption2)
                            .lineLimit(3)
                            .minimumScaleFactor(0.7)
                            .allowsTightening(true)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                    }
                }
                .frame(maxWidth: .infinity)

                // チャッピー（AI作成）は今後廃止する方向。AI利用券が残っている人にだけ出す
                if 0 < creditStore.credits {
                    VStack(spacing: 4) {
                        Button {
                            // 現在のパック内容をチャッピーに知らせ、AI提案を受ける
                            showAiCreateSheet = true
                            GALogger.log(.feature_use(name: "ai_create", source: "group_list_footer", detail: "pack"))
                        } label: {
                            // チャッピー相談ボタンもカプセル風にし、短い文言で高さを抑える
                            HStack(spacing: 10) {
                                Image(systemName: "sparkles")
                                    .imageScale(.large)
                                    .symbolRenderingMode(.hierarchical)
                                    .foregroundStyle(Color.accentColor)

                                Text(LocalizedStringKey("chappy"))
                                    // 同様に小さめ・軽めのフォントで縦幅を抑える
                                    .font(.footnote.weight(.regular))
                                    .foregroundStyle(Color.primary)
                            }
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, 1)
                            // 右側ボタンも同じカプセル風の塗りと線を適用して統一感を出す
                            .background(
                                RoundedRectangle(cornerRadius: 16)
                                    .fill(Color(.systemBackground).opacity(0.6))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 16)
                                    .stroke(Color.accentColor.opacity(0.4), lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)

                        if isBeginnerMode {
                            // AI依頼の流れはボタン外で丁寧に伝える（ボタンは短い文言で素早く押せるようにする）
                            Text(LocalizedStringKey("ask.chappy.ai.tweak"))
                                .font(.caption2)
                                .lineLimit(3)
                                .minimumScaleFactor(0.7)
                                .allowsTightening(true)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 16)
            // フッターメニュー全体の上下余白を詰めて、画面占有を抑える
            .padding(.vertical, isBeginnerMode ? 8 : 6)
            .background(.ultraThinMaterial)
            // フッターのボタン名（アイテム縦覧・チャッピー）と初心者ヘルプを「大」までで頭打ち
            .cappedAtLargeFontSize()
        }
    }

    
    var body: some View {
        ZStack {
            ScrollViewReader { scrollProxy in
                List {
                    Section {
                        ForEach(sortedGroups) { group in
                            ZStack {
                                GroupRowView(group: group, isHeader: false) { selected, _ in
                                    editingGroup = selected
                                    // シート表示では座標が不要なためリセット
                                    popupAnchor = nil
                                }

                                GeometryReader { geo in
                                    // アイテム行と同じ見え方にするため、遷移アクセサリを右端から少し内側に置く
                                    let navigationLinkWidth = max(0, geo.size.width * 2.0 / 3.0 - 4)
                                    HStack(spacing: 0) {
                                        Button {
                                            editingGroup = group
                                            popupAnchor = CGPoint(
                                                x: geo.frame(in: .global).minX + geo.size.width / 6.0,
                                                y: geo.frame(in: .global).minY
                                            )
                                        } label: {
                                            Color.clear
                                                .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .frame(width: geo.size.width / 3.0)

                                        NavigationLink(value: AppDestination.itemList(packID: pack.id, groupID: group.id)) {
                                            Color.clear
                                                .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .frame(width: navigationLinkWidth)
                                        // スクショ撮影用: 先頭グループの識別子（UIテストは座標タップで補完する）
                                        .accessibilityIdentifier(group.id == sortedGroups.first?.id ? "groupRow_first_open" : "")
                                    }
                                }
                            }
                            .id(group.id)
                            .buttonStyle(.plain)
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                            // 行のトップレベルでスワイプ操作を受け付けるようにする
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) { // 左スワイプ・アクション（全スワイプ即削除を避ける）
                                // グループ削除（行コンテナで定義してスワイプ無効化を防ぐ＋フルスワイプ事故を防止）
                                Button {
                                    // 消したら名前が読めなくなるので、先に控えておく
                                    let name = group.name
                                    group.delete()
                                    ToastCenter.shared.show(.deleted(name: name, placeholder: "new.group"))
                                } label: {
                                    Label("delete", systemImage: "trash")
                                }
                                .tint(.red)
                                .disabled(group.parent == nil)

                                // グループ複製
                                Button {
                                    if group.duplicate() {
                                        ToastCenter.shared.show(.copied(name: group.name, placeholder: "new.group"))
                                    }
                                } label: {
                                    Label("copy", systemImage: "plus.square.on.square")
                                }
                                .tint(.blue)
                                .disabled(!pack.canAddRegularGroup || !pack.canAddItems(group.child.count))
                            }
                        }
                        .onMove(perform: moveGroup)

                        AppendAtEndRowView(systemImage: "plus.square",
                                           fontScale: fontScale,
                                           showsText: isBeginnerMode) {
                            addGroupAtEndAndEdit()
                        }
                        .disabled(!pack.canAddRegularGroup)
                        .opacity(pack.canAddRegularGroup ? 1 : 0.45)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                        // 高さは AppendAtEndRowView 内側の padding(.vertical, 8) で自動調整される
                        .environment(\.defaultMinListRowHeight, 0)
                    }
                    // 並べ替え一覧
                    footer: {
                        if isBeginnerMode {
                            // 初心者モードでは操作説明をフッターに表示して迷いを減らす
                            Section2FooterView()
                                .listRowSeparator(.hidden) // 下線なし
                        }
                    }
                }
                .listStyle(.plain)
                // List の規定最小行高さを 0 にして、AppendAtEndRowView が
                // 自然サイズ（コンテンツ + 上下8pt）で収まるようにする。
                // グループ行自体は GroupRowView 内の minHeight で最低高さを確保している
                .environment(\.defaultMinListRowHeight, 0)
                // スクロール位置表示は全画面で出さない
                .scrollIndicators(.hidden)
                .listRowSeparator(.hidden) // 区切り線は、Rowの.overlayで表示している
                //.navigationTitle(pack.name.placeholderText("新しいパック"))
                .navigationBarBackButtonHidden(true)
                //.toolbar(.hidden, for: .navigationBar)
                .onChange(of: scrollTargetGroupID) { _, _ in
                    scrollToNewGroupIfReady(scrollProxy)
                }
                .onChange(of: sortedGroups.map(\.id)) { _, _ in
                    scrollToNewGroupIfReady(scrollProxy)
                }
            }
            .safeAreaInset(edge: .top) { // ヘッダ部
                // ボタン行の下に中央揃えのタイトル行を分けて、視線の向きを合わせやすくする
                // spacingも少し詰めて上下余白を半分程度に縮める
                VStack(alignment: .center, spacing: 6) {
                    HStack {
                        // 戻るボタンと初心者向け説明
                        VStack(spacing: 6) {
                            Button {
                                // アイテム一覧を閉じて親画面に戻る
                                dismiss()
                            } label: {
                                Image(systemName: "chevron.backward")
                                    .imageScale(.large)
                                    .symbolRenderingMode(.hierarchical)
                            }
                            .buttonStyle(.borderless)
                            .disabled(isShowingPopup)

                            if isBeginnerMode {
                                Text("back.packs")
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

                        // Undoボタンと説明
                        VStack(spacing: 6) {
                            Button {
                                // 履歴サービスを介して一括で巻き戻す
                                history.undo(context: modelContext)
                            } label: {
                                Image(systemName: "arrow.uturn.backward")
                                    .imageScale(.small)
                                    .symbolRenderingMode(.hierarchical)
                            }
                            .buttonStyle(.borderless)
                            .disabled(!history.canUndo || isShowingPopup)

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
                            Text("group.list")
                                .font(.system(size: 15))
                                .lineLimit(3)
                                .minimumScaleFactor(0.7)
                                .allowsTightening(true)
                                .frame(minWidth: 50)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                            Spacer()
                        }

                        // Redoボタンと説明
                        VStack(spacing: 6) {
                            Button {
                                // Undoで戻した内容を再適用する
                                history.redo(context: modelContext)
                            } label: {
                                Image(systemName: "arrow.uturn.forward")
                                    .imageScale(.small)
                                    .symbolRenderingMode(.hierarchical)
                            }
                            .buttonStyle(.borderless)
                            .disabled(!history.canRedo || isShowingPopup)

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

                        // 新しいグループ追加と説明
                        VStack(spacing: 6) {
                            Button(action: addGroup) {
                                Image(systemName: "plus.square")
                                    .imageScale(.large)
                                    .symbolRenderingMode(.hierarchical)
                                    .foregroundStyle(COLOR_ADD_ACTION)
                            }
                            .buttonStyle(.borderless)
                            .disabled(isShowingPopup || !pack.canAddRegularGroup)

                            if isBeginnerMode {
                                Text("add.new.group")
                                    .font(.caption2)
                                    .lineLimit(3)
                                    .minimumScaleFactor(0.7)
                                    .allowsTightening(true)
                                    .foregroundStyle(COLOR_ADD_ACTION)
                                    .multilineTextAlignment(.center)
                            }
                        }
                        .frame(width: 66)
                        .padding(.horizontal, 4)
                    }

                    // パック名だけのときもパンくず形式で表示し、長い名称は画面幅の1/4までで省略する
                    BreadcrumbView(
                        packName: pack.name.placeholder("new.pack"),
                        groupName: nil,
                        itemName: nil,
                        rootAction: { navigationStore.path = NavigationPath() },
                        packAction: { navigationStore.path = NavigationPath() },
                        groupAction: nil,
                        itemAction: nil
                    )
                }
                // iPadマルチウィンドウ時の左上システムアイコンを避けるため、ヘッダーをわずかに右へ寄せる
                .padding(.leading, ipadWindowControlInset())
                .tint(.primary)
                .frame(height: headerHeight)
                .padding(.horizontal, 16)
                // ヘッダーの上下余白を控えめにしてコンテンツの見える領域を増やす
                .padding(.vertical, 3)
                .background(.thinMaterial)
                // 初心者ヘルプ・タイトル・パンくずを「大」までで頭打ち
                .cappedAtLargeFontSize()
            }
        }
        .contentShape(Rectangle())
        .simultaneousGesture(
            DragGesture(minimumDistance: 30, coordinateSpace: .local)
                .onEnded { value in
                    let horizontal = value.translation.width
                    let vertical = value.translation.height
                    
                    if isShowingPopup {
                        if abs(horizontal) <= 80 && abs(vertical) <= 80 { return }
                        editingGroup = nil
                        popupAnchor = nil
                        return
                    }
                    
                    if horizontal <= 80 || abs(vertical) >= 50 { return }
                    dismiss()
                }
        )
        // Group編集用のシートを追加
        .sheet(item: $editingGroup, onDismiss: {
            popupAnchor = nil
        }) { group in
            // シートの高さは GroupEditView が決める（編集画面のデザインで変わるため）
            GroupEditView(group: group)
                .appFontScale(fontScale)
        }
        .sheet(isPresented: $showAiCreateSheet) {
            // 現在のパック情報をそのままAIへ渡し、修正提案を依頼できるようにする
            ChappySheetView(basePack: pack)
                .appFontScale(fontScale)
                .presentationDetents([.height(ChappySheetView_HEIGHT), .large])
                .presentationDragIndicator(.visible)
        }
        .safeAreaInset(edge: .bottom) {
            footerMenu
        }
    }
    
    /// セクション2・フッター：ボタンの説明
    struct Section2FooterView: View {
        var body: some View {
            VStack(spacing: 8) {
                Text("group.status")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 8)
                Group {
                    HStack(spacing: 8) {
                        Image(systemName: "square")
                            .imageScale(.large)
                        Text("lacking")
                            .font(.footnote)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    HStack(spacing: 8) {
                        Image(systemName: "circle.square")
                            .imageScale(.large)
                        Text("enough")
                            .font(.footnote)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.square")
                            .imageScale(.large)
                        Text("group.items.all.checked")
                            .font(.footnote)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .foregroundStyle(.secondary)
                .padding(.leading, 16)
            }
            .padding(.top, 20)
            .padding(.leading, 30)
            .padding(.trailing, 8)
            // 初心者ヘルプ「グループの状態」を「大」までで頭打ち
            .cappedAtLargeFontSize()
        }
    }

    private func addGroup() {
        // 通常グループ30件に達したら追加しない
        guard pack.canAddRegularGroup else { return }
        // 新規追加の位置設定ごとの利用頻度を匿名で集計する
        GALogger.log(.operation(name: "add", target: "group", source: "header", detail: insertionPosition.rawValue, count: nil))
        var newGroupID: M2Group.ID?
        let scrollAnchor: UnitPoint = insertionPosition == .head ? .top : .bottom

        // 新しいグループ追加を1操作として履歴化する
        history.perform(context: modelContext) {
            let orderedGroups = sortedGroups
            let insertionIndex: Int = {
                switch insertionPosition {
                case .head:
                    return 0
                case .tail:
                    return orderedGroups.count
                }
            }()

            let newOrder = sparseOrderForInsertion(items: orderedGroups, index: insertionIndex) {
                // order だけを整理して child 配列には手を出さない
                normalizeSparseOrders(orderedGroups)
            }

            let newGroup = M2Group(name: "", order: newOrder, parent: pack)
            modelContext.insert(newGroup)
            // child 配列はそのまま。表示時に order ソートされる
            newGroupID = newGroup.id
        }

        popupAnchor = nil
        scrollTargetGroupAnchor = scrollAnchor
        // 新規Groupが見える位置までスクロールする
        scrollTargetGroupID = newGroupID
    }

    /// 末尾追加セル用：常に末尾へ追加して編集シートを開く
    private func addGroupAtEndAndEdit() {
        // タグ式グループは別枠として数え、通常グループだけを制限する
        guard pack.canAddRegularGroup else { return }
        // 末尾追加専用セルの利用頻度を集計する
        GALogger.log(.operation(name: "add", target: "group", source: "append_end_row", detail: "tail", count: nil))
        var newGroup: M2Group?

        history.perform(context: modelContext) {
            let orderedGroups = sortedGroups
            let newOrder = sparseOrderForInsertion(items: orderedGroups, index: orderedGroups.count) {
                // order だけを整理して child 配列には手を出さない
                normalizeSparseOrders(orderedGroups)
            }

            let group = M2Group(name: "", order: newOrder, parent: pack)
            modelContext.insert(group)
            newGroup = group
        }

        popupAnchor = nil
        if let newGroup {
            scrollTargetGroupAnchor = .bottom
            scrollTargetGroupID = newGroup.id
            editingGroup = newGroup
        }
    }

    /// 新規GroupがListに反映されてからスクロールする
    private func scrollToNewGroupIfReady(_ scrollProxy: ScrollViewProxy) {
        guard let groupID = scrollTargetGroupID,
              sortedGroups.contains(where: { $0.id == groupID }) else { return }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            withAnimation {
                scrollProxy.scrollTo(groupID, anchor: scrollTargetGroupAnchor)
            }
            scrollTargetGroupID = nil
        }
    }

    /// Drag-Drop-Move
    private func moveGroup(from source: IndexSet, to destination: Int) {
        // 並べ替え操作もまとめて記録する
        history.perform(context: modelContext) {
            var groups = sortedGroups
            let movedIDs = Set(source.map { sortedGroups[$0].id })
            groups.move(fromOffsets: source, toOffset: destination)

            var index = 0
            while index < groups.count {
                if movedIDs.contains(groups[index].id) {
                    var end = index
                    while end + 1 < groups.count, movedIDs.contains(groups[end + 1].id) {
                        end += 1
                    }
                    assignSparseOrders(nodes: groups, range: index...end) {
                        // order の再配分だけを行い、pack.child は触れない
                        normalizeSparseOrders(groups)
                    }
                    index = end + 1
                } else {
                    index += 1
                }
            }
            // order を更新したので、List では order に基づいて並び替えられる
        }
    }
}


#Preview {
    GroupListView(pack: M1Pack(name: "", order: 0))
}
