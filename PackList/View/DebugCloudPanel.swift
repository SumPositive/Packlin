#if DEBUG
// 同期に参加した端末だけを対象に、編集画面と読み取り専用の一覧を切り替える
import SwiftUI
import SwiftData

struct DebugCloudGate: ViewModifier {
    @Environment(\.modelContext) private var context
    // 複数ウインドウではアプリ全体がバックグラウンドになってから解放する
    let phase: ScenePhase
    @EnvironmentObject private var history: UndoStackService
    @EnvironmentObject private var navigation: NavigationStore
    // 設定は閲覧用の一時ストアの外で、歯車をタップしたときだけ開く
    @State private var showsSettings = false
    @State private var showsChecking = false
    @AppStorage(AppStorageKey.fontScale) private var fontScale: FontScale = .default
    private let sync = DebugCloudSync.shared

    // バックグラウンドでの保存時間を、復帰時の表示待ち時間に含めない
    private var checking: Bool {
        phase == .active && (sync.applyingMerge || (sync.locked && (sync.busy || sync.editorSuspended)))
    }

    func body(content: Content) -> some View {
        Group {
            if sync.locked && !sync.editorSuspended {
                // 未取得でも同期パネルへ遷移せず、端末内のコピーで再試行できるようにする
                CloudBrowser(preview: sync.preview, refresh: refresh)
                    .id(sync.preview?.tag)
                    // 毎回クロージャを作らず、設定シートのBindingを渡す
                    .environment(\.cloudSettingsPresented, $showsSettings)
                    .disabled(sync.busy)
                    .allowsHitTesting(!sync.busy)
                    .accessibilityHidden(sync.busy)
                    .overlay {
                        if showsChecking && checking {
                            ZStack {
                                Color(uiColor: .systemBackground)
                                    .opacity(sync.preview == nil ? 1 : 0.65)
                                    .ignoresSafeArea()
                                checkingCloud
                            }
                        }
                    }
                    .sheet(isPresented: $showsSettings) {
                        SettingView(syncOnly: true)
                            .appFontScale(fontScale)
                            .presentationDetents([.medium, .large])
                            .opaqueSheetBackground()
                            .presentationDragIndicator(.visible)
                    }
            } else {
                // 編集権の確認中は一覧を作り直さず、スクロール位置や絞り込みを保つ
                VStack(spacing: 0) {
                    // プレミアム限定のため広告バナーは出ない。画面の一番上に並べる
                    if sync.offlineEditing { offlineHeader }
                    content
                }
                    .disabled(sync.locked || sync.applyingMerge)
                    .allowsHitTesting(!sync.locked && !sync.applyingMerge)
                    .accessibilityHidden(sync.locked || sync.applyingMerge)
                    .overlay {
                        if showsChecking && checking { checkingCloud }
                    }
            }
        }
        // 操作はすぐに止め、短時間で確認が終わったときは表示だけ省く
        .task(id: checking) {
            showsChecking = false
            guard checking else { return }
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            guard !Task.isCancelled, checking else { return }
            showsChecking = true
        }
        // オフライン編集で両方の内容を残した場合だけ知らせる
        .alert("一部の変更が重複したため、両方の内容を残しました", isPresented: Binding(
            get: { sync.showMergeNotice && phase == .active && !sync.locked && !sync.busy },
            set: { if !$0 { sync.showMergeNotice = false } }
        )) { Button("OK", role: .cancel) {} }
        .onChange(of: sync.session != nil && UsagePlanStore.shared.plan == .plus, initial: true) { _, enabled in
            if enabled { sync.watchNetwork() }
        }
        .onChange(of: sync.networkDown) { _, down in
            if !down && sync.offlineEditing { sync.requestSave(context: context, history: history) }
        }
        // 閲覧終了時に設定シートの表示状態を持ち越さない
        .onChange(of: sync.locked) { _, locked in
            if !locked { showsSettings = false }
        }
        .onChange(of: phase, initial: true) { _, current in
            sync.phaseChanged(current, navigation: navigation, context: context, history: history)
        }
        .onChange(of: UsagePlanStore.shared.plan == .plus) { _, enabled in
            // 起動後にプレミアムが確定したときも編集権を確認する
            if enabled { sync.phaseChanged(phase, navigation: navigation, context: context, history: history) }
        }
        .task(id: phase == .active && sync.editing && UsagePlanStore.shared.plan == .plus) {
            while !Task.isCancelled && phase == .active && sync.editing && UsagePlanStore.shared.plan == .plus {
                do { try await Task.sleep(for: .seconds(45)) } catch { return }
                sync.requestSave(context: context, history: history)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave, object: context)) { _ in
            sync.requestSave(context: context, history: history, delayed: true)
        }
        .onChange(of: navigation.path.isEmpty) { _, atPackList in
            // パック一覧に戻ったら入力待ち時間を省いて送信する
            if atPackList { sync.requestSave(context: context, history: history) }
        }
    }

