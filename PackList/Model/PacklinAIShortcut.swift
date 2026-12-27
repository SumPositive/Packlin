// ショートカットにはランダムな受付番号だけを渡し、依頼と回答を端末内で照合する
import AppIntents
import CryptoKit
import Foundation
import FoundationModels

enum PacklinAI: String, CaseIterable, Identifiable, Codable {
    case claude = "Claude"
    case chatGPT = "ChatGPT"
    case chatGPTApp = "ChatGPT App"
    case apple = "Apple Intelligence"

    var id: String { rawValue }
    var name: String { "Packlin " + rawValue }

    // 依頼文はURLに含めず、アプリを開けなければ公式サイトへ移る
    var chatLinks: (app: URL, web: URL)? {
        let scheme: String
        let site: String
        switch self {
        case .claude:
            scheme = "claude://"
            site = "https://claude.ai/new"
        case .chatGPT, .chatGPTApp:
            scheme = "chatgpt://"
            site = "https://chatgpt.com/"
        case .apple:
            return nil
        }
        guard let app = URL(string: scheme), let web = URL(string: site) else { return nil }
        return (app, web)
    }

    // 追加用の公開リンクには依頼内容や受付番号を含めない
    var installURL: URL? {
        switch self {
        case .claude: URL(string: "https://www.icloud.com/shortcuts/b8cec27a9d46497ab5eb0a993da92318")
        case .chatGPTApp: URL(string: "https://www.icloud.com/shortcuts/fcab32d8672e481781d5f4ce10f729b1")
        case .chatGPT: URL(string: "https://www.icloud.com/shortcuts/c5f2a6628d1c4ef18bc51c2320ff26ca")
        case .apple: nil
        }
    }

    // OSのバージョンに加え、端末の設定・モデルの準備状況・対応言語を確認する
    static var appleAvailable: Bool {
        guard #available(iOS 26, *) else { return false }
        let model = SystemLanguageModel.default
        return model.isAvailable && model.supportsLocale()
    }

    // 保存値がない場合だけ自動で選び、明示的な未選択は空文字で保持する
    static func selection(saved: String?, appleAvailable: Bool) -> PacklinAI? {
        guard let saved else { return appleAvailable ? .apple : nil }
        guard let ai = PacklinAI(rawValue: saved) else { return nil }
        if ai == .apple && !appleAvailable { return nil }
        return ai == .chatGPTApp ? .chatGPT : ai
    }

    // 選択、再追加、実行で同じショートカットを使う
    func shortcut(appleAvailable: Bool, useExtension: Bool) -> PacklinAI? {
        switch self {
        case .apple: nil
        case .chatGPT: appleAvailable && useExtension ? .chatGPT : .chatGPTApp
        case .claude, .chatGPTApp: self
        }
    }

    // 共有リンクを開いただけでは追加を確認できないため、回答の検証後に経路ごとに記録する
    private var linkedKey: String { "external.linked." + rawValue }

    func needsSetup(in defaults: UserDefaults = .standard) -> Bool {
        installURL != nil && !defaults.bool(forKey: linkedKey)
    }

    func markLinked(in defaults: UserDefaults = .standard) {
        guard installURL != nil else { return }
        defaults.set(true, forKey: linkedKey)
    }

    func launchURL(ticket: UUID) -> URL? {
        guard self != .apple else { return nil }
        var url = URLComponents()
        url.scheme = "shortcuts"
        url.host = "run-shortcut"
        url.queryItems = [
            URLQueryItem(name: "name", value: name),
            URLQueryItem(name: "input", value: "text"),
            URLQueryItem(name: "text", value: ticket.uuidString)
        ]
        return url.url
    }
}

// アプリ終了後も元のパックを確認できるよう、内容の照合値と受付情報を一時保存する
struct PacklinAIRequest: Codable {
    let ticket: UUID
    let created: Date
    let packID: M1Pack.ID?
    let requestID: UUID?
    let fingerprint: Data?
    // 旧版で保存した受付情報も読み込めるよう、依頼元の経路は省略可能にする
    let shortcut: PacklinAI?
    private(set) var prompt: String?

