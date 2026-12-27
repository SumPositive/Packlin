// ユーザーのAIに渡す依頼文と、回答の取り込みを一つのシートで扱う
import SwiftUI
import SwiftData
import UniformTypeIdentifiers

// 他のアプリから開いた回答は、作成・修正中のシートがあればそこへ戻す
@MainActor
final class ExternalPackInbox: ObservableObject {
    static let shared = ExternalPackInbox()
    // App Intentが画面より先に起動した場合も、回答は一度だけ渡す
    struct Reply {
        let pending: PacklinAIRequest
        let answer: String
    }
    @Published var reply: Reply?
    func receive(_ pending: PacklinAIRequest, answer: String) {
        reply = Reply(pending: pending, answer: answer)
        present()
    }

    @Published var file: URL?
    @Published var showingFile = false
    var isEditing = false

    #if DEBUG
    // iCloudの閲覧画面への切り替えをまたぐ間だけ、モデル本体を持たずに回答待ちを保つ
    struct SuspendedRequest {
        let packID: M1Pack.ID?
        let source: PackJsonDTO?
        let requestID: UUID?

        // 同期後のパックを取り直し、変更や削除があった修正依頼は再開しない
        func resolve(in context: ModelContext) throws -> M1Pack? {
            guard let id = packID else {
                guard source == nil, requestID == nil else { throw ExternalPack.Failure.reference }
                return nil
            }
            let descriptor = FetchDescriptor<M1Pack>(predicate: #Predicate { $0.id == id })
            guard let current = try context.fetch(descriptor).first,
                  requestID != nil, current.exportRepresentation() == source else {
                throw ExternalPack.Failure.reference
            }
            return current
        }
    }
    @Published var suspendedRequest: SuspendedRequest?
    #endif

    func open(_ url: URL) {
        file = url
        present()
    }

    // 別のシートが出ている間は根元のシートを表示できないため、その上に重ねる画面をアプリ側で用意する
    var makeOverlay: (() -> UIViewController)?
    private weak var overlay: UIViewController?
    private var presentation: Task<Void, Never>?

    private func present() {
        guard !isEditing, overlay == nil, presentation == nil else { return }
        presentation = Task { @MainActor in
            defer { presentation = nil }
            while !Task.isCancelled, !isEditing {
                // 根元の画面だけが出ているとき（起動直後を含む）は通常のシートで開く
                guard let top = UIApplication.topMostViewController(), top.presentingViewController != nil,
                      let makeOverlay else {
                    showingFile = true
                    return
                }
                // アラートや共有画面の上には重ねられないので、閉じるまで待つ
                let isBusy = top.isBeingPresented || top.isBeingDismissed || top is UIAlertController
                    || top is UIActivityViewController || top is UIDocumentPickerViewController
                if !isBusy {
                    let controller = makeOverlay()
                    overlay = controller
                    top.present(controller, animated: true)
                    return
                }
                try? await Task.sleep(for: .milliseconds(300))
            }
        }
    }
}

// 別のシートに重ねるときも、根元から開いたときと同じ配色・文字サイズ・前面復帰の通知を渡す
struct ExternalPackOverlay: View {
    @AppStorage(AppStorageKey.appearanceMode) private var appearanceMode: AppearanceMode = .default
    @AppStorage(AppStorageKey.fontScale) private var fontScale: FontScale = .default
    @State private var phase: ScenePhase = .active

    var body: some View {
        ExternalPackSheet()
            .environment(\.scenePhase, phase)
            .modifier(PacklinAppearance(mode: appearanceMode))
            .appFontScale(fontScale)
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                phase = .active
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
                phase = .inactive
            }
    }
}

// 日本語の変換中にフォーム全体を更新しないよう、入力欄を独立させる
private struct ExternalRequestEditor: View {
    // 作成時は旅行の条件、修正時は変更したい内容を例示する
    let example: LocalizedStringKey
    @Binding var text: String
    @Binding var copied: Bool
    @ScaledMetric(relativeTo: .body) private var editorHeight: CGFloat = 112