    // 更新失敗時はそのまま閲覧を続け、詳細は設定にだけ表示する
    private func refresh(_ action: DebugCloudSync.Action) {
        guard !sync.busy else { return }
        Task {
            await sync.run(action, context: context, history: history)
            if sync.editing && !sync.locked { navigation.resetAfterCloudReplacement() }
        }
    }

    // 手動更新とフォアグラウンド復帰で同じ確認表示を使う
    private var checkingCloud: some View {
        ProgressView("iCloudを確認中")
            .padding()
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    // 編集権のない端末内だけの変更を、「見るだけ」と同じ大きさのヘッダーで区別する
    private var offlineHeader: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Label("オフライン編集中・同期待ち", systemImage: "icloud.slash")
                    .font(.subheadline.bold())
                Text("通信が戻ると自動で同期します")
                    .font(.caption)
            }
            Spacer(minLength: 4)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.orange.opacity(0.18))
    }
}

struct DebugCloudPanel: View {
    @Environment(\.modelContext) private var context
    @EnvironmentObject private var history: UndoStackService
    @State private var confirmation: Request?
    private let sync = DebugCloudSync.shared

    // 端末内の保存とiCloudへの反映を分けて案内する
    private var syncHelp: some View {
        ScreenHelpSheet(page: .sections("iCloud同期", [
            HelpTextSection(title: "1人で使う", paragraphs: [
                "同じApple AccountでサインインしたiPhoneやiPadの間で、パックを同期します",
                "1人で端末を切り替えて使うための機能です。同時に編集したり、複数人で共有したりはできません"
            ], systemImage: "person"),
            HelpTextSection(title: "交互に使う", paragraphs: [
                "編集できるのは、いつも1台だけです",
                "1. 今使っている端末でホーム画面に戻ります\n2. 別の端末でモチメモを開くと、そのまま編集できます",
                "両方で開いたままにすると、後から開いた端末は「見るだけ」になります"
            ], systemImage: "arrow.left.arrow.right"),
            HelpTextSection(title: "見るだけ", paragraphs: [
                "画面に赤い枠が出ている間は、変更しても保存されません",
                "編集するには、他の端末でホーム画面に戻ってから、この端末で「更新」をタップします",
                "同期の状態は「設定」→「iCloud同期」で確認できます"
            ], systemImage: "eye"),
            HelpTextSection(title: "編集中にオフラインになったら", paragraphs: [
                "変更はこの端末に残ります。iCloudに保存されるまで、他の端末は「見るだけ」のままです",
                "通信が戻ったら、この端末でモチメモを開いてからホーム画面に戻ると、iCloudに保存されます"
            ], systemImage: "icloud.slash"),
            HelpTextSection(title: "通信できないときに編集すると", paragraphs: [
                "「オフラインで編集を始める」で編集すると、他の端末でも同時に編集できてしまいます。両方で同じところを変えると、同期したときにアイテムが2つになったり、消したアイテムが戻ったりします"
            ], systemImage: "exclamationmark.triangle"),
            HelpTextSection(title: "バックアップのすすめ", paragraphs: [
                "iCloud同期では、うっかり消したパックは他の端末からも消えます",
                "大きく変更する前や定期的に、「設定」→「全パックを書き出す（バックアップ）」でファイルに保存しておくと安心です"
            ], systemImage: "externaldrive")
        ]), isPushed: true)
    }