    init(text: String, packID: M1Pack.ID?, source: PackJsonDTO?, shortcut: PacklinAI) throws {
        self.shortcut = shortcut
        guard (packID == nil) == (source == nil) else { throw ExternalPack.Failure.reference }
        ticket = UUID()
        created = Date()
        self.packID = packID
        let id = source == nil ? nil : UUID()
        requestID = id
        fingerprint = try source.map(Self.digest)
        let message = try ExternalPack.prompt(request: text, source: source, requestID: id)
        guard message.utf8.count <= ExternalPack.maxBytes else { throw ExternalPack.Failure.size }
        prompt = message
    }

    // 手動の依頼も同じ方法で元パックの変更を検出する
    static func digest(_ source: PackJsonDTO) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return Data(SHA256.hash(data: try encoder.encode(source)))
    }

    func matches(_ source: PackJsonDTO?) throws -> Bool {
        try source.map(Self.digest) == fingerprint
    }

    // 最新の依頼だけを保持し、端末ロック中の読み出しとバックアップを避ける
    static let lifetime: TimeInterval = 30 * 60
    static let location = URL.cachesDirectory.appendingPathComponent("PacklinAIRequest.json")

    func store(at url: URL = location) throws {
        try JSONEncoder().encode(self).write(to: url, options: [.atomic, .completeFileProtection])
    }

    static func load(_ ticket: String, at url: URL = location, now: Date = Date()) throws -> Self {
        guard let data = try? Data(contentsOf: url),
              let pending = try? JSONDecoder().decode(Self.self, from: data),
              pending.ticket == UUID(uuidString: ticket) else { throw ShortcutFailure.expired }
        let age = now.timeIntervalSince(pending.created)
        guard 0 <= age, age < lifetime else {
            try? FileManager.default.removeItem(at: url)
            throw ShortcutFailure.expired
        }
        return pending
    }

    // AIに渡す依頼文は一度取り出したらファイルから消す
    static func takePrompt(_ ticket: String, at url: URL = location) throws -> String {
        var pending = try load(ticket, at: url)
        guard let text = pending.prompt else { throw ShortcutFailure.expired }
        pending.prompt = nil
        try pending.store(at: url)
        return text
    }

    static func finish(_ ticket: String, at url: URL = location) throws -> Self {
        let pending = try load(ticket, at: url)
        guard pending.prompt == nil else { throw ShortcutFailure.expired }
        try FileManager.default.removeItem(at: url)
        return pending
    }

    // 未送信の依頼が残っていても期限を過ぎたら次の起動時に削除する
    static func removeExpired() {
        guard let data = try? Data(contentsOf: location) else { return }
        guard let pending = try? JSONDecoder().decode(Self.self, from: data),
              Date().timeIntervalSince(pending.created) < lifetime else {
            discard()
            return
        }
    }

    static func discard() {
        try? FileManager.default.removeItem(at: location)
    }
}

enum ShortcutFailure: LocalizedError {
    case expired
    var errorDescription: String? { String(localized: "ai.expired") }
}

// 受付番号はショートカットの入力から取得し、AIへの依頼文には含めない
struct PacklinPromptIntent: AppIntent {
    static var title: LocalizedStringResource = "ai.intent.prompt"
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    @Parameter(title: "ai.ticket") var ticket: String

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let prompt = try PacklinAIRequest.takePrompt(ticket)
        return .result(value: prompt)
    }
}

// 回答受け取りではPacklinを開き、保存の判断はプレビュー画面に任せる
struct PacklinReplyIntent: AppIntent {
    static var title: LocalizedStringResource = "ai.intent.reply"
    // iOS 18でも回答受け取り時にアプリを前面へ戻す
    static var openAppWhenRun: Bool { true }
    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { .foreground }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    @Parameter(title: "ai.ticket") var ticket: String
    @Parameter(title: "external.reply") var answer: String

    @MainActor
    func perform() async throws -> some IntentResult {
        #if DEBUG
        // 復帰確認中も回答は受け取り、パックへの保存時に編集権を確認する
        let sync = DebugCloudSync.shared
        guard !sync.locked || sync.editorSuspended else { throw ShortcutFailure.expired }
        #endif
        guard answer.utf8.count <= ExternalPack.maxBytes else { throw ExternalPack.Failure.size }
        let pending = try PacklinAIRequest.finish(ticket)
        ExternalPackInbox.shared.receive(pending, answer: answer)
        return .result()
    }
}
