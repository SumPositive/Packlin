//  設定画面
//  表示設定、バックアップ、インポート、アプリ情報をまとめる
//

import SwiftUI
import SafariServices
import SwiftData
import UniformTypeIdentifiers
import Foundation


let SettingView_HEIGHT: CGFloat = 710.0 // シート表示時の高さ指定

/// 新規追加する位置
enum InsertionPosition: String, CaseIterable, Identifiable, Codable {
    // 選択肢
    case head // 先頭
    case tail // 末尾
    // 初期値
    static let `default`: InsertionPosition = DEF_insertionPosition
    
    var id: String { rawValue }
    
    var localizedKey: LocalizedStringKey {
        switch self {
            case .head:
                return "top"
            case .tail:
                return "bottom"
        }
    }
    
    var iconSFname: String {
        switch self {
            case .head:
                return "text.line.first.and.arrowtriangle.forward"
            case .tail:
                return "text.line.last.and.arrowtriangle.forward"
        }
    }
}

/// 設定画面：以前はPopup表示だったが、PackEditViewと揃えてシート表示に対応
struct SettingView: View {
    // 「見るだけ」では同期状態の確認と再試行に必要な設定だけを表示する
    var syncOnly = false
    @Environment(\.packlinPalette) private var palette

    @EnvironmentObject private var userIdStore: UserIdStore
    @Environment(\.dismiss) private var dismiss
    #if DEBUG
    @State private var showDebugUserIdAlert = false
    // 管理者アカウント等へ userId を戻すための入力
    @State private var debugUserIdInput = ""
    @State private var showDebugSetUserIdAlert = false
    #endif

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {

                    if !syncOnly {
                        // 設定を開くとすぐに現在の利用枠が分かるようにする
                        SettingSection {
                            UsagePlanSettings()
                        }
                    }
                    #if DEBUG
                    // 開発中の同期はプレミアムでのみ試せる
                    if UsagePlanStore.shared.plan == .plus {
                        SettingSection {
                            NavigationLink {
                                DebugCloudPanel()
                            } label: {
                                HStack {
                                    Label("iCloud同期", systemImage: "icloud")
                                    Spacer()
                                    PremiumBadge()
                                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    #endif

                    if !syncOnly {
                        SettingSection {
                            // カスタム設定
                            CustomSetView()
                        }

                        SettingSection {
                            // 全パックをバックアップ
                            HStack(spacing: 8) {
                                BackupExportView()
                                ScreenHelpButton(page: .backup, isInline: true)
                                Spacer(minLength: 0)
                            }
                            ExternalBackupRow()
                            Divider()
                            // 保存パックを読み込む
                            HStack(spacing: 8) {
                                ShareView()
                                ScreenHelpButton(page: .restore, isInline: true)
                                Spacer(minLength: 0)
                            }
                        }

                        SettingSection {
                            // 作者ニックネーム（公開されます）
                            AuthorNicknameView()
                        }

                        SettingSection {
                            // 情報
                            InformationView()
                        }
                    }

                    // アプリ情報の下にバージョンとサポートIDを表示する
                    if !syncOnly, let versionLineText {
                        VStack(spacing: 10) {
                            HStack {
                                Spacer()
                                // 画面最下部でアプリバージョンとサポート用ID(userIdの先頭8桁)を一緒に表示する
                                Text(versionLineText)
                                    .font(.footnote.monospaced())
                                    .foregroundStyle(.secondary)
                                Spacer()
                            }
                            #if DEBUG
                            Button {
                                // デバッグ中にKeychainへ保存されたSupportID(userId)を削除し、純粋な初期状態へ戻す
                                userIdStore.deleteUserIdForDebug()
                                showDebugUserIdAlert = true
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "trash")
                                        .symbolRenderingMode(.hierarchical)
                                    Text(String(localized: "delete.user.id.ai.tickets"))
                                }
                                .font(.footnote.weight(.semibold))
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.red.opacity(0.7))
                            .controlSize(.small)
                            .padding(.bottom, 4)

                            // デバッグ: userId を指定値へ切り替える（管理者アカウントへ戻す等）
                            HStack(spacing: 6) {
                                TextField("user.id.debug.placeholder", text: $debugUserIdInput)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled(true)
                                    .font(.footnote.monospaced())
                                    .textFieldStyle(.roundedBorder)
                                Button {
                                    userIdStore.setUserIdForDebug(debugUserIdInput)
                                    debugUserIdInput = ""
                                    showDebugSetUserIdAlert = true
                                } label: {
                                    Text("user.id.debug.set")
                                        .font(.footnote.weight(.semibold))
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(debugUserIdInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            }
                            .padding(.bottom, 4)
                            #endif
                        }
                        .padding(.bottom, 12)
                    }
                }
                .padding(.horizontal, 16)
                // 上はナビバーのすぐ下から始め（以前の上 -20 と同じ位置）、下だけ余白を取る
                .padding(.bottom, 20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // スクロール位置表示は全画面で出さない
            .scrollIndicators(.hidden)
            // シートでは端末サイズに追従させるため、幅と高さの固定は行わない
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // 同じライト同士の切り替えも設定画面で確認できるようにする
            .sheetContentBackground()
            .navigationTitle(Text("settings"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    SheetCloseButton { dismiss() }
                }
            }
            // 文字サイズのヘルプなどは、シートを重ねずにこのナビへ積む
            .sheetNavigationHost()
            #if DEBUG
            .alert(String(localized: "user.id.ai.tickets.deleted"), isPresented: $showDebugUserIdAlert) {
                Button(role: .cancel) {
                    // 閉じるだけで処理は完了。画面はPublished経由で更新される
                } label: {
                    Text("OK")
                }
            } message: {
                // 次回利用時に自動で再発行されることを知らせつつ、クレジット初期化も明示する
                Text(String(localized: "user.id.recreated.when.needed"))
            }
            .alert(String(localized: "user.id.debug.set.done"), isPresented: $showDebugSetUserIdAlert) {
                Button(role: .cancel) { } label: { Text("OK") }
            } message: {
                Text(String(localized: "user.id.debug.set.done.message"))
            }
            #endif
        }
    }
    
    /// 作者ニックネーム（公開されます）の編集。変更はサーバーへ反映し、過去の公開パックにも適用される
    private struct AuthorNicknameView: View {
        @EnvironmentObject private var userIdStore: UserIdStore
        @AppStorage(AppStorageKey.authorNickname) private var authorNickname: String = ""
        @AppStorage(AppStorageKey.authorNicknameConfigured) private var authorNicknameConfigured: Bool = false
        @State private var draft: String = ""
        @State private var isSaving = false
        @State private var statusMessage: String?
        @FocusState private var focused: Bool

        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                Text("publish.nickname.title")
                    .font(.body.weight(.semibold))

                HStack(spacing: 8) {
                    TextField(text: $draft) {
                        Text("publish.nickname.placeholder")
                    }
                    .textFieldStyle(.roundedBorder)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                    .focused($focused)
                    .submitLabel(.done)
                    .onSubmit { Task { await save() } }

                    Button {
                        Task { await save() }
                    } label: {
                        if isSaving {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("publish.nickname.save")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isSaving)
                }

                if let statusMessage {
                    Text(statusMessage)
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                Text("publish.nickname.footer")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .onAppear { draft = authorNickname }
        }

        @MainActor
        private func save() async {
            if isSaving { return }
            let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
            // 公式作者名と誤認される固定名は通信前に拒否する
            if isUnavailableAuthorNickname(trimmed) {
                statusMessage = String(localized: "publish.nickname.already.used")
                focused = true
                return
            }
            focused = false
            isSaving = true
            defer { isSaving = false }
            do {
                let userId = userIdStore.regenerateUserIdIfNeeded()
                // 認証必須エンドポイントのため、トークン未取得なら先に発行する
                if AzukiApi.shared.hasValidAccessToken() == false {
                    try await AzukiApi.shared.authenticate(userId: userId)
                }
                let saved = try await AzukiApi.shared.updateNickname(userId: userId, nickname: trimmed)
                authorNickname = saved
                authorNicknameConfigured = true
                draft = saved
                statusMessage = nil
            } catch let apiError as AzukiAPIError {
                statusMessage = apiError.errorDescription
            } catch {
                statusMessage = String(localized: "network.seems.down.please.try.again")
            }
        }
    }

    private struct SettingSection<Content: View>: View {
        @Environment(\.packlinPalette) private var palette
        @Environment(\.colorScheme) private var colorScheme
        private let content: Content

        init(@ViewBuilder content: () -> Content) {
            self.content = content()
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 16) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(backgroundColor)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(outlineColor, lineWidth: palette.usesSystemColors ? 0.5 : 1)
            )
            .shadow(color: shadowColor, radius: 12, x: 0, y: 6)
        }

        private var backgroundColor: Color {
            // 標準ダークだけシステムのグレーを使う
            if palette.usesSystemColors && colorScheme == .dark {
                return Color(uiColor: .systemGray3)
            } else if isTintedLight {
                // ミント・ピーチ・ラムネは面を標準のライトと同じグレーにし、色は輪郭だけに付ける
                return COLOR_ROW_GROUP
            } else {
                return palette.header
            }
        }

        /// ミント・ピーチ・ラムネ（色付きのライト）
        private var isTintedLight: Bool {
            !palette.usesSystemColors && !palette.isDark
        }

        /// 輪郭の色。ミント・ピーチ・ラムネはテーマの操作色、ハードボイルドは漆黒、標準のライトとダークは従来の細い区切り線
        private var outlineColor: Color {
            // ハードボイルドは漆黒で縁取り、黒革の面を引き締める
            if palette.isDark && !palette.usesSystemColors { return .black }
            if !palette.usesSystemColors { return palette.action.opacity(0.6) }
            return Color(uiColor: .separator).opacity(colorScheme == .dark ? 0.5 : 0.2)
        }

        private var shadowColor: Color {
            colorScheme == .dark ? Color.black.opacity(0.65) : Color.black.opacity(0.12)
        }
    }
    
    /// カスタムSafariシート
    struct SafariView: UIViewControllerRepresentable {
        let url: URL
        func makeUIViewController(context: Context) -> SFSafariViewController {
            return SFSafariViewController(url: url)
        }
        func updateUIViewController(_ uiViewController: SFSafariViewController, context: Context) {}
    }

    private var versionLineText: String? {
        // Info.plistからアプリバージョンとビルド番号を合成する
        guard let versionText else {
            return nil
        }
        // サポート用IDが取得できなければVersionだけを表示する
        guard let supportId = supportUserId else {
            return "Version \(versionText)"
        }
        // ビルド番号付きバージョンとサポートIDの両方を表示する
        return "Version \(versionText).\(supportId)"
    }

    private var versionText: String? {
        // アプリの表示用バージョンとビルド番号をドット区切りで繋ぐ
        guard let appVersion else {
            return nil
        }
        // CFBundleVersionが取得できた場合のみ末尾に連結する
        guard let buildVersion, buildVersion.isEmpty == false else {
            return appVersion
        }
        return "\(appVersion).\(buildVersion)"
    }

    private var appVersion: String? {
        // ユーザー向けに表示するため短縮バージョン文字列を参照する
        guard let bundleVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String else {
            return nil
        }
        return bundleVersion
    }

    private var buildVersion: String? {
        // ビルド番号をInfo.plistから取得し、存在しない場合はnilを返す
        guard let bundleBuild = Bundle.main.infoDictionary?["CFBundleVersion"] as? String else {
            return nil
        }
        return bundleBuild
    }

    private var supportUserId: String? {
        // userIdは通信周りで生成されるため、空文字の場合は表示しない
        let rawId = userIdStore.userId.trimmingCharacters(in: .whitespacesAndNewlines)
        if rawId.isEmpty {
            return nil
        }
        // userIdはKeychainに保存されるUUIDでプレースホルダー値は存在しないため、そのまま表示対象とする
        // 先頭8文字だけを抜き出してサポート用識別子に使う
        return abbreviatedSupportId(from: rawId)
    }

    /// SupportIDとして短縮したuserIdの先頭8文字を返す
    /// - Parameter rawId: Keychainなどに保存された元のuserId
    /// - Returns: 8文字に短縮したSupportID（元の長さが不足する場合はそのまま返す）
    private func abbreviatedSupportId(from rawId: String) -> String {
        if rawId.count < 8 {
            return rawId
        }
        let endIndex = rawId.index(rawId.startIndex, offsetBy: 8)
        return String(rawId[rawId.startIndex..<endIndex])
    }

    /// 取扱説明
    struct InformationView: View {
        @Environment(\.openURL) private var openURL
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize
        @AppStorage(AppStorageKey.fontScale) private var fontScale: FontScale = .default
        @State private var showSafari = false
        @State private var resolvedGuideURL: URL?
        @State private var isResolvingGuideURL = false
        private let guideURLFallbackString = "https://docs.azukid.com/en/sumpo/Packlin/packlin.html"

        private var guideURL: URL? {
            let urlString = String(localized: "info.url").trimmingCharacters(in: .whitespacesAndNewlines)
            // 多言語URLが未設定・不正な場合は英語ページへフォールバックする
            return guideURLWithFontScale(from: urlString)
                ?? guideURLWithFontScale(from: guideURLFallbackString)
        }

        /// 取扱説明URLへ文字サイズクエリを付与する
        private func guideURLWithFontScale(from urlString: String) -> URL? {
            guard var components = URLComponents(string: urlString) else {
                return nil
            }
            guard components.scheme?.isEmpty == false,
                  components.host?.isEmpty == false else {
                return nil
            }
            var queryItems = components.queryItems ?? []
            // 既存URLに同名パラメータがある場合はアプリ側の現在値で上書きする
            queryItems.removeAll { $0.name == "fontScale" }
            // docs.azukid.com の取扱説明へアプリ設定の文字サイズを渡す
            queryItems.append(URLQueryItem(name: "fontScale", value: guideFontScaleParameter))
            components.queryItems = queryItems
            return components.url
        }

        /// 取扱説明URLを確認し、404などの場合は英語URLへフォールバックする
        @MainActor
        private func openGuide() async {
            guard isResolvingGuideURL == false else { return }
            isResolvingGuideURL = true
            defer { isResolvingGuideURL = false }

            let fallbackURL = guideURLWithFontScale(from: guideURLFallbackString)
            guard let localizedURL = guideURL else {
                resolvedGuideURL = fallbackURL
                showSafari = fallbackURL != nil
                return
            }

            if await isGuideURLAvailable(localizedURL) {
                resolvedGuideURL = localizedURL
            } else {
                // ローカライズ先が404などで見つからない場合は英語ページを開く
                resolvedGuideURL = fallbackURL
            }
            showSafari = resolvedGuideURL != nil
        }

        /// HTTPステータスで取扱説明ページの存在を確認する
        private func isGuideURLAvailable(_ url: URL) async -> Bool {
            var request = URLRequest(url: url)
            request.httpMethod = "HEAD"
            request.timeoutInterval = 5
            do {
                let (_, response) = try await URLSession.shared.data(for: request)
                guard let httpResponse = response as? HTTPURLResponse else {
                    return true
                }
                return httpResponse.statusCode < 400
            } catch {
                // 通信確認に失敗した場合も、404相当として英語へ逃がす
                return false
            }
        }

        private var guideFontScaleParameter: String {
            switch fontScale {
            case .system:
                return guideFontScaleParameter(for: dynamicTypeSize)
            case .standard, .large, .xLarge:
                return fontScale.rawValue
            }
        }

        private func guideFontScaleParameter(for size: DynamicTypeSize) -> String {
            if size <= .xLarge {
                return FontScale.standard.rawValue
            }
            if size <= .xxxLarge {
                return FontScale.large.rawValue
            }
            return FontScale.xLarge.rawValue
        }
        
        var body: some View {
            VStack(alignment: .leading, spacing: 16) {
                Button(action: {
                    // Safariを開く前にページ存在を確認する
                    Task { await openGuide() }
                    GALogger.log(.feature_use(name: "user_guide", source: "settings", detail: "open"))
                }) {
                    Text("about.how.use")
                        .font(.body.weight(.bold))
                        .foregroundColor(.accentColor)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .disabled(isResolvingGuideURL)
                .sheet(isPresented: $showSafari) {
                    if let url = resolvedGuideURL {
                        SafariView(url: url)
                    } else {
                        Text("can.t.show.info")
                    }
                }

                // アプリを評価する（App Store のレビュー入力欄を直接開く）
                Button(action: {
                    // requestReview は表示可否をOSが決めるため、押しても何も起きないことがある。
                    // ボタンからは App Store を直接開く
                    if let url = APP_STORE_REVIEW_URL {
                        openURL(url)
                    }
                    GALogger.log(.feature_use(name: "app_review", source: "settings", detail: "open"))
                }) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("rate.this.app")
                            .font(.body.weight(.bold))
                            .foregroundColor(.accentColor)
                        // 要望や提案もレビューへ記入できることを案内する
                        Text("rate.this.app.description")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// 全パックを1つのバックアップファイルに書き出す
    /// アプリ内に保存し、別の保存先を選んであればそこにも保存する。選んでいなければ別の場所へのコピーを勧める
    struct BackupExportView: View {
        @Environment(\.modelContext) private var modelContext
        /// 保存できたバックアップと、知らせに出す文
        private struct SavedBackup {
            let url: URL
            let message: String
            /// 別の保存先を選んでいないときだけ、コピーのボタンを出す
            let offersCopy: Bool
        }
        @State private var saved: SavedBackup?
        /// 別の場所にコピーするファイル
        @State private var exportingURL: URL?
        @AppStorage(AppStorageKey.externalBackupFolder) private var externalFolder: Data?
        @State private var errorAlert: String?
        @State private var isExporting = false

        var body: some View {
            Button {
                startBackup()
            } label: {
                Label {
                    HStack(spacing: 8) {
                        Text(LocalizedStringKey(isExporting ? "exporting" : "export.all.packs.backup"))
                            .font(.body.weight(.bold))
                            .foregroundColor(isExporting ? .secondary : .accentColor)
                        if isExporting {
                            ProgressView()
                                .scaleEffect(0.8)
                        }
                    }
                } icon: {
                    Image(systemName: "square.and.arrow.up")
                        .symbolRenderingMode(.hierarchical)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isExporting)
            .alert(Text("backup.saved"), isPresented: Binding(
                get: { saved != nil },
                set: { if !$0 { saved = nil } }
            ), presenting: saved) { backup in
                Button("OK", role: .cancel) {}
                if backup.offersCopy {
                    Button("backup.export") {
                        Task { @MainActor in
                            // 知らせのアラートが閉じてから、フォルダを選ぶ画面を開く
                            try? await Task.sleep(for: .milliseconds(350))
                            exportingURL = backup.url
                        }
                    }
                }
            } message: { backup in
                Text(verbatim: backup.message)
            }
            .backupExporter(url: $exportingURL)
            .alert(String(localized: "export.failed"), isPresented: Binding(
                get: { errorAlert != nil },
                set: { if !$0 { errorAlert = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorAlert ?? "")
            }
        }

        private func startBackup() {
            guard !isExporting else { return }
            isExporting = true
            // バックアップの利用頻度を集計する
            GALogger.log(.feature_use(name: "backup_export", source: "settings", detail: "folder"))

            Task {
                do {
                    // modelContext はメインアクターのため、ここで fetch する
                    let descriptor = FetchDescriptor<M1Pack>(sortBy: [SortDescriptor(\.order)])
                    let packs = try modelContext.fetch(descriptor)
                    let backup = BackupJsonDTO(
                        productName: PACK_JSON_DTO_PRODUCT_NAME,
                        copyright: PACK_JSON_DTO_COPYRIGHT,
                        version: PACK_JSON_DTO_VERSION,
                        exportedAt: Date(),
                        packs: packs.map { $0.backupRepresentation() }
                    )

                    // JSON エンコードとファイル書き込みをバックグラウンドで実行
                    let fileURL = try await Task.detached(priority: .userInitiated) {
                        let data = try JSONEncoder().encode(backup)
                        return try BackupFolder.save(data, date: backup.exportedAt)
                    }.value

                    // アプリを削除すると中のバックアップも消えるため、別の保存先が無ければ別の場所へのコピーを勧める
                    let outsideResult = await saveToExternalFolder(fileURL)
                    do {
                        try BackupFolder.removeOldFiles(keeping: fileURL)
                    } catch {
                        // 保存は済んでいるので知らせず、次のバックアップで改めて削除する
                        logError(error, domain: "old_backups_remove", message: "古いバックアップの削除失敗")
                    }
                    let note = outsideResult ?? String(localized: "backup.saved.note")
                    saved = SavedBackup(url: fileURL, message: "\(fileURL.lastPathComponent)\n\n\(note)",
                                        offersCopy: outsideResult == nil)
                } catch {
                    // バックアップ書き出し失敗をAnalyticsへ送り、保存問題の分析に使う
                    logError(error, domain: "settings_backup_export", message: "バックアップ書き出し失敗")
                    errorAlert = error.localizedDescription
                }
                isExporting = false
            }
        }

        /// 別の保存先を選んであれば、そこにも保存して結果の文を返す
        /// 失敗しても、アプリ内のバックアップは残っているので続ける
        private func saveToExternalFolder(_ file: URL) async -> String? {
            guard let selection = ExternalBackupFolder.Selection(stored: externalFolder) else { return nil }
            do {
                let updated = try await Task.detached(priority: .userInitiated) {
                    try ExternalBackupFolder.copy(file, to: selection)
                }.value
                externalFolder = updated.stored
                GALogger.log(.feature_use(name: "external_backup", source: "settings", detail: "save"))
                return String(format: String(localized: "backup.external.saved"), updated.name)
            } catch {
                logError(error, domain: "external_backup", message: "別の保存先への保存失敗")
                return String(format: String(localized: "backup.external.failed"), selection.name)
                    + "\n" + error.localizedDescription
            }
        }
    }

    /// 復元するファイルの場所
    private enum BackupSource {
        case file(URL)
        /// 別の保存先にあるファイル。フォルダごとの許可が要るので、名前で指定して読む
        case external(name: String, folder: ExternalBackupFolder.Selection)

        var name: String {
            switch self {
            case .file(let url): url.lastPathComponent
            case .external(let name, _): name
            }
        }
    }

    /// アプリ内と別の保存先のバックアップを新しい順に並べ、復元・削除をする
    private struct BackupPickerView: View {
        /// 選んだファイル。nil でほかの場所から選ぶ
        let onSelect: (BackupSource?) -> Void
        @Environment(\.dismiss) private var dismiss
        @State private var files: Result<[BackupFolder.File], Error> = .success([])
        @State private var deleting: BackupFolder.File?
        @State private var deleteError: String?
        @AppStorage(AppStorageKey.externalBackupFolder) private var storedExternalFolder: Data?
        /// 別の保存先のファイル。読み込みが済むまでは nil
        @State private var externalFiles: Result<[BackupFolder.File], Error>?

        /// 選んである別の保存先
        private var externalFolder: ExternalBackupFolder.Selection? {
            .init(stored: storedExternalFolder)
        }

        private var externalNames: Set<String> {
            guard externalFolder != nil, case .success(let list) = externalFiles else { return [] }
            return Set(list.map(\.name))
        }

        var body: some View {
            NavigationStack {
                List {
                    Section {
                        switch files {
                        case .success(let list):
                            if list.isEmpty {
                                Text("backup.none").foregroundStyle(.secondary)
                            }
                            ForEach(list) { file in
                                row(file, isLatest: file.id == list.first?.id)
                            }
                        case .failure(let error):
                            Text(verbatim: error.localizedDescription).foregroundStyle(.secondary)
                        }
                    } header: {
                        Text("backup.list")
                    } footer: {
                        // 自動で消えることを、一覧を見ている場で伝える
                        if case .success(let list) = files, !list.isEmpty {
                            Text("backup.list.note")
                        }
                    }
                    if let externalFolder { externalSection(externalFolder) }
                    Section {
                        // アプリの外に書き出したファイルや、共有で受け取ったファイルも選べる
                        Button {
                            onSelect(nil)
                            dismiss()
                        } label: {
                            Label("backup.choose.other", systemImage: "folder")
                        }
                    }
                }
                .sheetContentBackground()
                .navigationTitle(Text("backup.choose.title"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        SheetCloseButton { dismiss() }
                    }
                }
                .onAppear(perform: reload)
                .task(id: externalFolder) { await loadExternalFiles() }
                .alert(Text("backup.delete.confirm"), isPresented: Binding(
                    get: { deleting != nil },
                    set: { if !$0 { deleting = nil } }
                ), presenting: deleting) { file in
                    Button("delete", role: .destructive) { delete(file) }
                    Button("cancel", role: .cancel) {}
                } message: { file in
                    Text(verbatim: file.name)
                }
                .alert(Text("backup.delete.failed"), isPresented: Binding(
                    get: { deleteError != nil },
                    set: { if !$0 { deleteError = nil } }
                )) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text(deleteError ?? "")
                }
            }
        }

        /// 同じファイルを二重に並べないよう、アプリ内に無いものだけを出す
        /// いざというときの控えなので、ここからは削除できないようにする
        private func externalSection(_ folder: ExternalBackupFolder.Selection) -> some View {
            Section {
                switch externalFiles {
                case nil:
                    ProgressView().frame(maxWidth: .infinity)
                case .success(let list):
                    let names = Set(((try? files.get()) ?? []).map(\.name))
                    let others = list.filter { !names.contains($0.name) }
                    if others.isEmpty {
                        Text("backup.external.none").foregroundStyle(.secondary)
                    }
                    ForEach(others) { file in
                        selectButton(file, source: .external(name: file.name, folder: folder))
                    }
                case .failure(let error):
                    VStack(alignment: .leading, spacing: 4) {
                        Text("backup.external.unavailable")
                        Text(verbatim: error.localizedDescription).font(.footnote)
                    }
                    .foregroundStyle(.secondary)
                }
            } header: {
                Text(verbatim: String(format: String(localized: "backup.external.list"), folder.name))
            }
        }

        private func loadExternalFiles() async {
            externalFiles = nil
            guard let folder = externalFolder else { return }
            let result = await Task.detached(priority: .userInitiated) {
                Result { try ExternalBackupFolder.files(in: folder) }
            }.value
            guard !Task.isCancelled else { return }
            externalFiles = result
        }

        private func row(_ file: BackupFolder.File, isLatest: Bool) -> some View {
            HStack(spacing: 8) {
                selectButton(file, source: .file(file.url), isLatest: isLatest,
                             isSavedOutside: externalNames.contains(file.name))
                // 最新のバックアップは誤って消さないよう、削除アイコンを置かない
                if !isLatest {
                    Button {
                        deleting = file
                    } label: {
                        Image(systemName: "trash")
                            .foregroundStyle(.red)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(Text("delete"))
                }
            }
        }

        private func selectButton(_ file: BackupFolder.File, source: BackupSource,
                                  isLatest: Bool = false, isSavedOutside: Bool = false) -> some View {
            Button {
                onSelect(source)
                dismiss()
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        if let modified = file.modified {
                            Text(modified.formatted(date: .numeric, time: .standard))
                                .font(.body.weight(.medium))
                                .monospacedDigit()
                        }
                        // 選ぶと端末へ読み込むので、時間がかかることを印で示す
                        if file.needsDownload {
                            Image(systemName: "icloud.and.arrow.down")
                                .foregroundStyle(.secondary)
                                .accessibilityLabel(Text("backup.external.download"))
                        }
                    }
                    if isLatest || isSavedOutside {
                        HStack(spacing: 8) {
                            if isLatest { Text("backup.latest").foregroundStyle(.tint) }
                            if isSavedOutside { Text("backup.external.both").foregroundStyle(.green) }
                        }
                        .font(.caption.weight(.semibold))
                    }
                    Text(verbatim: file.name)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .truncationMode(.middle)
                }
                // 右のボタンがあっても改行せず、収まらなければ縮める
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            // 同じ行の削除とタップを分ける
            .buttonStyle(.borderless)
            .foregroundStyle(.primary)
        }

        private func reload() {
            files = Result { try BackupFolder.files() }
        }

        private func delete(_ file: BackupFolder.File) {
            do {
                try FileManager.default.removeItem(at: file.url)
            } catch {
                deleteError = error.localizedDescription
            }
            reload()
        }
    }

    /// バックアップ（*.json、以前の *.packlin）と単体パック（*.packlin）の読み込み
    struct ShareView: View {
        @Environment(\.modelContext) private var modelContext

        /// 設定画面で指定された挿入位置を共有インポートにも適用するためのAppStorage
        @AppStorage(AppStorageKey.insertionPosition) private var insertionPosition: InsertionPosition = .default
        @State private var isPresentingImporter = false
        @State private var importAlert: ImportAlert?
        @State private var isPresentingPicker = false
        /// 一覧で選んだ操作。一覧を閉じてから実行する
        @State private var pendingSelection: BackupSource??
        /// 上書きの確認に出すファイル
        @State private var confirming: BackupSource?
        /// 別の保存先から読んでいる間
        @State private var isReading = false
        // 確認した内容と上書き先を固定し、同名の別パックに切り替わるのを防ぐ
        private struct Replacement {
            let data: Data
            let candidates: [PackJsonDTO]
        }
        @State private var replacement: Replacement?
        // 単体ファイルだけ購入確認を待ち、一括復元は待たせない
        @State private var pendingImport: Data?
        @AppStorage(AppStorageKey.fontScale) private var fontScale: FontScale = .default

        var body: some View {
            Button(action: {
                isPresentingPicker = true
                GALogger.log(.feature_use(name: "pack_import", source: "settings", detail: "open"))
            }) {
                Label {
                    Text("backup.import.open")
                        .font(.body.weight(.bold))
                        .foregroundColor(.accentColor)
                } icon: {
                    Image(systemName: "square.and.arrow.down")
                        .symbolRenderingMode(.hierarchical)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .sheet(isPresented: $isPresentingPicker, onDismiss: openPendingSelection) {
                BackupPickerView { pendingSelection = .some($0) }
                    .appFontScale(fontScale)
                    .opaqueSheetBackground()
                    .presentationDragIndicator(.visible)
            }
            .fileImporter(
                isPresented: $isPresentingImporter,
                allowedContentTypes: [.json, PACK_FILE_UTTYPE],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    guard let url = urls.first else { return }
                    confirming = .file(url)
                case .failure(let error):
                    // ファイル選択失敗をAnalyticsへ送り、DocumentPickerまわりの問題分析に使う
                    logError(error, domain: "settings_file_importer", message: "ファイル選択失敗")
                    importAlert = .failure(message: error.localizedDescription)
                }
            }
            // 今のパックを上書きするため、どこから選んだファイルでも確認してから読み込む
            .alert(Text("backup.import.confirm"), isPresented: Binding(
                get: { confirming != nil },
                set: { if !$0 { confirming = nil } }
            ), presenting: confirming) { source in
                Button("backup.import") { importFile(from: source) }
                Button("cancel", role: .cancel) {}
            } message: { source in
                Text(String(format: String(localized: "backup.import.confirm.message"), source.name))
            }
            // 単体ファイルは同名でも自動選択せず、一覧順と作成日時で区別する
            .confirmationDialog("import.replace.choose", isPresented: Binding(
                get: { replacement != nil },
                set: { if !$0 { replacement = nil } }
            ), titleVisibility: .visible, presenting: replacement) { choice in
                ForEach(choice.candidates.indices, id: \.self) { index in
                    let target = choice.candidates[index]
                    Button(role: .destructive) {
                        DispatchQueue.main.async {
                            runImport(data: choice.data, replacing: target)
                        }
                    } label: {
                        Text(verbatim: replacementLabel(target, number: index + 1))
                    }
                }
                Button("cancel", role: .cancel) {}
            }
            .onChange(of: UsagePlanStore.shared.isChecking) { _, checking in
                guard !checking, let data = pendingImport else { return }
                pendingImport = nil
                runImport(data: data)
            }
            .disabled(pendingImport != nil || isReading)
            .overlay { if pendingImport != nil || isReading { ProgressView() } }
            .alert(item: $importAlert) { alert in
                if let retryData = alert.retryData {
                    // 保存に失敗したときは、読み込んだ内容のまま取り込みをやり直せるようにする
                    Alert(
                        title: Text(alert.title),
                        message: Text(alert.message),
                        primaryButton: .default(Text("retry")) {
                            // アラートが閉じてから次のアラートを出す
                            DispatchQueue.main.async { runImport(data: retryData) }
                        },
                        secondaryButton: .cancel()
                    )
                } else {
                    Alert(
                        title: Text(alert.title),
                        message: Text(alert.message),
                        dismissButton: .default(Text("OK"))
                    )
                }
            }
        }

        /// 一覧を閉じてから、選んだファイルの確認か、ほかの場所のファイル選択を開く
        private func openPendingSelection() {
            guard let selection = pendingSelection else { return }
            pendingSelection = nil
            if let source = selection {
                confirming = source
            } else {
                isPresentingImporter = true
            }
        }

        private func importFile(from source: BackupSource) {
            isReading = true
            // 確認のアラートが閉じてから結果のアラートを出す
            Task { @MainActor in
                defer { isReading = false }
                do {
                    let data: Data
                    switch source {
                    case .file(let url):
                        data = try readData(from: url)
                    case .external(let name, let folder):
                        // 端末に届くまで待つことがあるので、画面を止めずに読む
                        data = try await Task.detached(priority: .userInitiated) {
                            try ExternalBackupFolder.read(name, in: folder)
                        }.value
                    }
                    runImport(data: data)
                } catch {
                    // 読み込み失敗をAnalyticsへ送り、ファイル読込問題の分析に使う
                    logError(error, domain: "settings_import", message: "取り込み失敗")
                    importAlert = .failure(message: error.localizedDescription)
                }
            }
        }

        // 作成日時が同じ場合も候補の番号と件数を表示する
        private func replacementLabel(_ pack: PackJsonDTO, number: Int) -> String {
            let name = pack.name.isEmpty ? String(localized: "new.pack") : pack.name
            let date = pack.createdAt.formatted(date: .numeric, time: .standard)
            return "\(number). \(name) · \(date) · \(String(localized: "plan.items")) \(pack.importedItemCount)"
        }

        /// 読み込んだデータを取り込み、結果のアラートを出す
        private func runImport(data: Data, replacing target: PackJsonDTO? = nil) {
            do {
                importAlert = try importData(data, replacing: target)
            } catch ImportError.saveFailed(let underlying) {
                logError(underlying, domain: "settings_import_save", message: "取り込み後の保存失敗")
                importAlert = .failure(message: ImportError.saveFailed(underlying).localizedDescription, retryData: data)
            } catch {
                // 取り込み失敗をAnalyticsへ送り、ファイル形式や読込問題の分析に使う
                logError(error, domain: "settings_import", message: "取り込み失敗")
                importAlert = .failure(message: error.localizedDescription)
            }
        }

        // MARK: - ファイル読み込みエントリポイント

        /// JSONの最上位キーでディスパッチして単体またはバックアップとして読み込む
        /// - `packs` キーを持つ → BackupJsonDTO（全パックバックアップ）
        /// - `groups` キーを持つ → PackJsonDTO（単体パック）
        /// - いずれも持たない → フォーマットエラー
        private func importData(_ data: Data, replacing target: PackJsonDTO?) throws -> ImportAlert? {
            guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw ImportError.invalidFormat
            }
            if root["packs"] != nil {
                return try importBackup(data: data)
            } else if root["groups"] != nil {
                // 待機後は保存先を取り直し、上書き対象を再確認する
                if UsagePlanStore.shared.isChecking {
                    pendingImport = data
                    return nil
                }
                return try importSinglePack(data: data, replacing: target)
            } else {
                throw ImportError.invalidFormat
            }
        }

        /// NSFileCoordinator 経由でファイルデータを読み出す
        private func readData(from url: URL) throws -> Data {
            let shouldStopAccessing = url.startAccessingSecurityScopedResource()
            defer {
                if shouldStopAccessing { url.stopAccessingSecurityScopedResource() }
            }
            let fileManager = FileManager.default
            let temporaryURL = fileManager.temporaryDirectory
                .appendingPathComponent(UUID().uuidString)
                .appendingPathExtension(url.pathExtension)
            defer { try? fileManager.removeItem(at: temporaryURL) }

            var coordinatorError: NSError?
            var copyError: Error?
            let coordinator = NSFileCoordinator()
            coordinator.coordinate(readingItemAt: url, options: [], error: &coordinatorError) { readingURL in
                do {
                    if fileManager.fileExists(atPath: temporaryURL.path) {
                        try fileManager.removeItem(at: temporaryURL)
                    }
                    try fileManager.copyItem(at: readingURL, to: temporaryURL)
                } catch {
                    copyError = error
                }
            }
            if let coordinatorError { throw coordinatorError }
            if let copyError { throw copyError }
            return try Data(contentsOf: temporaryURL)
        }

        // MARK: - 単体パック (.packlin)

        /// 単体パック（.packlin）を取り込む
        ///
        /// 取り込み手順:
        ///   1. JSON をデコードして `PackJsonDTO` 化
        ///   2. ヘッダー（ProductName/Copyright/Version）の整合性を検証
        ///   3. 既存パック一覧を取得（ID または name で照合するため）
        ///   4. Undo グルーピング開始（取り込み全体を1アクションとして Undo できるようにする）
        ///   5. upsert: 既存と一致すれば上書き、なければ新規挿入
        ///   6. defer で Undo グルーピング終了 + 即時 save
        ///
        /// - Important: defer 内の save は Fix 2 で追加した堅牢化措置。
        ///   インポート完了直後にユーザーがアプリを切った場合でも、
        ///   取り込んだパックが SQLite へ確実に書き込まれるようにする。
        private func importSinglePack(data: Data, replacing target: PackJsonDTO?) throws -> ImportAlert? {
            let dto = try JSONDecoder().decode(PackJsonDTO.self, from: data)
            try validateHeader(productName: dto.productName, copyright: dto.copyright, version: dto.version)

            // 保存失敗時に取り込み分だけを破棄できるよう、それまでの編集を先に保存する
            try saveBeforeImport()
            // 既存パック取得失敗は取り込み失敗として呼び出し元でAnalytics送信する
            var existingPacks = try modelContext.fetch(FetchDescriptor<M1Pack>())
            // IDのない共有ファイルは同名の全件を候補にし、確認後も内容を再照合する
            let matches = PackImporter.replacementCandidates(for: dto, in: existingPacks)
            let existing: M1Pack?
            if let target {
                guard let current = matches.first(where: { $0.id == target.id }),
                      current.backupRepresentation() == target else { throw ImportError.targetChanged }
                existing = current
            } else if !matches.isEmpty {
                replacement = Replacement(data: data, candidates: matches.map { $0.backupRepresentation() })
                return nil
            } else {
                existing = nil
            }
            guard UsagePlanStore.shared.allow(modelContext, importing: dto, replacing: existing) else { return nil }
            try PackImporter.validateLimits(of: dto, plan: UsagePlanStore.shared.plan)
            // 取り込み全体を 1 つの Undo 操作にまとめる
            modelContext.undoManager?.groupingBegin()
            defer {
                // 関数を抜けるときに Undo グループを閉じる。
                // 通常 return / throw のどちらでも必ず実行される。
                modelContext.undoManager?.groupingEnd()
            }

            let (pack, wasOverwritten) = upsertPack(dto: dto, replacing: existing, existingPacks: &existingPacks)
            // SwiftData の通常 save タイミング（背景遷移時）を待たず、すぐに書き出す。失敗したら取込エラーにする
            try persistAfterImport()
            return .success(packName: pack.name, wasOverwritten: wasOverwritten)
        }

        // MARK: - 全パックバックアップ (.json)

        /// 全パックバックアップを取り込む
        ///
        /// 取り込み手順は importSinglePack と同じだが、複数パックをループで処理する。
        ///
        /// - Important: defer 内の save は Fix 2 で追加した堅牢化措置。
        ///   特にバックアップ取り込みは「機種変更直後」「データ復元」など
        ///   ユーザーにとって最重要のシナリオで使われるため、即時 save の効果が大きい。
        private func importBackup(data: Data) throws -> ImportAlert {
            let backup = try JSONDecoder().decode(BackupJsonDTO.self, from: data)
            try validateHeader(productName: backup.productName, copyright: backup.copyright, version: backup.version)

            // 保存失敗時に取り込み分だけを破棄できるよう、それまでの編集を先に保存する
            try saveBeforeImport()
            // 既存パック取得失敗は取り込み失敗として呼び出し元でAnalytics送信する
            var existingPacks = try modelContext.fetch(FetchDescriptor<M1Pack>())
            // 同じIDの二重書き込みを防ぎ、同名の旧形式パックはそれぞれ追加する
            guard let targets = PackImporter.backupTargets(for: backup.packs, in: existingPacks) else {
                throw ImportError.invalidFormat
            }
            // バックアップ全件の取り込みを 1 つの Undo 操作にまとめる
            modelContext.undoManager?.groupingBegin()
            defer {
                modelContext.undoManager?.groupingEnd()
            }

            var added = 0, overwritten = 0
            for (dto, existing) in zip(backup.packs, targets) {
                // バックアップは表示順に書き出してあるので、追加位置の設定に関係なく末尾へ順に足して並びを保つ
                // （「先頭」のままだと 1 件ずつ先頭へ入り、A → B → C が C → B → A に逆転する）
                let (_, wasOverwritten) = upsertPack(dto: dto, replacing: existing, existingPacks: &existingPacks, position: .tail)
                if wasOverwritten { overwritten += 1 } else { added += 1 }
            }
            // ループ完了後にまとめて 1 度保存する。失敗したら取込エラーにする
            try persistAfterImport()
            return .successBatch(added: added, overwritten: overwritten)
        }

        /// 取り込み前に、それまでの編集を保存しておく
        /// 取り込みの保存に失敗したときの rollback で、取り込みと関係ない編集まで失わないようにする
        private func saveBeforeImport() throws {
            guard modelContext.hasChanges else { return }
            do {
                try modelContext.save()
            } catch {
                throw ImportError.saveFailed(error)
            }
        }

        /// インポート直後の永続化ヘルパー
        ///
        /// - 呼び出しタイミング: Undo グループを閉じる前（defer の groupingEnd より先）に呼ぶ。
        ///   保存に失敗したら取り込み分を rollback するので、グループを閉じたときの差分は無くなり、
        ///   取り込まれなかった操作が Undo 履歴に残らない
        /// - エラー処理: 保存失敗は取込エラーとして投げ、呼び出し元で再試行できるアラートを出す。
        ///   成功扱いにすると、次回起動時に取り込み内容が消えている
        private func persistAfterImport() throws {
            // 変更が無ければ無駄な I/O を避ける
            guard modelContext.hasChanges else { return }
            do {
                try modelContext.save()
            } catch {
                // 保存できなかった取り込み分だけを破棄する（画面に取り込まれたように見せない）
                modelContext.rollback()
                throw ImportError.saveFailed(error)
            }
        }

        // MARK: - 共通ヘルパー

        /// ヘッダーの整合性チェック
        private func validateHeader(productName: String, copyright: String, version: String) throws {
            if productName != PACK_JSON_DTO_PRODUCT_NAME {
                throw ImportError.productNameMismatch
            }
            if copyright != PACK_JSON_DTO_COPYRIGHT {
                throw ImportError.copyrightMismatch
            }
            if version != PACK_JSON_DTO_VERSION {
                throw ImportError.versionMismatch
            }
        }

        /// IDまたは名前でパックを照合して上書き、なければ挿入位置に新規作成する
        /// - Parameter position: 新規作成する位置。nil なら追加位置の設定に従う（単体パック）。
        ///   バックアップ復元は `.tail` を渡して、保存された並びを保つ
        @discardableResult
        private func upsertPack(dto: PackJsonDTO, replacing existing: M1Pack?, existingPacks: inout [M1Pack],
                                position: InsertionPosition? = nil) -> (pack: M1Pack, wasOverwritten: Bool) {
            if let existing {
                return (PackImporter.overwrite(pack: existing, with: dto, in: modelContext), true)
            }
            // 存在しなければ挿入位置（指定がなければ設定）に従って新規作成
            let orderedPacks = existingPacks.sorted { $0.order < $1.order }
            let insertionIndex = ((position ?? insertionPosition) == .head) ? 0 : orderedPacks.count
            let newOrder = sparseOrderForInsertion(items: orderedPacks, index: insertionIndex) {
                normalizeSparseOrders(orderedPacks)
            }
            // バックアップ内の ID をそのまま使う（新しく採番すると、同じバックアップを再び復元したときに一致せず重複する）
            // 空や長すぎる ID は壊れたデータとみなして新しく採番する
            let restoredId = dto.id.flatMap { id in
                (!id.isEmpty && id.count <= 64) ? id : nil
            }
            let newPack = PackImporter.insertPack(from: dto, into: modelContext, order: newOrder, id: restoredId)
            existingPacks.append(newPack)
            return (newPack, false)
        }

        // MARK: - Alert / Error

        private enum ImportAlert: Identifiable {
            case success(packName: String, wasOverwritten: Bool)
            case successBatch(added: Int, overwritten: Int)
            /// retryData があれば、同じ内容で取り込みをやり直せる（保存失敗のとき）
            case failure(message: String, retryData: Data? = nil)

            var id: String {
                switch self {
                case .success(let packName, _): return "success-\(packName)"
                case .successBatch(let a, let o): return "batch-\(a)-\(o)"
                case .failure: return "failure"
                }
            }

            var retryData: Data? {
                if case .failure(_, let retryData) = self { return retryData }
                return nil
            }

            var title: String {
                switch self {
                case .success, .successBatch: return String(localized: "import.done")
                case .failure: return String(localized: "import.failed")
                }
            }

            var message: String {
                switch self {
                case .success(let packName, let wasOverwritten):
                    let format = wasOverwritten
                        ? String(localized: "value.overwritten")
                        : String(localized: "value.imported")
                    return String(format: format, packName)
                case .successBatch(let added, let overwritten):
                    var parts: [String] = []
                    if added > 0 {
                        parts.append(String(format: String(localized: "count.new"), added))
                    }
                    if overwritten > 0 {
                        parts.append(String(format: String(localized: "count.overwritten"), overwritten))
                    }
                    return parts.joined(separator: "・")
                case .failure(let message, _):
                    return message
                }
            }
        }

        private enum ImportError: LocalizedError {
            case productNameMismatch, copyrightMismatch, versionMismatch, invalidFormat, targetChanged
            /// 取り込んだ内容を端末へ保存できなかった
            case saveFailed(Error)

            var errorDescription: String? {
                switch self {
                case .saveFailed:          return String(localized: "import.save.failed")
                case .targetChanged:       return String(localized: "import.replace.changed")
                case .productNameMismatch: return "Product name mismatch."
                case .copyrightMismatch:   return "Copyright mismatch."
                case .versionMismatch:     return "Version mismatch."
                case .invalidFormat:       return String(localized: "unsupported.file.format")
                }
            }
        }
    }
    
    /// カスタム設定
    struct CustomSetView: View {
        @Environment(\.modelContext) private var modelContext

        // 不揮発保存、初期値
        @AppStorage(AppStorageKey.insertionPosition) private var insertionPosition: InsertionPosition = .default
        @AppStorage(AppStorageKey.showNeedWeight) private var showNeedWeight: Bool = DEF_showNeedWeight
        @AppStorage(AppStorageKey.weightDisplayInKg) private var weightDisplayInKg: Bool = DEF_weightDisplayInKg
        @AppStorage(AppStorageKey.linkCheckWithStock) private var linkCheckWithStock: Bool = DEF_linkCheckWithStock
        @AppStorage(AppStorageKey.linkCheckOffWithZero) private var linkCheckOffWithZero: Bool = DEF_linkCheckOffWithZero
        @AppStorage(AppStorageKey.appearanceMode) private var appearanceMode: AppearanceMode = .default
        @AppStorage(AppStorageKey.fontScale) private var fontScale: FontScale = .default
        @AppStorage(AppStorageKey.rowTextLines) private var rowTextLines: RowTextLines = .default
        @AppStorage(AppStorageKey.editLayout) private var editLayout: EditLayout = .default
        @AppStorage(AppStorageKey.stockTerm) private var stockTerm: StockTerm = .default

        // プルダウンの展開状態（AZDropdownPicker 用）
        @State private var isAppearanceModeExpanded = false
        @State private var isFontScaleExpanded = false
        @State private var isRowTextLinesExpanded = false
        @State private var isInsertionPositionExpanded = false
        @State private var isEditLayoutExpanded = false
        @State private var isStockTermExpanded = false

        /// 以前「標準／大／特大」を選んだ人だけ、戻せるよう選択肢を残す（Deferin・Calclin と同じ方式）
        /// 文字サイズを変えると画面ごと作り直されて @State が初期化されるため、
        /// 判定はアプリ起動後に初めて設定画面を開いた時の1回だけにする（自動に変えても次回起動までは戻せる）
        private static let showsFontScalePicker = UserDefaults.standard.string(forKey: AppStorageKey.fontScale)
            .flatMap(FontScale.init(rawValue:)).map { $0 != .system } ?? false

        /// 「設定アプリで変更できます」。訳文の [..](app-settings:) をリンクにして下線を付ける
        /// app-settings: は設定アプリのこのアプリのページを開く公開URL
        /// （文字サイズの画面を直接開く公開URLは無いため、設定アプリを開くところまでにする）
        private var fontScaleSystemNote: AttributedString {
            AttributedString(localized: "font.size.systemNote").underliningLinks()
        }

        /// 選択肢が残っている人が「自動」にした時の「次回から設定アプリで変更できます」
        private var fontScaleSystemNextNote: AttributedString {
            AttributedString(localized: "font.size.systemNoteNext").underliningLinks()
        }

        // GALoggerのため変更前の設定値を記録する
        @State var ona_insertionPosition: InsertionPosition?
        @State var ona_showNeedWeight: Bool?
        @State var ona_weightDisplayInKg: Bool?
        @State var ona_linkCheckWithStock: Bool?
        @State var ona_linkCheckOffWithZero: Bool?
        @State var ona_appearanceMode: AppearanceMode?
        @State var ona_fontScale: FontScale?
        @State var ona_rowTextLines: RowTextLines?
        @State var ona_editLayout: EditLayout?
        @State var ona_stockTerm: StockTerm?

        var body: some View {

            VStack(alignment: .leading, spacing: 20) {
                // パステル配色の候補にはヘッダーと操作色の見本を添える
                AZAdaptiveControlRow {
                    Label {
                        Text("appearance")
                            .font(.callout)
                    } icon: {
                        Image(systemName: "circle.lefthalf.filled")
                            .symbolRenderingMode(.hierarchical)
                    }
                } control: {
                    AZDropdownPicker(options: AppearanceMode.allCases,
                                     selection: $appearanceMode,
                                     isExpanded: $isAppearanceModeExpanded,
                                     minWidth: 180) { mode in
                        HStack(spacing: 6) {
                            let sample = mode.palette(for: .light)
                            if mode != .automatic && !sample.usesSystemColors {
                                Circle()
                                    .fill(sample.header)
                                    .overlay(Circle().strokeBorder(sample.action, lineWidth: 2))
                                    .frame(width: 14, height: 14)
                                    .accessibilityHidden(true)
                            }
                            Text(mode.localizedKey)
                        }
                    }
                }
                .zIndex(isAppearanceModeExpanded ? 64 : 0)

                // 文字サイズ（端末の設定に従う「自動」へ誘導する）
                VStack(alignment: .leading, spacing: 4) {
                    AZAdaptiveControlRow {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Label {
                                Text("font.size")
                                    .font(.callout)
                            } icon: {
                                Image(systemName: "textformat.size")
                                    .symbolRenderingMode(.hierarchical)
                            }
                            // タグと同じ項目別ヘルプを開く
                            ScreenHelpButton(page: .fontSize, isInline: true)
                        }
                    } control: {
                        // 「自動」の人には選択肢の代わりに、システム設定で変えられることを示す
                        if Self.showsFontScalePicker {
                            AZDropdownPicker(options: FontScale.allCases,
                                             selection: $fontScale,
                                             isExpanded: $isFontScaleExpanded,
                                             minWidth: 150) { scale in
                                Text(scale.localizedKey)
                            }
                        } else {
                            // 「設定アプリ」の部分だけ下線付きのリンクにし、押すと設定アプリを開く
                            Text(fontScaleSystemNote)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.trailing)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                    }

                    // 自動にしても次回起動までは選択肢が残るので、次回からの変更先を伝える
                    if Self.showsFontScalePicker && fontScale.followsSystem {
                        Text(fontScaleSystemNextNote)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .multilineTextAlignment(.trailing)
                    }
                }
                .zIndex(isFontScaleExpanded ? 63 : 0)


                // 行の表示行数を切り替える
                AZAdaptiveControlRow {
                    Label {
                        Text("details")
                            .font(.callout)
                    } icon: {
                        Image(systemName: "text.justify")
                            .symbolRenderingMode(.hierarchical)
                    }
                } control: {
                    AZDropdownPicker(options: RowTextLines.allCases,
                                     selection: $rowTextLines,
                                     isExpanded: $isRowTextLinesExpanded,
                                     minWidth: 150) { setting in
                        Text(setting.localizedKey)
                    }
                }
                .zIndex(isRowTextLinesExpanded ? 62 : 0)

                // 新規追加の位置（アイコン＋名称）
                AZAdaptiveControlRow {
                    Label {
                        Text("add.position")
                            .font(.callout)
                    } icon: {
                        Image(systemName: "plus.circle")
                            .symbolRenderingMode(.hierarchical)
                    }
                } control: {
                    AZDropdownPicker(options: InsertionPosition.allCases,
                                     selection: $insertionPosition,
                                     isExpanded: $isInsertionPositionExpanded,
                                     minWidth: 150) { position in
                        // プルダウンではアイコンだけだと意味が伝わりにくいので名称も添える
                        HStack(spacing: 6) {
                            Image(systemName: position.iconSFname)
                                .imageScale(.medium)
                                .symbolRenderingMode(.hierarchical)
                            Text(position.localizedKey)
                        }
                    }
                }
                .zIndex(isInsertionPositionExpanded ? 61 : 0)

                // 編集画面のデザイン（旧デザイン／新デザイン V3.6）。アイテム編集とパック・グループ編集シートに効く
                AZAdaptiveControlRow {
                    Label {
                        Text("setting.edit.layout")
                            .font(.callout)
                    } icon: {
                        Image(systemName: "square.and.pencil")
                            .symbolRenderingMode(.hierarchical)
                    }
                } control: {
                    AZDropdownPicker(options: EditLayout.allCases,
                                     selection: $editLayout,
                                     isExpanded: $isEditLayoutExpanded,
                                     minWidth: 150) { layout in
                        Text(layout.localizedKey)
                    }
                }
                .zIndex(isEditLayoutExpanded ? 60 : 0)

                // 手元にある数の呼び方（在庫数／用意数／準備数／所持数）
                AZAdaptiveControlRow {
                    Label {
                        Text("stock.term.setting")
                            .font(.callout)
                    } icon: {
                        Image(systemName: "number.circle")
                            .symbolRenderingMode(.hierarchical)
                    }
                } control: {
                    AZDropdownPicker(options: StockTerm.allCases,
                                     selection: $stockTerm,
                                     isExpanded: $isStockTermExpanded,
                                     minWidth: 150) { term in
                        Text(term.countKey)
                    }
                }
                .zIndex(isStockTermExpanded ? 59 : 0)

                // 必要重量を表示
                Toggle(isOn: $showNeedWeight) {
                    Label {
                        Text("show.needed.weight")
                            .font(.body)
                    } icon: {
                        Image(systemName: "scalemass")
                            .symbolRenderingMode(.hierarchical)
                    }
                }
                // 重量計1000gからkgで表示
                Toggle(isOn: $weightDisplayInKg) {
                    Label {
                        Text("scale.from.1000g.kg")
                            .font(.body)
                    } icon: {
                        Image(systemName: "scalemass.fill")
                            .symbolRenderingMode(.hierarchical)
                    }
                }
                // チェックと在庫を連動
                Toggle(isOn: $linkCheckWithStock) {
                    Label {
                        Text(stockTerm.filling("turn.check.fill.stock"))
                            .font(.body)
                    } icon: {
                        ZStack{
                            Image(systemName: "checkmark.circle")
                                .symbolRenderingMode(.hierarchical)
                        }
                    }
                }
                // チェックOFF時の在庫リセット設定
                Toggle(isOn: $linkCheckOffWithZero) {
                    Label {
                        Text(stockTerm.filling("turn.check.off.set.stock.0"))
                            .font(.body)
                    } icon: {
                        Image(systemName: "circle")
                            .symbolRenderingMode(.hierarchical)
                    }
                }
            }
            .onAppear {
                // GALoggerのため変更前の設定値を記録する
                ona_insertionPosition  = insertionPosition
                ona_showNeedWeight     = showNeedWeight
                ona_weightDisplayInKg  = weightDisplayInKg
                ona_linkCheckWithStock = linkCheckWithStock
                ona_linkCheckOffWithZero = linkCheckOffWithZero
                ona_appearanceMode     = appearanceMode
                ona_fontScale          = fontScale
                ona_rowTextLines       = rowTextLines
                ona_editLayout         = editLayout
                ona_stockTerm          = stockTerm
            }
            .onDisappear {
                // 変更あればGALogger送信する
                if let ona = ona_insertionPosition, ona != insertionPosition {
                    // 設定変更を匿名集計できる形で送信する
                    GALogger.log(.setting_changed(key: "insertion_position", value: insertionPosition.rawValue))
                }
                if let ona = ona_showNeedWeight, ona != showNeedWeight {
                    // 重量表示の変更を集計する
                    GALogger.log(.setting_changed(key: "show_need_weight", value: showNeedWeight.description))
                }
                if let ona = ona_weightDisplayInKg, ona != weightDisplayInKg {
                    // 単位変更の傾向を集計する
                    GALogger.log(.setting_changed(key: "weight_display_in_kg", value: weightDisplayInKg.description))
                }
                if let ona = ona_linkCheckWithStock, ona != linkCheckWithStock {
                    // チェックON時の在庫連動設定を集計する
                    GALogger.log(.setting_changed(key: "link_check_with_stock", value: linkCheckWithStock.description))
                }
                if let ona = ona_linkCheckOffWithZero, ona != linkCheckOffWithZero {
                    // チェックOFF時の在庫クリア設定を集計する
                    GALogger.log(.setting_changed(key: "link_check_off_with_zero", value: linkCheckOffWithZero.description))
                }
                if let ona = ona_appearanceMode, ona != appearanceMode {
                    // 外観モード切り替えを集計する
                    GALogger.log(.setting_changed(key: "appearance_mode", value: appearanceMode.rawValue))
                }
                if let ona = ona_fontScale, ona != fontScale {
                    // 文字サイズ変更を集計する
                    GALogger.log(.setting_changed(key: "font_scale", value: fontScale.rawValue))
                }
                if let ona = ona_rowTextLines, ona != rowTextLines {
                    // 行数設定の変更を集計してUI調整の傾向を知る
                    GALogger.log(.setting_changed(key: "row_text_lines", value: rowTextLines.rawValue))
                }
                if let ona = ona_editLayout, ona != editLayout {
                    // 編集画面のデザインがどちらに切り替えられるかを集計する
                    GALogger.log(.setting_changed(key: "edit_layout", value: editLayout.rawValue))
                }
                if let ona = ona_stockTerm, ona != stockTerm {
                    // 手元にある数の呼び方がどれに切り替えられるかを集計する
                    GALogger.log(.setting_changed(key: "stock_term", value: stockTerm.rawValue))
                }
            }
        }
    }
}

#Preview {
    SettingView()
        .environmentObject(UserIdStore())
}
