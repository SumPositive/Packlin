// ユーザーのAIに渡す依頼文と、回答の取り込みを一つのシートで扱う
import SwiftUI
import SwiftData
import UniformTypeIdentifiers

// 他のアプリから開いた回答は、作成・修正中のシートがあればそこへ戻す
@MainActor
final class ExternalPackInbox: ObservableObject {
    @Published var file: URL?
    @Published var showingFile = false
    var isEditing = false

    func open(_ url: URL) {
        file = url
        if !isEditing { showingFile = true }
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
    }
}

struct ExternalPackSheet: View {
    // 共有を選んだ時点の依頼文を渡す
    private struct SharedPrompt: Identifiable {
        let id = UUID()
        let text: String
    }

    @State private var sharedPrompt: SharedPrompt?
    var pack: M1Pack? = nil
    /// パック編集のシートから開くときは、シートを重ねずにそのナビへ積む
    var isPushed = false
    @EnvironmentObject private var inbox: ExternalPackInbox
    @EnvironmentObject private var navigation: NavigationStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @AppStorage(AppStorageKey.insertionPosition) private var position: InsertionPosition = .default
    @State private var request = ""
    @State private var copied = false
    @State private var showPicker = false
    @State private var loading = false
    @State private var preview: ExternalPack.Preview?
    @State private var errorText: String?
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
                    composer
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
                    ScreenHelpButton(page: .externalAI(editing: pack != nil))
                }
            }
            .disabled(loading)
            .overlay { if loading { ProgressView().padding().background(.regularMaterial, in: Capsule()) } }
            .alert("import.failed", isPresented: Binding(get: { errorText != nil },
                                                        set: { if !$0 { errorText = nil } })) {
                Button("OK") { errorText = nil }
            } message: { Text(errorText ?? "") }
            .confirmationDialog("external.confirm", isPresented: $confirming, titleVisibility: .visible) {
                Button("external.replace", role: .destructive) { save() }
                Button("cancel", role: .cancel) {}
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
            ActivityView(activityItems: [prompt.text])
        }
        .onAppear {
            inbox.isEditing = true
            if source == nil { source = pack?.exportRepresentation() }
            receiveFile()
        }
        .onChange(of: inbox.file) { _, _ in receiveFile() }
        .onDisappear { inbox.isEditing = false }
    }

    private var composer: some View {
        Form {
            Section {
                if let source {
                    Label(source.name, systemImage: "briefcase")
                }
                ExternalRequestEditor(example: pack == nil ? "external.example" : "external.example.edit",
                                      text: $request, copied: $copied)
                Button {
                    preparePrompt(share: false)
                } label: {
                    Label(LocalizedStringKey(copied ? "external.copied" : "external.copy"), systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                Button {
                    preparePrompt(share: true)
                } label: {
                    Label("external.share", systemImage: "square.and.arrow.up")
                }
            } header: {
                Text("external.request")
            } footer: {
                Text(LocalizedStringKey(source == nil ? "external.hint" : "external.privacy"))
            }
            Section {
                // 標準のペーストボタンを押したときだけクリップボードを読む
                HStack {
                    Text("external.reply")
                    Spacer()
                    PasteButton(payloadType: String.self) { strings in
                        if let text = strings.first { parse(text) }
                    }
                }
                Button { showPicker = true } label: {
                    Label("external.file", systemImage: "folder")
                }
            } header: {
                Text("external.receive")
            } footer: {
                // 修正時は新規追加専用の共有ファイルを案内しない
                Text(LocalizedStringKey(pack == nil ? "external.formats" : "external.guide"))
            }
            // スキルはアプリに同梱し、ネットワーク接続なしでも配布できる
            if let url = Bundle.main.url(forResource: "packlin", withExtension: "zip") {
                Section {
                    ShareLink(item: url) { Label("external.skill", systemImage: "shippingbox") }
                } footer: {
                    Text("external.skill.hint")
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    // 入力のたびに依頼文や共有ボタンを作り直さず、タップ時にだけ生成する
    private func preparePrompt(share: Bool) {
        do {
            let id = source == nil ? nil : UUID()
            let prompt = try ExternalPack.prompt(request: request, source: source, requestID: id)
            requestID = id
            if share {
                sharedPrompt = SharedPrompt(text: prompt)
            } else {
                UIPasteboard.general.string = prompt
                copied = true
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

    private func parse(_ text: String) {
        // 再取り込みに失敗しても前の回答を反映できないようにする
        confirming = false
        preview = nil
        do {
            let result = try ExternalPack.preview(text, source: source, requestID: requestID)
            try PackImporter.validateGroups(of: result.dto)
            preview = result
        } catch { errorText = error.localizedDescription }
    }

    // 上書きは明示的な確認後だけ行い、同名でも自動的に置き換えない
    private func save() {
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
            if target == nil { navigation.packListScrollTargetID = saved.id }
            dismiss()
        } catch { errorText = error.localizedDescription }
    }
}
