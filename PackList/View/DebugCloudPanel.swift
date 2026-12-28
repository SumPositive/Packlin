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
    @EnvironmentObject private var externalInbox: ExternalPackInbox
    // 設定は閲覧用の一時ストアの外で、歯車をタップしたときだけ開く
    @State private var showsSettings = false
    @AppStorage(AppStorageKey.fontScale) private var fontScale: FontScale = .default
    private let sync = DebugCloudSync.shared

    func body(content: Content) -> some View {
        Group {
            // 起動時の確認が終わってから閲覧専用に切り替える
            if sync.showsReadOnly {
                // 未取得でも同期パネルへ遷移せず、端末内のコピーで再試行できるようにする
                CloudBrowser(preview: sync.preview, refresh: refresh)
                    .id(sync.preview?.tag)
                    // 毎回クロージャを作らず、設定シートのBindingを渡す
                    .environment(\.cloudSettingsPresented, $showsSettings)
                    // 閲覧専用のコピーは自動確認中もスクロールできる
                    .disabled(sync.switching)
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
                // 編集権の確認中も画面とシートの状態を残す
                .disabled(sync.blocksEditing)
            }
        }
        // オフラインで両方を残した場合と、通常の競合で退避した場合だけ知らせる
        .alert(item: Binding(
            get: { phase == .active && !sync.locked && !sync.busy ? sync.notice : nil },
            set: { sync.notice = $0 }
        )) { notice in
            switch notice {
            case .keptBoth:
                return Alert(title: Text("一部の変更が重複したため、両方の内容を残しました"),
                             dismissButton: .default(Text("OK")))
            case .cloud:
                return Alert(title: Text("iCloudのデータを反映しました"),
                             message: Text("この端末の内容をバックアップしました。「設定」→「iCloud同期」からファイルに保存し、設定から読み込めます"),
                             dismissButton: .default(Text("OK")))
            }
        }
        .onChange(of: sync.session != nil && UsagePlanStore.shared.plan == .plus, initial: true) { _, enabled in
            if enabled { sync.watchNetwork() }
        }
        .onChange(of: sync.networkDown) { _, down in
            // 復旧後は編集権を確認してから保存する
            guard !down, phase == .active else { return }
            if sync.locked {
                Task { await sync.run(.resume, context: context, history: history) }
            } else {
                sync.requestSave(context: context, history: history)
            }
        }
        // 閲覧終了時に設定シートの表示状態を持ち越さない
        .onChange(of: sync.locked) { _, locked in
            if !locked { showsSettings = false }
        }
        .onChange(of: phase, initial: true) { _, current in
            sync.phaseChanged(current, navigation: navigation, context: context, history: history)
        }
        // 閲覧専用・同期中には取り込み画面を開かず、編集可能になってから一度だけ戻す
        .onChange(of: phase == .active && !sync.blocksImports && externalInbox.suspendedRequest != nil,
                  initial: true) { _, canResume in
            guard canResume else { return }
            if externalInbox.reply != nil || externalInbox.file != nil {
                // 同期中に別の回答を開いた場合は、その受け取りを優先する
                externalInbox.suspendedRequest = nil
            }
            externalInbox.showingFile = true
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

    // 編集権のない端末内だけの変更を、「見るだけ」と同じ大きさのヘッダーで区別する
    private var offlineHeader: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Label("オフライン編集中・同期待ち", systemImage: "icloud.slash")
                    .font(.subheadline.bold())
                Text(sync.preview?.heldByOther == true ? "他の端末の編集が終わると同期します" : "通信が戻ると変更をまとめます")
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
                "アプリに戻ったときは、編集権の確認が終わるまで編集をお待ちください。他の端末で編集中の場合は「見るだけ」になります"
            ], systemImage: "arrow.left.arrow.right"),
            HelpTextSection(title: "見るだけ", paragraphs: [
                "画面に赤い枠が出ている間は、変更しても保存されません",
                "編集するには、他の端末でホーム画面に戻ってから、この端末で「更新」をタップします",
                "同期の状態は「設定」→「iCloud同期」で確認できます",
                "サインアウト中は元のApple Accountにサインインして「更新」をタップします。同期をやめる場合は「この端末だけで使う」を選びます"
            ], systemImage: "eye"),
            HelpTextSection(title: "この端末で編集を強行する", paragraphs: [
                "他の端末を操作できず、その端末のロックをiCloudで確認できたときだけ使います。サインアウト中は強行できません",
                "iCloudに最後に保存された内容から編集を始めます。他の端末の未送信の変更は引き継げません"
            ], systemImage: "exclamationmark.triangle"),
            HelpTextSection(title: "編集中にオフラインになったら", paragraphs: [
                "変更はこの端末に残ります。保存が終わるまで他の端末での編集はお控えください",
                "編集権がこの端末にあれば、通信が戻ると変更を保存します。他の端末に編集権が移った場合は、端末の変更を退避してiCloudの内容を優先します"
            ], systemImage: "icloud.slash"),
            HelpTextSection(title: "通信できないときに編集すると", paragraphs: [
                "「オフラインで編集を始める」を選んだ場合だけ、通信が戻り編集権を取得したときに、この端末とiCloudの変更を自動でまとめます",
                "同じ項目を別々の内容に変更すると、両方を残すためにアイテムやパックが複製されることがあります。削除と編集が重なると、編集した内容が残ります",
                "保存結果が分からないまま別の端末に切り替わった場合は、この端末の内容をバックアップしてiCloudの内容を優先します"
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
            case .disconnect: "編集中の場合は保存してから編集権を返します。「見るだけ」で未送信の変更が残っている場合は、端末にバックアップして解除します"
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
                        if !sync.busy && !sync.signInRequired && !sync.canStartOffline && sync.preview == nil {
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
                        Text("通信が戻り、他の端末の編集が終わると両方の変更を自動でまとめます")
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
                // 未サインイン時はクラウドへの保存を伴う解除を求めない
                if sync.canUseLocalOnly {
                    Section { CloudLocalOnlyButton(context: context) }
                } else if sync.session != nil && !sync.offlineEditing {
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
                      case .abandon: sync.abandon(context: context)
                      }
                  }, secondaryButton: .cancel(Text("cancel")))
        }
    }

    private func run(_ action: DebugCloudSync.Action) {
        Task { await sync.run(action, context: context, history: history) }
    }
}

