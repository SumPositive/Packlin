// パック編集のナビ内で印刷設定と実際のPDFを確認する
import SwiftUI
import UIKit
import PDFKit
import UniformTypeIdentifiers

struct PackPDFView: View {
    let pack: M1Pack

    var body: some View {
        // 購入前にも自分のパックで印刷の仕上がりを確認できる
        if pack.itemCount == 0 {
            ContentUnavailableView("pdf.empty", systemImage: "checklist")
        } else {
            ChecklistPreview(pack: pack)
        }
    }
}

// 一時ファイルを残さず、共有先にPDFとファイル名を渡す
private struct ChecklistFile: Transferable {
    let data: Data
    let name: String

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .pdf) { (file: ChecklistFile) in file.data }
            .suggestedFileName { file in file.name }
    }
}

private struct ChecklistPreview: View {
    let pack: M1Pack
    private let store = UsagePlanStore.shared
    @State private var showingPlans = false
    @State private var options: PackPDF.Options
    // 同じ印刷設定でも再試行のたびに描画タスクを更新する
    private struct RenderRequest: Equatable {
        let options: PackPDF.Options
        let attempt: Int
    }

    // 生成失敗と印刷エラーを分け、失敗時は再試行できる状態を保つ
    private enum RenderState {
        case loading, failed
        case ready(ChecklistFile)
    }

    @State private var attempt = 0
    @State private var renderState: RenderState = .loading
    @State private var preview = PDFView()
    @State private var printError: String?

