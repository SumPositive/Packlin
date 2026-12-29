//  別の保存先を選ぶ行

import SwiftUI
import UniformTypeIdentifiers

struct ExternalBackupRow: View {
    @AppStorage(AppStorageKey.externalBackupFolder) private var stored: Data?
    @AppStorage(AppStorageKey.fontScale) private var fontScale: FontScale = .default
    @State private var showsPicker = false
    @State private var showsHelp = false
    @State private var errorMessage: String?

    private var selection: ExternalBackupFolder.Selection? { .init(stored: stored) }

    var body: some View {
        // バックアップのときに働く設定なので、右に寄せて添える
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            Text("backup.external")
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            HelpQuestionButton(accessibilityLabel: "backup.external") { showsHelp = true }
            control
                .buttonStyle(.borderless)
        }
        .font(.subheadline)
        .helpTextSheet(isPresented: $showsHelp, text: "backup.external.help", fontScale: fontScale)
        .fileImporter(isPresented: $showsPicker, allowedContentTypes: [.folder]) { result in
            do {
                stored = try ExternalBackupFolder.select(try result.get()).stored
                GALogger.log(.feature_use(name: "external_backup", source: "settings", detail: "select"))
            } catch {
                logError(error, domain: "external_backup_select", message: "別の保存先の選択失敗")
                errorMessage = error.localizedDescription
            }
        }
        .alert(Text("backup.external.unavailable"), isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(verbatim: errorMessage ?? "")
        }
    }

    @ViewBuilder
    private var control: some View {
        if let selection {
            Menu {
                Button { showsPicker = true } label: { Label("backup.external.change", systemImage: "folder") }
                Button(role: .destructive) {
                    stored = nil
                } label: {
                    Label("backup.external.stop", systemImage: "xmark")
                }
            } label: {
                Text(verbatim: selection.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        } else {
            Button("backup.external.choose") { showsPicker = true }
                .lineLimit(1)
        }
    }
}
