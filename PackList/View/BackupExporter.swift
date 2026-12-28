//  アプリ内のバックアップを、利用者が指定したフォルダへ書き出す

import SwiftUI
import UniformTypeIdentifiers

/// 書き出すバックアップの写し。元のファイルはアプリ内に残す
struct BackupDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.json, PACK_FILE_UTTYPE]
    let data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

private struct BackupExporter: ViewModifier {
    @Binding var url: URL?
    @State private var document: BackupDocument?
    @State private var fileName = ""
    @State private var contentType = UTType.json
    @State private var isExporting = false
    @State private var isCompleted = false
    @State private var errorMessage: String?

    func body(content: Content) -> some View {
        content
            .onChange(of: url) { _, newURL in
                guard let newURL else { return }
                url = nil
                do {
                    document = BackupDocument(data: try Data(contentsOf: newURL))
                    fileName = newURL.deletingPathExtension().lastPathComponent
                    // 以前の .packlin のバックアップは、元の拡張子のまま書き出す
                    contentType = newURL.pathExtension.lowercased() == PACK_FILE_EXTENSION ? PACK_FILE_UTTYPE : .json
                    isExporting = true
                } catch {
                    errorMessage = error.localizedDescription
                }
            }
            .fileExporter(isPresented: $isExporting, document: document,
                          contentType: contentType, defaultFilename: fileName) { result in
                document = nil
                switch result {
                case .success:
                    isCompleted = true
                case .failure(let error):
                    logError(error, domain: "backup_file_export", message: "指定したフォルダへの書き出し失敗")
                    errorMessage = error.localizedDescription
                }
            }
            .alert(Text("backup.exported"), isPresented: $isCompleted) {
                Button("OK", role: .cancel) {}
            }
            .alert(Text("export.failed"), isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(verbatim: errorMessage ?? "")
            }
    }
}

extension View {
    /// url に値が入ると、保存先のフォルダを選ぶ画面を開く
    func backupExporter(url: Binding<URL?>) -> some View {
        modifier(BackupExporter(url: url))
    }
}