    // 全件の送信・置き換えと端末だけの切断を区別する
    private enum Request: String, Identifiable {
        case start = "この端末から同期を開始"
        case take = "この端末で編集する"
        case disconnect = "この端末の同期を解除"
        case abandon = "保存せずに同期を解除"
        var id: String { rawValue }
        var detail: String {
            switch self {
            case .start: "この端末の全パックを自分のiCloudに保存します"
            case .take: "この端末のパックを退避し、iCloudの内容に置き換えます。編集中は他端末からの変更を防ぎます"
            case .abandon: "iCloudに保存できないまま同期をやめます。この端末のパックはそのまま残りますが、未保存の変更はiCloudに送られません。他端末は「この端末で編集を強行する」で編集を再開できます"
            case .disconnect: "編集中の場合は保存してから編集ロックを解除します。同期をやめた後は、この端末のデータだけで編集を続けます"
            }
        }
    }

    var body: some View {
        List {
            if UsagePlanStore.shared.plan == .plus {
                Section {
                    if sync.offlineEditing {
                        Label("オフライン編集中・同期待ち", systemImage: "icloud.slash")
                    } else if sync.locked || sync.preview?.heldByOther == true {
                        Label("見るだけ", systemImage: "lock.fill")
                    } else if sync.editing {
                        Label("この端末で編集中", systemImage: "icloud")
                    } else {
                        Label("同期オフ", systemImage: "icloud.slash")
                    }
                    if sync.busy { ProgressView() }
                    if let message = sync.message {
                        Text(message).foregroundStyle(.orange)
                        // 再発時に処理の段階とエラー番号を確認できるようにする
                        if let diagnostic = sync.diagnostic {
                            Text(verbatim: diagnostic).font(.caption).foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                    if sync.locked {
                        // 起動直後にiCloudから一覧を取得できない場合も開始できる
                        if sync.canStartOffline && sync.preview?.heldByOther != true {
                            CloudTakeoverButton(preview: nil, perform: run)
                        }
                        if !sync.busy && !sync.canStartOffline && sync.preview == nil {
                            Text("編集権を確認できるまで編集を停止しています。通信環境を確認し、再確認してください")
                                .font(.subheadline)
                        }
                        if sync.preview?.heldByOther != true {
                            Button("再確認して編集を再開") { run(.resume) }
                        }
                    } else if sync.editing {
                        if sync.offlineEditing, let preview = sync.preview, preview.heldByOther {
                            CloudTakeoverButton(preview: preview, perform: run)
                        }
                        if sync.releaseFailed && !sync.offlineEditing {
                            Text("保存を確認できなかったため、他の端末では編集できません。「今すぐ同期」が終わったら、ホーム画面に戻ってください")
                                .font(.subheadline)
                        }
                        if let date = sync.lastSaved {
                            LabeledContent("最終保存", value: date.formatted())
                        }
                        Button("今すぐ同期") { run(.sync) }
                    } else {
                        if sync.preview?.heldByOther != true {
                            Button("iCloudの状態を確認") { run(.inspect) }
                        }
                        if sync.emptyAccount != nil {
                            Button(Request.start.rawValue) { confirmation = .start }
                        }
                    }
                } header: {
                    Text(verbatim: "DEBUG")
                } footer: {
                    if sync.offlineEditing {
                        Text("通信が戻り、他端末の編集が終わると自動で同期します。同期が完了するまで、この端末の変更は他端末に反映されません")
                    } else if sync.editing && !sync.locked {
                        Text("ホーム画面に戻ると自動で保存し、他の端末で編集できるようになります")
                    } else if !sync.locked && sync.preview?.heldByOther != true {
                        Text("1人で複数の端末を切り替えて使えます。編集は1台ずつです")
                    }
                }
                if !sync.editing, let preview = sync.preview {
                    Section {
                        // 遠隔では編集中と通信障害を判別できないため、両方を案内する
                        if preview.heldByOther {
                            let device = preview.device.isEmpty ? "他の端末" : preview.device
                            Label("別の端末でロック中", systemImage: "lock.fill").font(.headline)
                            Text("「\(device)」で編集中か、iCloudへの保存が終わっていません。今は「見るだけ」です")
                            VStack(alignment: .leading, spacing: 8) {
                                Text("ロックを解除するには").font(.headline)
                                Text("1. 「\(device)」を通信できる状態にして、モチメモを開きます")
                                Text("2. 「\(device)」でホーム画面に戻ります")
                                Text("3. この端末で下のボタンをタップします")
                                Text("解除されないときは、「\(device)」のモチメモで「設定」→「iCloud同期」を開き、エラーを確認してください")
                            }
                            .font(.subheadline)
                            Button(sync.locked ? "再確認して編集を再開" : "ロックを再確認") {
                                run(sync.locked ? .resume : .inspect)
                            }
                            // 初めて同期する端末からも、操作できない端末のロックを引き継げる
                            CloudTakeoverButton(preview: preview, perform: run)
                        }
                        if let date = preview.date {
                            LabeledContent("最終保存", value: date.formatted())
                        }
                        LabeledContent("plan.packs", value: preview.snapshot.packs.count.formatted())
                        if !preview.heldByOther && !sync.locked {
                            Button(Request.take.rawValue) { confirmation = .take }
                        }
                    }
                    // 同期に参加する前も、同じ閲覧画面で内容を確認できる
                    if !sync.locked {
                        Section {
                            NavigationLink {
                                CloudBrowser(preview: preview)
                                    .toolbar(.hidden, for: .navigationBar)
                            } label: {
                                Label("パックを見るだけ", systemImage: "eye")
                            }
                        }
                    }
                }
                if sync.session != nil && !sync.offlineEditing {
                    Section {
                        Button(Request.disconnect.rawValue, role: .destructive) { confirmation = .disconnect }
                        // 保存と解除に失敗した後だけ、iCloudを通さずに解除できる
                        if sync.editing && sync.releaseFailed {
                            Button(Request.abandon.rawValue, role: .destructive) { confirmation = .abandon }
                        }
                    }
                }
                if !sync.backups.isEmpty {
                    Section {
                        ForEach(sync.backups, id: \.self) { file in
                            ShareLink(item: file) {
                                Label(file.lastPathComponent, systemImage: "square.and.arrow.up")
                                    .font(.footnote)
                            }
                        }
                    } header: {
                        Text("切り替え前のバックアップ")
                    } footer: {
                        Text("ファイルに保存すると、設定から読み込めます")
                    }
                }
            } else {
                Text("combine.premium")
            }
        }
        .disabled(sync.busy)
        .interactiveDismissDisabled(sync.switching)
        .navigationBarBackButtonHidden(sync.switching)
        .sheetContentBackground()
        .navigationTitle("iCloud同期")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // 閲覧中も同じ画面から端末の切り替え方を確認できるようにする
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink {
                    syncHelp
                } label: {
                    Image(systemName: "questionmark.circle").imageScale(.large)
                }
                .accessibilityLabel(Text("screen.help"))
            }
        }
        .task {
            if sync.session == nil { await sync.run(.inspect, context: context, history: history) }
        }
        .alert(item: $confirmation) { request in
            Alert(title: Text(request.rawValue), message: Text(request.detail),
                  primaryButton: .default(Text(request.rawValue)) {
                      switch request {
                      case .start: run(.start)
                      case .take: run(.take)
                      case .disconnect: run(.stop)
                      case .abandon: sync.abandon()
                      }
                  }, secondaryButton: .cancel(Text("cancel")))
        }
    }