// 閲覧用の一時ストアの外に置き、端末に保存済みのパックを退避する
private struct CloudLocalOnlyButton: View {
    let context: ModelContext
    @State private var confirming = false
    @State private var backupError: String?
    private let sync = DebugCloudSync.shared

    var body: some View {
        // 退避できないときは閲覧画面にも失敗の理由を示す
        if let backupError {
            Text(backupError).font(.footnote).foregroundStyle(.red)
        }
        Button("この端末だけで使う") { confirming = true }
            .alert("この端末のiCloud同期を解除しますか？", isPresented: $confirming) {
                Button("同期を解除して編集する", role: .destructive) {
                    sync.abandon(context: context, afterSignOut: true)
                    if sync.canUseLocalOnly, let message = sync.message {
                        backupError = "バックアップできなかったため同期を解除しませんでした。\(message)"
                    }
                }
                Button("cancel", role: .cancel) {}
            } message: {
                Text("この端末に保存済みのパックをバックアップし、そのまま編集できるようにします。「見るだけ」での変更は残りません。iCloudのデータや編集権は変更されず、再サインインしても自動では同期しません")
            }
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
                Text("この端末のパックを編集します。再接続後にiCloudと変更をまとめます。同じ項目を別々に変更すると、両方が残ることがあります")
            } else if sync.offlineEditing {
                Text("この端末の変更とiCloudに保存された内容をまとめます。他の端末の未送信の変更は引き継げません")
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

    @Environment(\.cloudSettingsPresented) private var cloudSettingsPresented
    @State private var openSettingsAfterHelp = false

    // 他端末のロックを確認できたときだけ強行操作を有効にする
    private var canTakeOver: Bool {
        let sync = DebugCloudSync.shared
        return preview?.heldByOther == true && sync.message == nil && !sync.busy && !sync.canStartOffline
    }

    // 説明は常に読めるようにし、実行できる操作の説明をボタンの直前に置く
    private var browserHelpSections: [HelpTextSection] {
        guard refresh != nil else {
            return [
                HelpTextSection(title: "見るだけ", paragraphs: [
                    "同期を始める前に、iCloudに保存されたパックを確認できます"
                ], systemImage: "eye"),
                HelpTextSection(title: "通常との違い", paragraphs: [
                    "チェックや個数を変えても保存されません。「戻る」をタップすると変更は取り消されます"
                ], systemImage: "info.circle")
            ]
        }

        let sync = DebugCloudSync.shared
        let reason: String
        if sync.signInRequired {
            reason = "iCloudへのサインインを確認できませんでした。元のアカウントでサインインするか、同期を解除してください"
        } else if sync.canStartOffline {
            reason = "通信できないため、他の端末で編集中かどうかを確認できません"
        } else if canTakeOver {
            reason = "他の端末で編集中か、最後の保存が終わっていません"
        } else {
            reason = "編集権を確認できません。iCloudからサインアウトしている場合は、再サインインするか同期を解除してください"
        }
        var sections = [
            HelpTextSection(title: "なぜ「見るだけ」なの？", paragraphs: [
                reason + "。赤い枠の中でチェックや個数を変えても保存されません"
            ], systemImage: "eye")
        ]
        if canTakeOver {
            sections.append(HelpTextSection(title: "他の端末から切り替える", paragraphs: [
                "他の端末でモチメモを開き、ホーム画面に戻って保存を待ちます。この端末でヘルプを閉じ、「更新」をタップします"
            ], systemImage: "arrow.left.arrow.right"))
        } else {
            sections.append(HelpTextSection(title: "同期を続けるには", paragraphs: [
                "1. 通信状態と、端末の「設定」でApple Accountを確認します\n2. サインアウトしていたら、同期に使っていたアカウントでサインインします\n3. モチメモに戻り、ヘルプを閉じて「更新」をタップします"
            ], systemImage: "arrow.clockwise"))
        }

        let local = HelpTextSection(title: "同期をやめてこの端末で編集する", paragraphs: [
            sync.canUseLocalOnly
                ? "「この端末だけで使う」をタップし、確認画面で「同期を解除して編集する」を選びます"
                : "モチメモの「設定」→「iCloud同期」から「この端末の同期を解除」を選びます。「この端末だけで使う」が表示された場合はそちらを選びます",
            "端末に保存済みのパックは残ります。解除後の変更は他の端末に反映されません"
        ], systemImage: "icloud.slash")
        let takeover = HelpTextSection(title: "この端末で編集を強行する", paragraphs: [
            "他の端末が故障したなど、そちらで保存を終えられないときの操作です。iCloudに最後に保存された内容から編集を始めます。他の端末の未送信の変更は引き継げません",
            canTakeOver
                ? "他の端末で編集を続けていないことを確認してから、下のボタンをタップします"
                : "「更新」で他の端末のロックを確認できたときに、このヘルプにボタンが表示されます。サインアウト中は強行できません"
        ], systemImage: "exclamationmark.triangle")
        // 強行できない場合は、解除手順の前にボタンが表示されない理由を説明する
        sections += canTakeOver || sync.canStartOffline ? [local, takeover] : [takeover, local]
        if sync.canStartOffline {
            sections.append(HelpTextSection(title: "同期を続けたまま今すぐ編集する", paragraphs: [
                "「オフラインで編集を始める」を選ぶと、再接続後に両方の変更をまとめます。同じ項目を別々に変更すると、両方が残ったり削除した項目が戻ったりすることがあります"
            ], systemImage: "pencil"))
        }
        return sections
    }

    private var recoveryFooter: AnyView? {
        let sync = DebugCloudSync.shared
        if sync.canUseLocalOnly {
            // 閲覧用のコピーではなく、親の保存データをバックアップする
            return AnyView(CloudLocalOnlyButton(context: sourceContext).buttonStyle(.bordered))
        }
        if sync.canStartOffline || canTakeOver {
            return AnyView(
                CloudTakeoverButton(preview: preview) { action in
                    pendingTakeover = action
                    showsHelp = false
                }
                .buttonStyle(.bordered)
                .padding(.top, 4)
            )
        }
        guard cloudSettingsPresented != nil, !sync.busy else { return nil }
        // 原因が不明でも、パック一覧に戻らず同期設定へ進める
        return AnyView(Button("モチメモの設定を開く") {
            openSettingsAfterHelp = true
            showsHelp = false
        }.buttonStyle(.bordered))
    }

    // 確認後はヘルプが閉じてから、実データを管理する親画面で切り替える
    @ViewBuilder
    private var helpButton: some View {
        let button = HelpQuestionButton(accessibilityLabel: "「見るだけ」のヘルプ") { showsHelp = true }
        if let refresh {
            button.sheet(isPresented: $showsHelp, onDismiss: {
                // ヘルプと設定のシートが同時に開かないようにする
                if openSettingsAfterHelp {
                    openSettingsAfterHelp = false
                    cloudSettingsPresented?.wrappedValue = true
                    return
                }
                guard let action = pendingTakeover else { return }
                pendingTakeover = nil
                refresh(action)
            }) {
                // 画面名と閉じるボタンはスクロール中もヘッダーに残す
                ScreenHelpSheet(page: .sections("見るだけ", browserHelpSections, footer: recoveryFooter))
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
                    // 詳しい復帰手順は「？」で確認できる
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
            // 設定を開けなくても再サインインと端末だけの利用を選べるようにする
            if refresh != nil && DebugCloudSync.shared.canUseLocalOnly {
                VStack(spacing: 6) {
                    Text("同期を続けるには、元のApple Accountにサインインして「更新」をタップしてください")
                        .font(.footnote)
                    CloudLocalOnlyButton(context: sourceContext).buttonStyle(.bordered)
                }
                .padding(8)
            }
            if let library {
                PackNavigationView(isCloudPreview: true)
                    .modelContainer(library.container)
                    .environmentObject(library.history)
                    .environmentObject(library.navigation)
            } else if failed {
                ContentUnavailableView("パックを表示できません", systemImage: "icloud.slash")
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