    init(pack: M1Pack) {
        self.pack = pack
        // パックの分類方式に合わせて開き、グループ式でもタグ別に切り替えられる
        _options = State(initialValue: PackPDF.Options(byTag: pack.classifyMode == .tag))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("pdf.orientation", selection: $options.landscape) {
                    Text("pdf.portrait").tag(false)
                    Text("pdf.landscape").tag(true)
                }
                .pickerStyle(.segmented)
                Menu {
                    if pack.classifyMode == .group {
                        Picker("classify.mode", selection: $options.byTag) {
                            Text("classify.mode.group").tag(false)
                            Text("classify.mode.tag").tag(true)
                        }
                    }
                    Toggle("needed", isOn: $options.quantity)
                    Toggle("weight.per.item", isOn: $options.weight)
                    Toggle("memo", isOn: $options.memo)
                    Toggle("pdf.checked", isOn: $options.checked)
                } label: {
                    // 幅が足りないときだけアイコンに切り替える
                    ViewThatFits(in: .horizontal) {
                        Label("pdf.options", systemImage: "slider.horizontal.3").fixedSize()
                        Image(systemName: "slider.horizontal.3")
                    }
                }
                .menuActionDismissBehavior(.disabled)
                .accessibilityLabel(Text("pdf.options"))
                .frame(minWidth: 44, minHeight: 44)
            }
            .padding(.horizontal)
            // 用紙の向きと独立して、印刷する列数を切り替える
            Picker("pdf.columns", selection: $options.columns) {
                ForEach(1...4, id: \.self) { count in
                    Text(String(format: String(localized: "pdf.columnCount"), count)).tag(count)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.bottom, 10)
            PDFCanvas(view: preview)
                .overlay {
                    switch renderState {
                    case .loading:
                        ProgressView()
                    case .failed:
                        VStack(spacing: 12) {
                            Text("pdf.preview.failed")
                                .multilineTextAlignment(.center)
                            Button("pdf.preview.retry") { attempt += 1 }
                                .buttonStyle(.borderedProminent)
                        }
                        .padding()
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                    case .ready:
                        EmptyView()
                    }
                }
            if case let .ready(file) = renderState {
                // 確認中もプレビューと印刷設定はそのまま残す
                if store.isChecking {
                    ProgressView().padding()
                } else {
                    VStack(spacing: 8) {
                        if store.plan != .plus {
                            // プレミアムバッジと同じアイコンで出力条件を示す
                            Label("pdf.output.premium", systemImage: PremiumBadge.symbolName)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        HStack(spacing: 20) {
                            // 無料のときは共有先へ渡せるリンクを作らない
                            if store.plan == .plus {
                                ShareLink(item: file, preview: SharePreview(file.name)) { shareLabel }
                            } else {
                                Button { showingPlans = true } label: { shareLabel }
                            }
                            if UIPrintInteractionController.isPrintingAvailable {
                                Button { printFile(file) } label: {
                                    Label("pdf.print", systemImage: "printer")
                                }
                            }
                        }
                        // 共有も印刷も同じ見た目にし、文字の幅に収めてプレビューを広く見せる
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.capsule)
                        .controlSize(.regular)
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 10)
                }
            }
        }
        .navigationTitle(store.plan == .plus ? Text("pdf.title") : Text("pdf.preview"))
        // 購入後は設定を保った見本に戻し、共有・印刷は本人が改めて実行する
        .navigationDestination(isPresented: $showingPlans) {
            UsagePlanSheet(isPushed: true, feature: .pdf)
        }
        .onChange(of: store.plan) { _, plan in
            if plan == .plus { showingPlans = false }
        }
        .navigationBarTitleDisplayMode(.inline)
        .task(id: RenderRequest(options: options, attempt: attempt)) { await refresh(options) }
        .alert("pdf.error", isPresented: Binding(get: { printError != nil }, set: { if !$0 { printError = nil } })) {
            Button("OK") { printError = nil }
        } message: { Text(printError ?? "") }
    }

    // 購入前後で共有ボタンの表示位置をそろえる
    private var shareLabel: some View {
        Label("share", systemImage: "square.and.arrow.up")
    }

    // 設定を連続で切り替えたときは古い描画を中止し、完成した最新のPDFだけを渡す
    private func refresh(_ settings: PackPDF.Options) async {
        renderState = .loading
        // メモを非表示にした直後に古いプレビューを残さない
        preview.document = nil
        let snapshot = PackPDF(pack: pack, byTag: settings.byTag)
        let rendering = Task.detached(priority: .userInitiated) { snapshot.render(settings) }
        let data = await withTaskCancellationHandler {
            await rendering.value
        } onCancel: {
            rendering.cancel()
        }
        guard !Task.isCancelled else { return }
        guard let document = PDFDocument(data: data), 0 < document.pageCount else {
            renderState = .failed
            return
        }
        preview.document = document
        preview.autoScales = true
        // ファイル名に使えない区切り文字や改行を取り除く
        let invalid = CharacterSet(charactersIn: "/:\\").union(.controlCharacters)
        let name = snapshot.title.components(separatedBy: invalid).joined(separator: "-")
        renderState = .ready(ChecklistFile(data: data, name: "Packlin-" + String(name.prefix(40)) + ".pdf"))
    }

    // iPadではプレビュー右下を印刷ポップオーバーの起点にする
    private func printFile(_ file: ChecklistFile) {
        // 印刷直前にも購入状態を確認してからシステムへ渡す
        guard !store.isChecking else { return }
        guard store.plan == .plus else {
            showingPlans = true
            return
        }
        let controller = UIPrintInteractionController.shared
        let info = UIPrintInfo(dictionary: nil)
        info.jobName = file.name
        info.orientation = options.landscape ? .landscape : .portrait
        controller.printInfo = info
        controller.printingItem = file.data
        // キャンセル時は警告せず、印刷エラーだけを表示する
        let completion: (UIPrintInteractionController, Bool, Error?) -> Void = { _, _, error in
            if let error { printError = error.localizedDescription }
        }
        if UIDevice.current.userInterfaceIdiom == .pad {
            let anchor = CGRect(x: preview.bounds.width * 0.75, y: preview.bounds.maxY - 1, width: 1, height: 1)
            controller.present(from: anchor, in: preview, animated: true, completionHandler: completion)
        } else {
            controller.present(animated: true, completionHandler: completion)
        }
    }
}

// 拡大と縦スクロールはPDFKitに任せる
private struct PDFCanvas: UIViewRepresentable {
    let view: PDFView

    func makeUIView(context: Context) -> PDFView {
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        return view
    }

    func updateUIView(_ uiView: PDFView, context: Context) {}
}