    private func run(_ action: DebugCloudSync.Action) {
        Task { await sync.run(action, context: context, history: history) }
    }
}

// 確認を開いた時点の版を保持し、同意した操作だけを実行する
private struct CloudTakeoverButton: View {
    let preview: DebugCloudSync.Preview?
    let perform: (DebugCloudSync.Action) -> Void
    @State private var confirmation: DebugCloudSync.Action?
    private let sync = DebugCloudSync.shared

    // 通信できないときは、他端末の編集権を変更しない
    var body: some View {
        Button(sync.canStartOffline ? "オフラインで編集を始める" : "この端末で編集を強行する", role: .destructive) {
            if sync.canStartOffline {
                confirmation = .beginOffline
            } else if let preview {
                confirmation = .takeOver(account: preview.account, tag: preview.tag)
            }
        }
        .disabled(sync.busy)
        .alert(confirmation == .beginOffline ? "オフラインで編集しますか？" : "この端末で編集を強行しますか？", isPresented: Binding(
            get: { confirmation != nil },
            set: { if !$0 { confirmation = nil } }
        ), presenting: confirmation) { action in
            Button(action == .beginOffline ? "編集を始める" : "編集を強行する", role: .destructive) { perform(action) }
            Button("cancel", role: .cancel) {}
        } message: { action in
            if action == .beginOffline {
                Text("この端末に保存されたパックを使います。他端末の編集は止められません。再接続後に両方の変更をまとめます")
            } else if sync.offlineEditing {
                Text("この端末の変更とiCloudに保存された内容をまとめます。他端末の未同期の変更は引き継げません")
            } else {
                Text("iCloudに最後に保存された内容で編集を始めます。他端末の未同期の変更は引き継がれません")
            }
        }
    }
}

