//  パック編集シート
//  名称、メモ、共有書き出し、複製、削除をまとめる
//

import SwiftUI
import SwiftData


struct PackEditView: View {
    @Environment(\.packlinPalette) private var palette
    @Bindable var pack: M1Pack

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject private var userIdStore: UserIdStore
    // 不揮発保存：チェックと在庫数を連動させる
    @AppStorage(AppStorageKey.linkCheckWithStock) private var linkCheckWithStock: Bool = DEF_linkCheckWithStock
    @AppStorage(AppStorageKey.linkCheckOffWithZero) private var linkCheckOffWithZero: Bool = DEF_linkCheckOffWithZero
    @AppStorage(AppStorageKey.fontScale) private var fontScale: FontScale = .default
    /// 編集画面のデザイン（新デザイン V3.6 は「全部チェック」の行を上に、操作を最後に置く）
    @AppStorage(AppStorageKey.editLayout) private var editLayout: EditLayout = .default
    private var usesNewEditLayout: Bool { editLayout == .v36 }
    // 作者ニックネーム（公開されます）。空文字は「匿名」
    @AppStorage(AppStorageKey.authorNickname) private var authorNickname: String = ""
    // ニックネームを一度でも明示確定したか（匿名のまま公開を選んだ場合も true）
    @AppStorage(AppStorageKey.authorNicknameConfigured) private var authorNicknameConfigured: Bool = false

    @State private var nameIsFocused: Bool = false
    @State private var memoIsFocused: Bool = false

    @State private var showExternalAI = false
    // PDFの設定とプレビューも編集シートのナビで開く
    @State private var showPDF = false
    // 編集中のパックを比較元に固定する
    @State private var showComparison = false
    // 削除を確定するまでは編集画面を閉じない
    @State private var showDeleteConfirmation = false
    @State private var shareURL: URL?
    @State private var isPresentingShare = false
    @State private var isTogglingCheck = false
    @State private var isClassifyModeExpanded = false
    @State private var showClassifyModeHelp = false  // 分類方式のヘルプシート表示有無
    /// ヘルプなどをこのシートのナビへ積んでいる間 true
    @State private var isPushingHelp = false
    /// シート中身（ScrollView の内側）の実測高さ。シートを中身ぴったりで開くために使う
    @State private var contentHeight: CGFloat = 0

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
    /// 矢印をどこまで見せるか（上端からの割合）。小さいほど隠れる。0.6 で上の6割ほどが見える
    private let moreArrowVisibleRatio: CGFloat = 0.6
    /// 中身の上端を測る座標の名前
    private let contentCoordinateSpace = "packEditContent"

    /// 中身が上限に収まらないか（このときだけハンドルを出して引き上げられるようにする）
    /// 新デザインは分類方式を矢印の下に隠して開くので、いつも引き上げられるようにする
    private var isSheetOverflowing: Bool {
        usesNewEditLayout || sheetMaxFittedHeight < contentHeight + sheetChromeHeight
    }

    /// シートを開く高さ。中身が分かるまでは従来の 500 で待つ
    /// 新デザインは、操作の行の下の下矢印がギリギリ見える高さで開く（分類方式はその下に隠れる）
    private var sheetHeight: CGFloat {
        if usesNewEditLayout {
            guard 0 < moreArrowFrame.maxY else { return 500 }
            let visibleBottom = moreArrowFrame.minY + moreArrowFrame.height * moreArrowVisibleRatio
            return min(visibleBottom + sheetChromeHeight, sheetMaxFittedHeight)
        }
        guard 0 < contentHeight else { return 500 }
        return min(contentHeight + sheetChromeHeight, sheetMaxFittedHeight)
    }

    /// シートを重ねずにこのナビへ画面を積んでいるか（積んでいる間はシートを全画面へ引き上げる）
    private var isNavigatingInSheet: Bool {
        isPushingHelp || showExternalAI || showPublishHelp || showPDF || showComparison
    }

