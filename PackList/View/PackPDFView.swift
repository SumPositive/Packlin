// パック編集のナビ内で印刷設定と実際のPDFを確認する
import SwiftUI
import UIKit
import PDFKit
import UniformTypeIdentifiers

struct PackPDFView: View {
    let pack: M1Pack
    private let store = UsagePlanStore.shared

    var body: some View {
        // 購入状態を確認してからPDFを作り、未購入なら同じナビで利用プランを案内する
        if store.isChecking {
            ProgressView()
        } else if store.plan != .plus {
            UsagePlanSheet(isPushed: true)
        } else if pack.itemCount == 0 {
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
    @State private var options: PackPDF.Options
    @State private var file: ChecklistFile?
    @State private var preview = PDFView()
    @State private var errorMessage: String?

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
                    if file == nil && errorMessage == nil { ProgressView() }
                }
            if let file {
                HStack(spacing: 12) {
                    ShareLink(item: file, preview: SharePreview(file.name)) {
                        Label("share", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    if UIPrintInteractionController.isPrintingAvailable {
                        Button { printFile(file) } label: {
                            Label("pdf.print", systemImage: "printer")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                .padding()
            }
        }
        .navigationTitle("pdf.title")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: options) { await refresh(options) }
        .alert("pdf.error", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK") { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
    }

    // 設定を連続で切り替えたときは古い描画を中止し、完成した最新のPDFだけを渡す
    private func refresh(_ settings: PackPDF.Options) async {
        file = nil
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
            errorMessage = String(localized: "export.failed")
            return
        }
        preview.document = document
        preview.autoScales = true
        // ファイル名に使えない区切り文字や改行を取り除く
        let invalid = CharacterSet(charactersIn: "/:\\").union(.controlCharacters)
        let name = snapshot.title.components(separatedBy: invalid).joined(separator: "-")
        file = ChecklistFile(data: data, name: "Packlin-" + String(name.prefix(40)) + ".pdf")
    }

    // iPadではプレビュー右下を印刷ポップオーバーの起点にする
    private func printFile(_ file: ChecklistFile) {
        guard UsagePlanStore.shared.plan == .plus else { return }
        let controller = UIPrintInteractionController.shared
        let info = UIPrintInfo(dictionary: nil)
        info.jobName = file.name
        info.orientation = options.landscape ? .landscape : .portrait
        controller.printInfo = info
        controller.printingItem = file.data
        // キャンセル時は警告せず、印刷エラーだけを表示する
        let completion: (UIPrintInteractionController, Bool, Error?) -> Void = { _, _, error in
            if let error { errorMessage = error.localizedDescription }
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