// 閲覧中の変更とUndo履歴は、この画面専用のメモリ内に閉じ込める
@MainActor
final class CloudPreviewLibrary {
    let container: ModelContainer
    let history = UndoStackService()
    let navigation = NavigationStore()

    init(snapshot: DebugCloudSync.Snapshot) throws {
        let configuration = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        container = try ModelContainer(for: M1Pack.self, M2Group.self, M3Item.self, configurations: configuration)
        let context = container.mainContext
        try history.installCloudSnapshot(snapshot, in: context)
        context.undoManager = UndoStackManager(context: context, history: history)
    }
}

// 赤枠と説明はパックからアイテム詳細へ進んでも表示する
private struct CloudBrowser: View {
    // iCloudから取得できなければ実データを直接操作せず、端末内の内容を複製する
    let preview: DebugCloudSync.Preview?
    @Environment(\.modelContext) private var sourceContext
    @EnvironmentObject private var sourceHistory: UndoStackService
    var refresh: ((DebugCloudSync.Action) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var library: CloudPreviewLibrary?
    @State private var failed = false
    @State private var showsHelp = false
    @State private var pendingTakeover: DebugCloudSync.Action?
    @AppStorage(AppStorageKey.fontScale) private var fontScale: FontScale = .default

    // 同期中は端末を切り替える手順を同期設定のヘルプとそろえる
    private var browserHelp: String.LocalizationValue {
        if refresh == nil {
            return """
            **見るだけ**
            同期を始める前に、iCloudに保存されたパックを確認できます

            **通常との違い**
            チェックや個数を変えても保存されません。「戻る」をタップすると変更は取り消されます
            """
        }
        if DebugCloudSync.shared.canStartOffline {
            return """
            **なぜ「見るだけ」なの？**
            通信できないため、他の端末で編集中かどうかを確認できません

            **見るだけでできること**
            いつも通りパックを開いたり、チェックしたりできます。ただし、変更は保存されません

            **この端末で編集するには**
            通信が戻ったら、この端末で「更新」をタップします

            **今すぐ編集したいとき**
            下の「オフラインで編集を始める」で編集できます

            ご注意：他の端末でも同時に編集できてしまいます。両方で同じところを変えると、同期したときにアイテムが2つになったり、消したアイテムが戻ったりします
            """
        }
        if preview?.heldByOther != true || DebugCloudSync.shared.message != nil {
            return """
            **見るだけ**
            編集を始めるには、この端末で「更新」をタップします。同期の状態は「設定」→「iCloud同期」で確認できます

            **見るだけでできること**
            いつも通りパックを開いたり、チェックしたりできます。ただし、変更は保存されません
            """
        }
        return """
        **なぜ「見るだけ」なの？**
        他の端末で編集中のためです。編集できるのは、いつも1台だけです

        **見るだけでできること**
        いつも通りパックを開いたり、チェックしたりできます。ただし、変更は保存されません

        **この端末で編集するには**
        1. 他の端末でホーム画面に戻ります
        2. この端末で「更新」をタップします

        **他の端末を操作できないとき**
        他の端末が手元にない、通信できない、故障したなどで操作できないときは、下のボタンで強制的に編集を始められます

        ご注意：他の端末でiCloudに保存されていなかった変更は失われます
        """
    }

    // 通常の画面ヘルプと同じ位置に説明用のアイコンを並べる
    private var browserHelpSections: [HelpTextSection] {
        var sections = HelpTextSection.parse(String(localized: browserHelp))
        let icons = refresh == nil ? ["eye", "info.circle"] : ["eye", "info.circle", "arrow.clockwise", "exclamationmark.triangle"]
        for (index, icon) in zip(sections.indices, icons) {
            sections[index].systemImage = icon
        }
        return sections
    }

    private var takeoverFooter: AnyView? {
        let sync = DebugCloudSync.shared
        guard sync.canStartOffline || (preview?.heldByOther == true && sync.message == nil) else { return nil }
        return AnyView(
            CloudTakeoverButton(preview: preview) { action in
                pendingTakeover = action
                showsHelp = false
            }
            .buttonStyle(.bordered)
            .padding(.top, 4)
        )
    }

    // 確認後はヘルプが閉じてから、実データを管理する親画面で切り替える
    @ViewBuilder
    private var helpButton: some View {
        let button = HelpQuestionButton(accessibilityLabel: "「見るだけ」のヘルプ") { showsHelp = true }
        if let refresh {
            button.sheet(isPresented: $showsHelp, onDismiss: {
                guard let action = pendingTakeover else { return }
                pendingTakeover = nil
                refresh(action)
            }) {
                // 画面名と閉じるボタンはスクロール中もヘッダーに残す
                ScreenHelpSheet(page: .sections("見るだけ", browserHelpSections, footer: takeoverFooter))
                    .appFontScale(fontScale)
                    .opaqueSheetBackground()
                    .presentationDragIndicator(.visible)
            }
        } else {
            // 同期前のプレビューは設定シート内のナビゲーションで開く
            ScreenHelpButton(page: .sections("見るだけ", browserHelpSections), isInline: true)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    // 同期エラーは設定で確認できるため、ここでは理由を表示しない
                    HStack(spacing: 6) {
                        Label("見るだけ", systemImage: "eye")
                        helpButton
                    }
                    .font(.subheadline.bold())
                    // 閲覧の理由にかかわらず保存されないことを伝える
                    Text("変更しても保存されません")
                        .font(.caption)
                }
                Spacer(minLength: 4)
                if let refresh {
                    Button { refresh(.resume) } label: {
                        Label("更新", systemImage: "arrow.clockwise")
                            .font(.subheadline.bold())
                    }
                    .buttonStyle(.bordered)
                    .disabled(DebugCloudSync.shared.busy)
                } else {
                    Button("戻る") { dismiss() }
                        .font(.subheadline.bold())
                        .buttonStyle(.bordered)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color.red.opacity(0.12))
            if let library {
                PackNavigationView(isCloudPreview: true)
                    .modelContainer(library.container)
                    .environmentObject(library.history)
                    .environmentObject(library.navigation)
            } else if failed {
                ContentUnavailableView("パックを表示できません", systemImage: "icloud.slash")
            } else if refresh != nil && DebugCloudSync.shared.busy {
                // 同期中の進捗表示は親画面の遅延表示に一本化する
                Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .overlay {
            // 枠は画面操作を妨げない
            Rectangle().strokeBorder(.red, lineWidth: 3)
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .task(id: DebugCloudSync.shared.busy) {
            // 確認途中の古い内容は複製せず、更新後に必要な場合だけ閲覧用の一覧を作る
            guard library == nil, !DebugCloudSync.shared.busy else { return }
            do {
                let snapshot = try preview?.snapshot ?? sourceHistory.cloudSnapshot(sourceContext)
                library = try CloudPreviewLibrary(snapshot: snapshot)
            } catch {
                failed = true
            }
        }
    }
}
#endif