    private var sheetDetents: Set<PresentationDetent> {
        if isNavigatingInSheet { return [.large] }
        return isSheetOverflowing ? [.height(sheetHeight), .large] : [.height(sheetHeight)]
    }

    // 公開保存まわり
    @State private var showNicknamePrompt = false
    @State private var showPublishConfirm = false
    @State private var nicknameDraft = ""
    @State private var isPublishing = false
    /// 公開ボタンを押してから確認アラートを出すまでの準備中（userId の確定待ちで数秒かかることがある）
    @State private var isPreparingPublish = false
    /// 公開の準備中か送信中（ボタンを押せなくし、プログレスを出す）
    private var isPublishBusy: Bool { isPublishing || isPreparingPublish }
    @State private var showPublishResult = false
    /// userId が仮のまま確定しないので公開できないときの案内（再試行できる）
    @State private var showUserIdNotConfirmed = false
    @State private var publishResultMessage = ""
    @State private var showPublishHelp = false

    /// === Fix 7: Undo グループ開閉のバランス保証フラグ ===
    /// onAppear / onDisappear は iOS のシート遷移や NavigationStack の
    /// プッシュ/ポップで必ずしも 1:1 に呼ばれないため、グルーピングの begin/end が
    /// アンバランスになり UndoStackService.transactionDepth が破綻するリスクがある。
    /// このフラグで「begin したかどうか」を覚えておき、end は対応する begin が
    /// あった場合のみ呼ぶ（再入時の二重 begin / 不対応 end を防止）。
    @State private var isUndoGroupingActive: Bool = false
    
    private var allItems: [M3Item] {
        pack.child.flatMap { $0.child }
    }