    var body: some View {
        TextEditor(text: $text)
            .frame(height: editorHeight)
            .scrollContentBackground(.hidden)
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text(example)
                        .foregroundStyle(Color(.placeholderText))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 8)
                        .allowsHitTesting(false)
                }
            }
            .accessibilityLabel(Text("external.request"))
            .onChange(of: text) { _, _ in
                if copied { copied = false }
            }
            // 入力した文字が消去ボタンの下に隠れないよう右側を空ける
            .padding(.trailing, text.isEmpty ? 0 : 28)
            .overlay(alignment: .topTrailing) {
                // 入力欄だけを消し、依頼先や回答待ちの受付情報は変えない
                if !text.isEmpty {
                    Button {
                        text = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                            .frame(width: 44, height: 44, alignment: .topTrailing)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(Text("clear"))
                }
            }
    }
}

struct ExternalPackSheet: View {
    // 共有が成立するまで依頼文と照合情報を一時保持する
    private struct SharedPrompt: Identifiable {
        let id = UUID()
        let text: String
        let requestID: UUID?
        let source: PackJsonDTO?
        let packID: M1Pack.ID?
    }

    @State private var sharedPrompt: SharedPrompt?
    // 再起動時は依頼時のIDから取得したパックを使う
    private let originalPack: M1Pack?
    @State private var resumedPack: M1Pack?
    private var pack: M1Pack? { originalPack ?? resumedPack }
    // 初期値とユーザが選んだ「未選択」を区別する
    @AppStorage("external.provider") private var savedProvider: String?
    @AppStorage("external.chatGPTExtension") private var useExtension = false
    // 外部AIはそれぞれ明示的にオンにした場合だけショートカットを使う
    @AppStorage("external.shortcuts.claude") private var claudeShortcut = false
    @AppStorage("external.shortcuts.chatGPT") private var chatGPTShortcut = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @FocusState private var editingRequest: Bool
    @State private var awaitingReturn = false
    @State private var scrollToReply = false
    @State private var chatOpenFailed = false
    // 選択変更後に古いリンクの失敗で選択を戻さない
    @State private var setupAttempt: UUID?
    @State private var setupFailed = false
    @State private var ticket: UUID?

    init(pack: M1Pack? = nil, isPushed: Bool = false) {
        originalPack = pack
        // プレビューや保存後に開き直しても前回の条件を再利用できる
        _draft = State(initialValue: ExternalRequestDraft(packID: pack?.id))
        self.isPushed = isPushed
    }

    /// パック編集のシートから開くときは、シートを重ねずにそのナビへ積む
    var isPushed = false
    @EnvironmentObject private var inbox: ExternalPackInbox
    @EnvironmentObject private var navigation: NavigationStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @AppStorage(AppStorageKey.insertionPosition) private var position: InsertionPosition = .default
    @State private var draft: ExternalRequestDraft
    private var request: String { draft.text }
    @State private var copied = false
    @State private var showPicker = false
    @State private var loading = false
    // 画面を閉じた後や取り消した後の回答を表示しない
    @State private var generation: Task<Void, Never>?
    @State private var preview: ExternalPack.Preview?
    @State private var errorText: String?
    // 端末内での生成失敗と回答の取り込み失敗を区別する
    @State private var generationError: String?
    @State private var confirming = false
    @State private var source: PackJsonDTO?
    // この画面で最後に作った修正依頼の回答だけを受け付ける
    @State private var requestID: UUID?

    var body: some View {
        SheetNavigationContainer(isPushed: isPushed) {
            Group {
                if let preview {
                    review(preview)
                } else {
                    ScrollViewReader { proxy in
                        composer
                            .onChange(of: scenePhase) { _, phase in
                                // 外部AIから戻った一度だけ、内容を読まずペースト欄を表示する
                                guard phase == .active, awaitingReturn else { return }
                                awaitingReturn = false
                                scrollToReply = true
                            }
                            .onChange(of: scrollToReply, initial: true) { _, requested in
                                // シートの再作成時はすでにアクティブなので、復元処理からも移動できるようにする
                                guard requested else { return }
                                scrollToReply = false
                                proxy.scrollTo("external.reply", anchor: .center)
                            }
                    }
                }
            }
            .sheetContentBackground()
            .navigationTitle(preview != nil ? Text("external.preview") :
                (pack == nil ? Text("external.create") : Text("external.edit")))
            .navigationBarTitleDisplayMode(.inline)
            // 積んだときの作成・修正はナビの戻るで元のシートへ戻る。確認画面では入力へ戻るボタンに替える
            .navigationBarBackButtonHidden(isPushed && preview != nil)
            .toolbar {
                if !isPushed || preview != nil {
                    ToolbarItem(placement: .cancellationAction) {
                        // 作成・修正は下矢印で閉じ、確認画面からは入力内容を残して戻る
                        Button {
                            if preview != nil { preview = nil } else { dismiss() }
                        } label: {
                            // ほかのシートの閉じるボタンと同じ大きさにそろえる
                            Image(systemName: preview == nil ? "chevron.down" : "chevron.backward")
                                .imageScale(.large)
                                .symbolRenderingMode(.hierarchical)
                        }
                        .accessibilityLabel(preview == nil ? Text("screen.help.close") : Text("external.help.back"))
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    ScreenHelpButton(page: .externalAI(editing: pack != nil, shortcut: selectedShortcut))
                }
            }
            .disabled(loading || generation != nil)
            .overlay {
                if generation != nil {
                    VStack(spacing: 14) {
                        ProgressView("ai.local.working")
                        Button("cancel") { cancelGeneration() }
                            .buttonStyle(.bordered)
                    }
                    .padding(22)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
                } else if loading {
                    ProgressView().padding().background(.regularMaterial, in: Capsule())
                }
            }
            .alert("ai.chat.failed", isPresented: $chatOpenFailed) {
                Button("OK") {}
            }
            .alert("ai.setup.failed", isPresented: $setupFailed) {
                Button("OK") {}
            }
            .alert("ai.local.failed", isPresented: Binding(get: { generationError != nil },
                                                          set: { if !$0 { generationError = nil } })) {
                Button("OK") { generationError = nil }
            } message: { Text(generationError ?? "") }
            .alert("import.failed", isPresented: Binding(get: { errorText != nil },
                                                        set: { if !$0 { errorText = nil } })) {
                Button("OK") { errorText = nil }
            } message: { Text(errorText ?? "") }
            .confirmationDialog("external.confirm", isPresented: $confirming, titleVisibility: .visible) {
                Button("external.replace", role: .destructive) { save() }
                Button("cancel", role: .cancel) {}
            } message: {
                // 回答から直接開いたときも変更前のパック名を確認できるようにする
                if let source { source.name.placeholderText("new.pack") }
            }
            .fileImporter(isPresented: $showPicker, allowedContentTypes: [.json, .plainText, PACK_FILE_UTTYPE]) { result in
                switch result {
                case .success(let url): load(url)
                case .failure(let error): errorText = error.localizedDescription
                }
            }
            // ヘルプはシートを重ねず、このナビへ積む
            .sheetNavigationHost()
        }
        .opaqueSheetBackground()
        .sheet(item: $sharedPrompt) { prompt in
            ActivityView(activityItems: [prompt.text], onShared: {
                // 共有中に別パックの回答を受け取った場合は依頼を切り替えない
                guard pack?.id == prompt.packID, source == prompt.source else { return }
                do {
                    try activateManualRequest(prompt.requestID, source: prompt.source)
                    // 共有した依頼に切り替わったら、前のコピー完了表示を消す
                    copied = false
                } catch { errorText = error.localizedDescription }
            })
        }
        .onAppear {
            inbox.isEditing = true
            #if DEBUG
            if let pending = inbox.suspendedRequest, originalPack == nil {
                inbox.suspendedRequest = nil
                guard restoreRequest(pending) else { return }
            }
            #endif
            // 同じパックを開き直したら、貼り付けやファイル受信より先に修正依頼を復元する
            if source == nil, let current = pack?.exportRepresentation() {
                source = current
                if let id = draft.pendingRevision(for: current) {
                    requestID = id
                    copied = true
                }
            }
            receiveReply()
            receiveFile()
        }
        .onChange(of: inbox.reply?.pending.ticket) { _, _ in receiveReply() }
        .onChange(of: inbox.file) { _, _ in receiveFile() }
        .onDisappear {
            #if DEBUG
            // 通常の閉じる操作では再表示しない。同期で破棄された回答待ちだけを引き継ぐ
            if DebugCloudSync.shared.locked, preview == nil, awaitingReturn || copied {
                inbox.suspendedRequest = .init(packID: pack?.id, source: source, requestID: requestID)
            }
            #endif
            inbox.isEditing = false
            cancelGeneration()
        }
    }

    #if DEBUG
    // 編集権の再取得後にだけ呼び出し、修正用の照合番号も引き継ぐ
    private func restoreRequest(_ pending: ExternalPackInbox.SuspendedRequest) -> Bool {
        do {
            resumedPack = try pending.resolve(in: context)
            source = pending.source
            requestID = pending.requestID
            draft = ExternalRequestDraft(packID: pending.packID)
            copied = true
            scrollToReply = true
            return true
        } catch {
            ToastCenter.shared.show(ToastMessage(text: String(localized: "external.changed"),
                                                systemImage: "exclamationmark.triangle", tint: .orange))
            dismiss()
            return false
        }
    }
    #endif

    private var composer: some View {
        Form {
            Section {
                if let source {
                    Label(source.name, systemImage: "briefcase")
                }
                ExternalRequestEditor(example: pack == nil ? "external.example" : "external.example.edit",
                                      text: $draft.text, copied: $copied)
                    .focused($editingRequest)
            } header: {
                // 取り込みの手順がないときは番号を付けない
                Text(showsReceive ? "external.request" : "external.request.single")
            } footer: {
                // 修正時は、どの依頼方法でも元の値を引き継ぐ項目を示す
                if source != nil {
                    Text("external.limits")
                }
            }

            aiSection

            if showsReceive {
                Section {
                    // 標準のペーストボタンを押したときだけクリップボードを読む
                    HStack {
                        Text("external.reply")
                        Spacer()
                        PasteButton(payloadType: String.self) { strings in
                            if let text = strings.first { parse(text) }
                        }
                    }
                    .id("external.reply")
                    Button { showPicker = true } label: {
                        Label("external.file", systemImage: "folder")
                    }
                } header: {
                    Text("external.receive")
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    // Apple Intelligenceとショートカットは回答を自動で受け取り確認画面へ進むため、取り込みは不要。
    // 依頼文をコピーした直後は、選択を切り替えても回答を貼り付けられるようにする
    private var showsReceive: Bool {
        (selectedProvider != .apple && selectedShortcut == nil) || copied
    }

    // 利用可能なAIを表示し、未選択なら手動の依頼方法だけを残す
    private var selectedProvider: PacklinAI? {
        PacklinAI.selection(saved: savedProvider, appleAvailable: PacklinAI.appleAvailable)
    }

    private var selectedShortcut: PacklinAI? {
        guard let provider = selectedProvider,
              provider == .claude ? claudeShortcut : chatGPTShortcut else { return nil }
        return provider.shortcut(appleAvailable: PacklinAI.appleAvailable, useExtension: useExtension)
    }

    // ショートカットを有効にしたときだけ追加を案内し、失敗時はコピー方式に戻す
    private func setShortcut(_ enabled: Bool, for provider: PacklinAI, extensionEnabled: Bool) {
        if provider == .claude {
            claudeShortcut = enabled
        } else {
            chatGPTShortcut = enabled
            useExtension = extensionEnabled
        }
        setupAttempt = nil
        guard enabled,
              let route = provider.shortcut(appleAvailable: PacklinAI.appleAvailable, useExtension: extensionEnabled),
              route.needsSetup(), let url = route.installURL else { return }
        let attempt = UUID()
        setupAttempt = attempt
        openURL(url) { opened in
            guard setupAttempt == attempt else { return }
            setupAttempt = nil
            if !opened {
                if provider == .claude { claudeShortcut = false } else { chatGPTShortcut = false }
                setupFailed = true
            }
        }
    }

    private var aiSection: some View {
        let available = PacklinAI.appleAvailable
        let provider = selectedProvider
        let shortcut = selectedShortcut
        return Section {
            Picker("ai.provider", selection: Binding(
                get: { provider?.rawValue ?? "" },
                set: { savedProvider = $0 }
            )) {
                Text("ai.unselected").tag("")
                if available {
                    Text(verbatim: PacklinAI.apple.rawValue).tag(PacklinAI.apple.rawValue)
                }
                // 外部AIはアプリを開く方式なので、アプリ名として表示する
                ForEach([PacklinAI.claude, .chatGPT]) { ai in
                    Text(ai == .claude ? "ai.app.claude" : "ai.app.chatgpt").tag(ai.rawValue)
                }
            }
            if provider == .apple {
                // Apple Intelligenceは外部アプリを開かず、この画面で生成する
                Button(action: generateLocally) {
                    ProminentLabel("ai.run", systemImage: "wand.and.stars")
                }
                .buttonStyle(.borderedProminent)
                .disabled(request.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } else if let provider {
                if let shortcut {
                    Button { runShortcut(shortcut) } label: {
                        ProminentLabel("ai.run", systemImage: "wand.and.stars")
                    }
                    .buttonStyle(.borderedProminent)
                } else {
                    Button { preparePrompt(share: false, opening: provider) } label: {
                        ProminentLabel(provider == .claude ? "ai.copy.claude" : "ai.copy.chatgpt",
                                       systemImage: "doc.on.doc")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(request.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                Toggle("ai.shortcut.option", isOn: Binding(
                    get: { shortcut != nil },
                    set: { setShortcut($0, for: provider, extensionEnabled: useExtension) }
                ))
                if provider == .chatGPT && shortcut != nil && available {
                    Toggle("ai.extension", isOn: Binding(
                        get: { useExtension },
                        set: { setShortcut(true, for: provider, extensionEnabled: $0) }
                    ))
                }
            } else {
                // 手動はコピーを主な操作にし、共有はアイコンで横に並べる
                HStack(spacing: 12) {
                    Button { preparePrompt(share: false) } label: {
                        // コピー後は次に何をするかまでボタン内で伝える
                        ProminentLabel(copied ? "external.copied" : "external.copy",
                                       systemImage: copied ? "checkmark" : "doc.on.doc",
                                       lineLimit: copied ? 2 : 1)
                    }
                    .buttonStyle(.borderedProminent)
                    Button { preparePrompt(share: true) } label: {
                        Image(systemName: "square.and.arrow.up")
                            .padding(.horizontal, 4)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel(Text("external.share"))
                }
                .disabled(request.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            // 選んだ依頼方法で次に何をすればよいかを、パネルの最後に番号付きで示す
            steps(provider: provider, shortcut: shortcut)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        } footer: {
            if shortcut == .chatGPT {
                Text("ai.requirements")
            }
        }
    }

    private func steps(provider: PacklinAI?, shortcut: PacklinAI?) -> Text {
        guard let provider else { return Text("ai.steps.manual") }
        if provider == .apple { return Text("ai.steps.apple") }
        // 実際に追加・実行されるショートカット名を示す
        if let shortcut { return Text("ai.steps.shortcut \(shortcut.name)") }
        // ボタンの「コピーして〇〇を開く」と同じアプリ名を使う
        return Text("ai.steps.app \(provider == .claude ? PacklinAI.claude.rawValue : PacklinAI.chatGPT.rawValue)")
    }

    // 元のパックと入力を固定して生成し、外部AIと同じ保存前の確認を行う
    private func generateLocally() {
        guard #available(iOS 26, *), generation == nil, selectedProvider == .apple else { return }
        let text = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let snapshot = source
        guard pack == nil || pack?.exportRepresentation() == snapshot else {
            errorText = String(localized: "external.changed")
            return
        }
        PacklinAIRequest.discard()
        draft.clearRevision()
        ticket = nil
        requestID = nil
        copied = false
        generation = Task { @MainActor in
            defer { if !Task.isCancelled { generation = nil } }
            do {
                let result = try await OnDevicePack.generate(request: text, source: snapshot)
                try Task.checkCancellation()
                try PackImporter.validateGroups(of: result.dto)
                guard pack?.exportRepresentation() == snapshot else {
                    errorText = String(localized: "external.changed")
                    return
                }
                preview = result
            } catch {
                guard !Task.isCancelled else { return }
                generationError = error is ExternalPack.Failure ? String(localized: "ai.local.retry") : error.localizedDescription
            }
        }
    }

    private func cancelGeneration() {
        generation?.cancel()
        generation = nil
    }

    // 先に受付情報を保存し、起動URLには依頼本文を含めない
    private func runShortcut(_ shortcut: PacklinAI) {
        do {
            let pending = try PacklinAIRequest(text: request, packID: pack?.id, source: source, shortcut: shortcut)
            guard let url = shortcut.launchURL(ticket: pending.ticket) else { throw ShortcutFailure.expired }
            try pending.store()
            // 新たな依頼で前の手動回答の受付を終了する
            draft.clearRevision()
            ticket = pending.ticket
            requestID = pending.requestID
            copied = false
            openURL(url) { opened in
                if !opened && ticket == pending.ticket {
                    PacklinAIRequest.discard()
                    ticket = nil
                    errorText = String(localized: "ai.open.failed")
                }
            }
        } catch { errorText = error.localizedDescription }
    }

    // 別パックへの誤反映を防ぎ、再起動後も依頼時と同じ内容ならプレビューへ進む
    private func receiveReply() {
        guard let reply = inbox.reply else { return }
        inbox.reply = nil
        let pending = reply.pending
        do {
            if let ticket, ticket != pending.ticket { throw ShortcutFailure.expired }
            if let id = pending.packID {
                guard pack == nil || pack?.id == id else { throw ExternalPack.Failure.reference }
                let descriptor = FetchDescriptor<M1Pack>(predicate: #Predicate { $0.id == id })
                guard let current = try context.fetch(descriptor).first else { throw ExternalPack.Failure.reference }
                let snapshot = current.exportRepresentation()
                guard try pending.matches(snapshot) else {
                    errorText = String(localized: "external.changed")
                    return
                }
                // 回答から直接起動した場合は修正対象の下書きに切り替える
                if pack == nil { draft = ExternalRequestDraft(packID: id) }
                resumedPack = current
                source = snapshot
            } else if pack != nil {
                throw ExternalPack.Failure.reference
            }
            requestID = pending.requestID
            ticket = nil
            parse(reply.answer, shortcut: pending.shortcut)
        } catch { errorText = error.localizedDescription }
    }

    // コピー時と共有成功時にだけ、前の依頼から新しい依頼へ切り替える
    private func activateManualRequest(_ id: UUID?, source: PackJsonDTO?) throws {
        if let id, let source { try draft.rememberRevision(id, source: source) }
        PacklinAIRequest.discard()
        ticket = nil
        requestID = id
    }

    // 入力のたびに依頼文や共有ボタンを作り直さず、タップ時にだけ生成する
    private func preparePrompt(share: Bool, opening provider: PacklinAI? = nil) {
        do {
            let id = source == nil ? nil : UUID()
            let prompt = try ExternalPack.prompt(request: request, source: source, requestID: id)
            if share {
                // キャンセルや共有失敗の場合は前の回答を引き続き受け付ける
                sharedPrompt = SharedPrompt(text: prompt, requestID: id, source: source, packID: pack?.id)
            } else {
                try activateManualRequest(id, source: source)
                UIPasteboard.general.string = prompt
                copied = true
                if let links = provider?.chatLinks {
                    editingRequest = false
                    awaitingReturn = true
                    openURL(links.app) { opened in
                        guard !opened else { return }
                        // ブラウザも開けない場合でも、コピー済みの依頼文は残す
                        openURL(links.web) { openedWeb in
                            if !openedWeb {
                                awaitingReturn = false
                                chatOpenFailed = true
                            }
                        }
                    }
                }
            }
        } catch {
            errorText = error.localizedDescription
        }
    }

    // 取り込み前に内容と置き換えで失われる項目を確認する
    private func review(_ result: ExternalPack.Preview) -> some View {
        let dto = result.dto
        return List {
            Section {
                Text(dto.name).font(.headline)
                if !dto.memo.isEmpty { Text(dto.memo) }
                LabeledContent("plan.items", value: dto.importedItemCount.formatted())
            }
            if let removed = result.removed, !removed.isEmpty {
                Section {
                    ForEach(removed.indices, id: \.self) { index in
                        Label(removed[index], systemImage: "minus.circle").foregroundStyle(.red)
                    }
                } header: { Text("external.removed") }
            }
            ForEach(dto.groups.indices, id: \.self) { index in
                let group = dto.groups[index]
                Section {
                    ForEach(group.items.indices, id: \.self) { row in
                        let item = group.items[row]
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(item.name)
                                Spacer()
                                Text("× \(item.need)").monospacedDigit()
                            }
                            if let tags = item.tags, !tags.isEmpty {
                                Text(tags.joined(separator: " · ")).font(.footnote).foregroundStyle(Color.accentColor)
                            }
                            if 0 < item.weight { Text("\(item.weight) g").font(.caption) }
                            if !item.memo.isEmpty { Text(item.memo).font(.footnote) }
                        }
                    }
                } header: { Text(group.name) }
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 10) {
                // 修正時は元のパックへの反映だけを提示し、上書き前に確認する
                if pack != nil {
                    Button("external.replace") { confirming = true }.buttonStyle(.borderedProminent)
                } else {
                    Button("plan.pending.add") { save() }.buttonStyle(.borderedProminent)
                }
            }
            // 回答の確認は続けられるよう、保存操作だけ待機する
            .disabled(UsagePlanStore.shared.isChecking)
            .frame(maxWidth: .infinity)
            .padding()
            .background(.regularMaterial)
        }
    }

    private func receiveFile() {
        guard !loading, let file = inbox.file else { return }
        // 利用者が開いたファイルと生成結果が入れ替わらないようにする
        cancelGeneration()
        inbox.file = nil
        load(file)
    }

    private func load(_ url: URL) {
        loading = true
        Task {
            defer {
                loading = false
                receiveFile()
            }
            do {
                let text = try await Task.detached { try ExternalPack.read(url) }.value
                parse(text)
            } catch { errorText = error.localizedDescription }
        }
    }

    private func parse(_ text: String, shortcut: PacklinAI? = nil) {
        // 再取り込みに失敗しても前の回答を反映できないようにする
        confirming = false
        preview = nil
        do {
            // 直接開いた修正回答は、照合と内容検証の両方が成功してから修正画面に切り替える
            var resolved: (pack: M1Pack, source: PackJsonDTO, id: UUID)?
            let result = try ExternalPack.preview(text, source: source, requestID: requestID) { id in
                guard pack == nil, shortcut == nil else { throw ExternalPack.Failure.reference }
                let packs = try context.fetch(FetchDescriptor<M1Pack>())
                let matches = packs.filter { ExternalRequestDraft(packID: $0.id).hasRevision(id) }
                guard matches.count == 1, let target = matches.first else { throw ExternalPack.Failure.reference }
                let snapshot = target.exportRepresentation()
                guard ExternalRequestDraft(packID: target.id).pendingRevision(for: snapshot) == id else {
                    throw ExternalPack.Failure.reference
                }
                resolved = (target, snapshot, id)
                return snapshot
            }
            try PackImporter.validateGroups(of: result.dto)
            if let resolved {
                resumedPack = resolved.pack
                source = resolved.source
                requestID = resolved.id
                draft = ExternalRequestDraft(packID: resolved.pack.id)
            }
            // 手動の貼り付けやファイル読み込みは連携実績に含めない
            shortcut?.markLinked()
            preview = result
        } catch { errorText = error.localizedDescription }
    }

    // 上書きは明示的な確認後だけ行い、同名でも自動的に置き換えない
    private func save() {
        #if DEBUG
        // 確認ダイアログから戻ったときも編集権を確認する
        guard !DebugCloudSync.shared.blocksEditing else { return }
        #endif
        guard let preview else { return }
        let dto = preview.dto
        // 修正画面から新しいパックを作成しない
        let target = pack
        // 別の画面で編集された内容を古い回答で消さない
        if let target {
            guard target.modelContext != nil, !target.isDeleted,
                  preview.removed != nil, target.exportRepresentation() == source else {
                errorText = String(localized: "external.changed")
                return
            }
        }
        guard UsagePlanStore.shared.allow(context, importing: dto, replacing: target) else { return }
        do {
            try PackImporter.validateLimits(of: dto, plan: UsagePlanStore.shared.plan)
            if context.hasChanges { try context.save() }
            let packs = try context.fetch(FetchDescriptor<M1Pack>(sortBy: [SortDescriptor(\M1Pack.order)]))
            context.undoManager?.groupingBegin()
            defer { context.undoManager?.groupingEnd() }
            let saved: M1Pack
            if let target {
                saved = PackImporter.overwrite(pack: target, with: dto, in: context)
            } else {
                let order = sparseOrderForInsertion(items: packs, index: position == .head ? 0 : packs.count) {
                    normalizeSparseOrders(packs)
                }
                saved = PackImporter.insertPack(from: dto, into: context, order: order)
            }
            do { try context.save() } catch {
                context.rollback()
                throw error
            }
            // 保存に失敗したときは再試行できるよう、成功後にだけ照合情報を消す
            if target == nil { navigation.packListScrollTargetID = saved.id }
            else { draft.clearRevision() }
            dismiss()
        } catch { errorText = error.localizedDescription }
    }
}

// Form内のLabelはアイコン列の幅を確保して右に寄るため、アイコンと文字をまとめて中央に置く
private struct ProminentLabel: View {
    let title: LocalizedStringKey
    let systemImage: String
    let lineLimit: Int

    init(_ title: LocalizedStringKey, systemImage: String, lineLimit: Int = 1) {
        self.title = title
        self.systemImage = systemImage
        self.lineLimit = lineLimit
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
            Text(title)
        }
        // 長い言語でも指定した行数に収める
        .lineLimit(lineLimit)
        .multilineTextAlignment(.center)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity)
    }
}