    private var allItemsChecked: Bool {
        let items = allItems
        return !items.isEmpty && items.allSatisfy { $0.check || $0.need == 0 }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: EditStyle.cardSpacing) {
                    if !usesNewEditLayout {
                        actionBar
                    }

                    // 名称・メモは1行分から始め、入力に応じて全文が見えるまで広がる
                    editCard(title: "pack.name", isFocused: nameIsFocused) {
                        PacklinMemoEditor(
                            placeholder: "enter.name.new.pack",
                            text: $pack.name,
                            isFocused: nameFocusBinding,
                            maxLength: APP_MAX_NAME_INPUT_LEN
                        )
                    }

                    editCard(title: "memo", isFocused: memoIsFocused) {
                        PacklinMemoEditor(
                            placeholder: nil,
                            text: $pack.memo,
                            isFocused: memoFocusBinding,
                            maxLength: APP_MAX_MEMO_LEN
                        )
                    }

                    if usesNewEditLayout {
                        // 新デザイン V3.6：公開は操作の行のボタンにし（ファイルで送る・みんなに公開）、
                        // その下に下矢印だけを見せ、全部チェックと分類方式は矢印の下（開いた高さでは隠れる所）に置く
                        // ハンドルで引き上げると見える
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

                        // 「全部チェックする／全部外す」と進み具合は、下矢印の下（引き上げると見える所）に置く
                        BulkCheckRow(progress: RowProgress(items: allItems),
                                     allChecked: allItemsChecked,
                                     // 在庫は「チェックOFFで在庫を0にする」がオンのときだけ外す対象になる（オフなら押しても何も変わらない）
                                     canUncheck: allItems.contains { $0.check || (linkCheckOffWithZero && 0 < $0.stock) },
                                     isBusy: isTogglingCheck,
                                     action: startUpdateChecks)

                        classifyModeRow
                    } else {
                        classifyModeRow

                        // 公開保存（分類方式の下に置く。以前は右上のツールバー）
                        publishRow
                    }

                    // 削除はほかの操作と離し、編集画面の最下部に置く
                    deleteActionButton
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 20)
                .coordinateSpace(.named(contentCoordinateSpace))
                // ScrollView の中身を測る（外枠を測ると開いている高さが返ってしまう）
                // 名称・メモの入力で行が増えると、シートも一緒に伸びる
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                    guard 0 < height else { return }
                    contentHeight = height
                }
            }
            // スクロール位置表示は全画面で出さない
            .scrollIndicators(.hidden)
            .sheetContentBackground()
            .navigationTitle(Text("edit.pack"))
            .navigationBarTitleDisplayMode(.inline)
            // タイトルの左に小さなアイコンを付け、パックとグループのどちらを編集しているかを見て分かるようにする
            .toolbar {
                // 編集画面の右上から、表示中のレイアウトに合う操作説明を開く
                ToolbarItem(placement: .navigationBarTrailing) {
                    ScreenHelpButton(page: .packEdit(usesNewLayout: usesNewEditLayout))
                }
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 6) {
                        Image(systemName: "case")
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(Color.accentColor)
                            .accessibilityHidden(true)
                        Text("edit.pack")
                            .font(.headline)
                    }
                }
            }
            .toolbar {
                navigationToolbar
            }
            // このシートから開く画面は、シートを重ねずにこのナビへ積む
            .navigationDestination(isPresented: $showExternalAI) {
                ExternalPackSheet(pack: pack, isPushed: true)
            }
            .navigationDestination(isPresented: $showPDF) {
                PackPDFView(pack: pack)
            }
            .navigationDestination(isPresented: $showComparison) {
                PackComparisonView(source: pack)
            }
            .navigationDestination(isPresented: $showPublishHelp) {
                publishHelpPage
            }
            .sheetNavigationHost(isPushing: $isPushingHelp)
        }
        // 中身ぴったりの高さで開き、収まらないときだけハンドルを出して全画面へ引き上げられるようにする
        .presentationDetents(sheetDetents)
        // 比較中は最大の高さでハンドルを隠し、スクロール時の誤操作で閉じないようにする
        .presentationDragIndicator(!showComparison && (isSheetOverflowing || isNavigatingInSheet) ? .visible : .hidden)
        .interactiveDismissDisabled(showComparison)
        .opaqueSheetBackground()
        .sheet(isPresented: $isPresentingShare, onDismiss: cleanupShareResource) {
            if let shareURL {
                // パックファイルを標準共有シートへ渡す
                ActivityView(activityItems: [shareURL])
            }
        }
        .packDeletionAlert(for: pack, isPresented: $showDeleteConfirmation) {
            // 削除だけを取り消せるように直前の編集を確定する
            endUndoGroupingIfNeeded()
            dismiss()
        }
        // 初回公開時：作者ニックネーム入力（プライバシー注意も併記）
        .alert("publish.nickname.title", isPresented: $showNicknamePrompt) {
            TextField("publish.nickname.placeholder", text: $nicknameDraft)
            Button("publish.nickname.save.publish") { confirmNickname(useDraft: true) }
                .disabled(isUnavailableAuthorNickname(nicknameDraft))
            Button("publish.nickname.anonymous.publish") { confirmNickname(useDraft: false) }
            Button("cancel", role: .cancel) {}
        } message: {
            if isUnavailableAuthorNickname(nicknameDraft) {
                Text("publish.nickname.already.used")
            } else {
                Text("publish.privacy.notice")
            }
        }
        // 2回目以降の公開時：プライバシー注意つき確認
        .alert("publish.confirm.title", isPresented: $showPublishConfirm) {
            Button("publish.action") { Task { await performPublish() } }
            Button("cancel", role: .cancel) {}
        } message: {
            Text("publish.privacy.notice")
        }
        // 公開結果
        .alert("publish.save", isPresented: $showPublishResult) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(publishResultMessage)
        }
        // userId の確定待ち
        .alert("user.id.confirming.title", isPresented: $showUserIdNotConfirmed) {
            Button("retry") { startPublish() }
            Button("cancel", role: .cancel) {}
        } message: {
            Text("user.id.confirming.message")
        }
        // 公開中は全画面プログレスを重ねて操作を遮断する
        .overlay {
            // 準備中（確認アラートを出す前）も、無反応に見えないよう同じプログレスを重ねる
            if isPublishBusy {
                publishingOverlay
            }
        }
        // 比較中のコピーは、パック名やメモの編集とは別に取り消せるようにする
        .onChange(of: showComparison) { _, comparing in
            if comparing {
                endUndoGroupingIfNeeded()
            } else {
                beginUndoGroupingIfNeeded()
            }
        }
        .onChange(of: pack.classifyMode) { oldMode, newMode in
            // グループ式→タグ式では、既存のグループ名をタグにしてアイテムに付ける（シート全体で1つの Undo に入る）
            if oldMode == .group && newMode == .tag {
                pack.tagItemsWithGroupNames()
            }
        }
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
            // 削除済みのパックには書き込まない
            if pack.modelContext != nil && !pack.isDeleted {
                pack.name = pack.name.trimTrailSpacesAndNewlines
                pack.memo = pack.memo.trimTrailSpacesAndNewlines
            }
            // begin したときだけ end する。これにより onAppear なしの onDisappear や
            // 二重 onDisappear でも transactionDepth が壊れない。
            endUndoGroupingIfNeeded()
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

    /// 分類方式（グループ式／タグ式）
    /// タグ式にするとパックを開いたときグループ一覧の代わりにアイテム縦覧を出す
    private var classifyModeRow: some View {
        AZAdaptiveControlRow {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("classify.mode")
                    .font(.callout)
                // 違いの説明は項目名の右の (?) からシートで読ませる
                HelpQuestionButton(accessibilityLabel: "classify.mode") {
                    showClassifyModeHelp = true
                }
            }
        } control: {
            AZDropdownPicker(options: PackClassifyMode.allCases,
                             selection: $pack.classifyMode,
                             isExpanded: $isClassifyModeExpanded,
                             minWidth: 150) { mode in
                // タグ式はパック一覧の目印と同じタグアイコンを前に付ける
                // グループ式は一覧のグループと同じ四角を重ねた印を付ける
                HStack(spacing: 4) {
                    if mode == .tag {
                        Image(systemName: "tag.fill")
                            .foregroundStyle(palette.tag)
                    } else {
                        Image(systemName: "square.stack")
                            .symbolRenderingMode(.hierarchical)
                    }
                    Text(mode.localizedKey)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: EditStyle.cornerRadius, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .zIndex(isClassifyModeExpanded ? 65 : 0)
        .helpTextSheet(isPresented: $showClassifyModeHelp,
                       // おすすめのタグ式、従来のグループ式、切り替え時の扱いの順に案内する
                       sectionedText: "help.classify.mode",
                       sectionIcons: ["tag.fill", "square.stack", "arrow.left.arrow.right"],
                       fontScale: fontScale)
    }

    private var actionBar: some View {
        // 新旧どちらのレイアウトも6つの操作を3列2段にそろえる
        let column = GridItem(.flexible(), spacing: 6, alignment: .top)
        return LazyVGrid(columns: Array(repeating: column, count: 3), spacing: 6) {
            // 新デザインでは、チェックは上の「全部チェック」の行で行う
            if !usesNewEditLayout {
                checkActionButton
            }

            compactActionButton(title: "copy",
                                systemImage: "plus.square.on.square",
                                tint: .accentColor) {
                // 複製する全件が入る場合だけ追加する
                guard UsagePlanStore.shared.allow(modelContext, packs: 1, items: pack.itemCount) else { return }
                if pack.duplicate() {
                    ToastCenter.shared.show(.copied(name: pack.name, placeholder: "new.pack"))
                }
            }
            // 購入確認後に複製の上限を判定する
            .disabled(UsagePlanStore.shared.isChecking)

            if usesNewEditLayout {
                // 新デザイン：共有と公開が並ぶので、違いが分かる言葉とアイコンにする
                // 共有＝パックのファイルを人に送る、公開＝公開パックとしてみんなに見せる
                compactActionButton(title: "share.file",
                                    systemImage: "arrow.up.doc",
                                    tint: .accentColor,
                                    action: exportPack)

                compactActionButton(title: "publish.everyone",
                                    systemImage: "globe",
                                    tint: .accentColor,
                                    action: startPublish)
                .overlay {
                    if isPublishBusy {
                        ProgressView()
                            .controlSize(.small)
                    }
                }
                .disabled(isPublishBusy)
            } else {
                compactActionButton(title: "share",
                                    systemImage: "square.and.arrow.up",
                                    tint: .accentColor,
                                    action: exportPack)
            }

            // 下段はPDF、AI、比較の順で並べる
            // 無料でも開ける見本には目印を付けず、出力時に購入を案内する
            compactActionButton(title: UsagePlanStore.shared.plan == .plus ? "pdf.title" : "pdf.preview",
                                tint: .accentColor,
                                action: { showPDF = true }) {
                Image(systemName: "printer")
            }
            .disabled(isTogglingCheck)

            compactActionButton(title: "external.edit",
                                systemImage: "wand.and.stars",
                                tint: .accentColor,
                                action: { showExternalAI = true })
                .disabled(isTogglingCheck)

            compactActionButton(title: "compare.title",
                                showsPremiumIcon: UsagePlanStore.shared.plan != .plus,
                                tint: .accentColor,
                                action: { showComparison = true }) {
                Image(systemName: "arrow.left.arrow.right")
            }
            .disabled(isTogglingCheck)
            .accessibilityIdentifier("packEdit_compare")
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: EditStyle.cornerRadius, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .buttonStyle(.borderless)
    }

    // 削除ボタンのタップ範囲はアイコンとラベルの周囲だけにする
    private var deleteActionButton: some View {
        compactActionButton(title: "delete", systemImage: "trash", tint: .red) {
            // 確認画面は下からスライドさせずに表示する
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { showDeleteConfirmation = true }
        }
        .fixedSize()
        .buttonStyle(.borderless)
    }

    /// 旧デザインの「チェックON／OFF」ボタン（操作の欄に並べる）
    private var checkActionButton: some View {
        compactActionButton(title: LocalizedStringKey(allItemsChecked ? "check.off" : "check"),
                            twoLineTitle: checkTwoLineTitle,
                            tint: .accentColor,
                            action: startCheckToggle) {
            ZStack {
                Image(systemName: "case")
                    .imageScale(.large)
                    .symbolRenderingMode(.hierarchical)
                if allItemsChecked {
                    Image(systemName: "checkmark")
                        .imageScale(.small)
                        .padding(.top, 4)
                }
            }
        }
        .overlay(alignment: .center) {
            if isTogglingCheck {
                // 起動直後など処理が重い瞬間はスピナーを表示して進捗を見せる
                ProgressView()
                    .controlSize(.small)
            }
        }
        .disabled(isTogglingCheck) // 進行中はタップを無効化
    }

    private func compactActionButton(title: LocalizedStringKey,
                                     systemImage: String,
                                     tint: Color,
                                     action: @escaping () -> Void) -> some View {
        compactActionButton(title: title, tint: tint, action: action) {
            Image(systemName: systemImage)
        }
    }

    private func compactActionButton<Icon: View>(title: LocalizedStringKey,
                                                 showsPremiumIcon: Bool = false,
                                                 twoLineTitle: (LocalizedStringKey, LocalizedStringKey)? = nil,
                                                 tint: Color,
                                                 action: @escaping () -> Void,
                                                 @ViewBuilder icon: () -> Icon) -> some View {
        // icon はこの関数の中でしか使えない（あとで呼ぶ形で渡せない）ので、先に作っておく
        let iconView = icon()
        return Button(action: action) {
            VStack(spacing: 4) {
                // アイコンは同じ大きさ・太さにそろえ、ボタンの色を淡く敷いた丸に載せる
                EditActionIcon(tint: tint) {
                    iconView
                }
                // プレミアムの目印はアイコンに重ねてラベルの幅を確保する
                .overlay(alignment: .topTrailing) {
                    if showsPremiumIcon {
                        Image(systemName: PremiumBadge.symbolName)
                            .font(.caption2)
                            .foregroundStyle(tint)
                            .padding(3)
                            .background(Color(.secondarySystemGroupedBackground), in: Circle())
                            .offset(x: 5, y: -3)
                            .accessibilityLabel(Text("plan.plus"))
                    }
                }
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
                    // 幅の狭い端末や長い翻訳では中央揃えで折り返す
                    Text(title)
                        .font(.caption.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.75)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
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
                                         minHeight: CGFloat = 0,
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

    @ToolbarContentBuilder
    private var navigationToolbar: some ToolbarContent {
        ToolbarItem(placement: .navigationBarLeading) {
            SheetCloseButton { dismiss() }
        }
    }

    /// 公開保存の行：項目名「公開パック」と (?)、右に公開保存ボタン
    private var publishRow: some View {
        AZAdaptiveControlRow {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("public.pack.gallery.title")
                    .font(.callout)
                HelpQuestionButton(accessibilityLabel: "publish.save") {
                    showPublishHelp = true
                }
            }
        } control: {
            Button {
                startPublish()
            } label: {
                HStack {
                    // iOS26 などで追加されたシンボルが古いOSで空白にならないよう代替を用意
                    Image(systemName: "square.and.arrow.up.on.square", fallback: "square.and.arrow.up")
                        .symbolRenderingMode(.hierarchical)
                    if isPublishBusy {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Text("publish.save")
                            .font(.body.weight(.regular))
                    }
                }
            }
            .buttonStyle(.bordered)
            .disabled(isPublishBusy)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: EditStyle.cornerRadius, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    /// 公開中の全画面プログレス
    private var publishingOverlay: some View {
        ZStack {
            Color.black.opacity(0.25)
                .ignoresSafeArea()
            VStack(spacing: 14) {
                ProgressView()
                    .controlSize(.large)
                // 準備中（確認アラートを出す前）はまだ公開していないので、文字は送信中だけ出す
                if isPublishing {
                    Text("publish.publishing")
                        .font(.callout.weight(.semibold))
                }
            }
            .padding(28)
            .background(
                RoundedRectangle(cornerRadius: 16)
                    .fill(.ultraThinMaterial)
            )
        }
        // カバーがタップを受けて背面の操作を遮断する
        .contentShape(Rectangle())
    }

    /// 公開保存のヘルプ（このシートのナビへ積む）
    private var publishHelpPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("publish.help.line1")
                Text("publish.help.line2")
                Text("publish.help.line3")
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text("publish.help.caution")
                }
                .foregroundStyle(.red)
            }
            .font(.callout)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
        .scrollIndicators(.hidden)
        .sheetContentBackground()
        .navigationTitle(Text("publish.save"))
        .navigationBarTitleDisplayMode(.inline)
    }

    /// チェック・トグルが遅延する場合があるのでプログレス付きで開始する
    ///  起動初期にDB遅延が発生して無反応に見えるためタスク化して終了を待つ
    private func startCheckToggle() {
        // 連打による状態不整合を避けるため、進行中は何もしない
        if isTogglingCheck { return }
        isTogglingCheck = true

        Task { @MainActor in
            defer {
                // 処理完了後にスピナーを消す
                isTogglingCheck = false
            }
            // 従来どおり、現在の全チェック状態からON/OFFを切り替える
            updateChecks(checked: !allItemsChecked)
        }
    }

    /// 全部チェックする（true）／全部外す（false）をプログレス付きで行う（新デザインの全部チェックの欄）
    private func startUpdateChecks(_ checked: Bool) {
        if isTogglingCheck { return }
        isTogglingCheck = true

        Task { @MainActor in
            defer {
                isTogglingCheck = false
            }
            updateChecks(checked: checked)
        }
    }

    /// 配下の全item.checkを指定状態へ揃える。.stockは設定に応じて連動する
    private func updateChecks(checked: Bool) {
        // Undo grouping BEGIN
        modelContext.undoManager?.groupingBegin()
        defer {
            // Undo grouping END
            modelContext.undoManager?.groupingEnd()
        }

        let items = pack.child.flatMap { $0.child }
        for item in items {
            if checked {
                // OFF --> ON
                item.check = (0 < item.need)
                // チェックと在庫数を連動させる
                if linkCheckWithStock {
                    item.stock = item.need
                }
            }else{
                // ON --> OFF
                item.check = false
                if linkCheckOffWithZero {
                    // チェック解除時の在庫クリアは新フラグで管理
                    item.stock = 0
                }
            }
        }
    }
    
    // MARK: - 公開保存

    /// 公開保存ボタン。ニックネーム未設定なら先に入力させ、設定済みなら確認へ進む
    private func startPublish() {
        if isPublishBusy { return }
        // userId の確定待ちに時間がかかることがあるので、確認アラートを出すまでプログレスを出す
        isPreparingPublish = true
        Task {
            // 仮の userId のうちは公開させない（後で元の userId へ切り替わると、公開したパックを取り消せなくなるため）
            let isConfirmed = await userIdStore.ensureConfirmedUserId()
            isPreparingPublish = false
            guard isConfirmed else {
                showUserIdNotConfirmed = true
                return
            }
            if authorNicknameConfigured {
                showPublishConfirm = true
            } else {
                nicknameDraft = authorNickname
                showNicknamePrompt = true
            }
        }
    }

    /// ニックネーム入力の確定。useDraft=false は「匿名のまま公開」
    private func confirmNickname(useDraft: Bool) {
        let trimmed = nicknameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        // ボタン状態に関係なく固定名の保存を防ぐ
        if useDraft && isUnavailableAuthorNickname(trimmed) {
            return
        }
        authorNickname = useDraft ? trimmed : ""
        authorNicknameConfigured = true
        Task { await performPublish() }
    }

    /// 実際に公開保存する。サーバーで Pack ID（sourcePackId）により上書きされる
    @MainActor
    private func performPublish() async {
        if isPublishing { return }
        isPublishing = true
        defer { isPublishing = false }
        // 送る直前にも確かめる（確認ダイアログを出している間に状態が変わる経路を塞ぐ）
        guard await userIdStore.ensureConfirmedUserId() else {
            showUserIdNotConfirmed = true
            return
        }
        do {
            let userId = userIdStore.regenerateUserIdIfNeeded()
            // 認証必須エンドポイントのため、トークン未取得なら先に発行する
            // 発行に失敗した場合は missingAuthToken に丸めず、実エラーをそのまま表示する
            if AzukiApi.shared.hasValidAccessToken() == false {
                try await AzukiApi.shared.authenticate(userId: userId)
            }
            // 現在のニックネームをサーバーへ反映（空文字＝匿名）
            try await AzukiApi.shared.updateNickname(userId: userId, nickname: authorNickname)

            // 末尾の空白・改行を正規化してから公開内容を組み立てる
            pack.name = pack.name.trimTrailSpacesAndNewlines
            pack.memo = pack.memo.trimTrailSpacesAndNewlines

            let dto = pack.exportRepresentation()
            let itemCount = pack.child.reduce(0) { $0 + $1.child.count }
            // アプリ対応言語(ja/en)ではなくデバイス本来のロケールを登録する
            let locale = devicePreferredLanguageCode()

            let publishedRef = try await AzukiApi.shared.publishPack(
                userId: userId,
                sourcePackId: pack.id,
                dto: dto,
                locale: locale,
                searchText: buildPublishSearchText(),
                groupCount: pack.child.count,
                itemCount: itemCount,
                totalWeight: pack.needWeight
            )
            // 公開成功をローカルにも記録し、パックセルに「公開中」バッジを出せるようにする
            pack.publishedId = publishedRef.publishedId
            GALogger.log(.feature_use(name: "public_pack", source: "pack_edit", detail: "publish"))
            GALogger.log(.public_pack_result(action: "publish", isSuccess: true, itemCount: itemCount,
                                             errorDomain: nil, errorCode: nil, message: nil))
            publishResultMessage = String(localized: "publish.success")
        } catch let apiError as AzukiAPIError {
            let info = publicPackErrorInfo(apiError)
            GALogger.log(.public_pack_result(action: "publish", isSuccess: false, itemCount: nil,
                                             errorDomain: info.domain, errorCode: info.code, message: info.message))
            publishResultMessage = apiError.errorDescription
                ?? String(localized: "network.seems.down.please.try.again")
        } catch {
            let info = publicPackErrorInfo(error)
            GALogger.log(.public_pack_result(action: "publish", isSuccess: false, itemCount: nil,
                                             errorDomain: info.domain, errorCode: info.code, message: info.message))
            publishResultMessage = String(localized: "network.seems.down.please.try.again")
        }
        showPublishResult = true
    }

    /// 検索用テキスト（name・memo・グループ名・アイテム名・タグを連結）
    /// 「タグ式グループ」はアプリが付けた名前なので、検索対象に含めない
    private func buildPublishSearchText() -> String {
        var parts: [String] = [pack.name, pack.memo]
        for group in pack.child {
            if group.id != pack.tagModeGroupID {
                parts.append(group.name)
                parts.append(group.memo)
            }
            for item in group.child {
                parts.append(item.name)
                parts.append(item.memo)
            }
        }
        // タグ名でも探せるようにする（同じタグは1回だけ）
        parts.append(contentsOf: pack.allTags)
        return parts.filter { $0.isEmpty == false }.joined(separator: " ")
    }

    /// Packを.packlinファイルにして共有(Export)する
    private func exportPack() {
        do {
            cleanupShareResource()

            let dto = pack.exportRepresentation()
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted]
            let data = try encoder.encode(dto)
            // ファイル名を使用可能文字に制限する
            let fileName = sanitizedFileName(from: pack.name.isEmpty
                                             ? pack.id : pack.name )
            let fileURL = FileManager.default.temporaryDirectory
                .appendingPathComponent(fileName)
                .appendingPathExtension(PACK_FILE_EXTENSION)

            try data.write(to: fileURL, options: [.atomic])

            shareURL = fileURL
            isPresentingShare = true
        } catch {
            // パック書き出し失敗をAnalyticsへ送り、共有導線の問題分析に使う
            logError(error, domain: "pack_export", message: "パック書き出し失敗")
        }
    }
    /// 一時共有ファイルを削除する
    private func cleanupShareResource() {
        defer {
            shareURL = nil
            isPresentingShare = false
        }

        guard let shareURL else { return }
        try? FileManager.default.removeItem(at: shareURL)
    }
    /// ファイル名を使用可能文字に制限する
    ///    shortUUIDをURLセーフにしたが、さらに念の為
    private func sanitizedFileName(from name: String) -> String {
        let base = "Pack_" + name.trimmingCharacters(in: .whitespacesAndNewlines)
        let invalidCharacters = CharacterSet(charactersIn: "\\/:?%*|\"<>\n")
        let components = base.components(separatedBy: invalidCharacters)
        let sanitized = components.joined(separator: "-")
            .replacingOccurrences(of: " ", with: "_")
        return sanitized.isEmpty ? "Pack_unnamed" : sanitized
    }
}
