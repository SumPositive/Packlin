// 外部AIとの受け渡しで、端末の情報や元のパックを壊さないことを確認する
import Foundation
import Testing
@testable import Packlin

struct ExternalPackTests {
    // 画面を開き直しても入力内容が残り、クリアした対象だけが空になる
    @Test("新規作成と各パックの依頼文を分けて保持する")
    func requestDrafts() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var create = ExternalRequestDraft(packID: nil, defaults: defaults)
        var edit = ExternalRequestDraft(packID: "A", defaults: defaults)
        create.text = "沖縄旅行５泊"
        edit.text = "子ども用を追加\n雨具も必要"
        #expect(ExternalRequestDraft(packID: "A", defaults: defaults).text == edit.text)
        #expect(ExternalRequestDraft(packID: "B", defaults: defaults).text.isEmpty)
        ExternalRequestDraft.discardEdit(for: "A", defaults: defaults)
        #expect(ExternalRequestDraft(packID: "A", defaults: defaults).text.isEmpty)
        #expect(ExternalRequestDraft(packID: nil, defaults: defaults).text == create.text)
        create.text = ""
        #expect(ExternalRequestDraft(packID: nil, defaults: defaults).text.isEmpty)
    }

    // 初回の自動選択と明示的な選択の保持を端末の対応状況ごとに確認する
    @Test("Apple Intelligenceが利用できるときだけ初期選択する")
    func defaultAI() {
        #expect(PacklinAI.selection(saved: nil, appleAvailable: true) == .apple)
        #expect(PacklinAI.selection(saved: nil, appleAvailable: false) == nil)
        #expect(PacklinAI.selection(saved: PacklinAI.apple.rawValue, appleAvailable: false) == nil)
        for available in [true, false] {
            #expect(PacklinAI.selection(saved: "", appleAvailable: available) == nil)
            #expect(PacklinAI.selection(saved: PacklinAI.claude.rawValue, appleAvailable: available) == .claude)
            #expect(PacklinAI.selection(saved: PacklinAI.chatGPT.rawValue, appleAvailable: available) == .chatGPT)
        }
    }

    // コピー方式は依頼内容を起動URLに含めず、端末内生成では外部を開かない
    @Test("ClaudeとChatGPTはアプリと公式サイトを開ける形式にする")
    func copyDestinations() throws {
        #expect(PacklinAI.apple.chatLinks == nil)
        for provider in [PacklinAI.claude, .chatGPT] {
            let links = try #require(provider.chatLinks)
            #expect(links.app.scheme == provider.rawValue.lowercased())
            #expect(links.web.scheme == "https")
            #expect(links.web.host == (provider == .claude ? "claude.ai" : "chatgpt.com"))
            #expect(links.app.query == nil)
            #expect(links.web.query == nil)
        }
    }

    // 端末の対応状況と拡張機能の設定を反映し、連携実績を経路間で共有しない
    @Test("初回の追加判定をClaudeとChatGPTの各経路で分ける")
    func shortcutSetup() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(PacklinAI.apple.shortcut(appleAvailable: true, useExtension: true) == nil)
        #expect(!PacklinAI.apple.needsSetup(in: defaults))
        #expect(PacklinAI.chatGPT.shortcut(appleAvailable: false, useExtension: true) == .chatGPTApp)
        #expect(PacklinAI.chatGPT.shortcut(appleAvailable: true, useExtension: false) == .chatGPTApp)
        #expect(PacklinAI.chatGPT.shortcut(appleAvailable: true, useExtension: true) == .chatGPT)
        for route in [PacklinAI.claude, .chatGPTApp, .chatGPT] {
            #expect(route.needsSetup(in: defaults))
            route.markLinked(in: defaults)
            #expect(!route.needsSetup(in: defaults))
        }
    }

    // 外部AIの各経路で異なるショートカットを配布する
    @Test("共有リンクは重複せず、依頼情報を含まない")
    func shortcutInstallURLs() throws {
        var links = Set<URL>()
        for provider in PacklinAI.allCases where provider != .apple {
            let url = try #require(provider.installURL)
            #expect(url.absoluteString == "https://www.icloud.com/shortcuts/" + url.lastPathComponent)
            #expect(url.lastPathComponent.count == 32)
            links.insert(url)
        }
        #expect(links.count == 3)
    }

    // 受付番号はリンクだけで受け渡し、本文や元パックのIDをURLに入れない
    @Test("ショートカットの名前と入力を各AIで確認する")
    func shortcutURLs() throws {
        let ticket = UUID()
        // Apple Intelligenceは依頼URLも共有リンクも使用しない
        #expect(PacklinAI.apple.launchURL(ticket: ticket) == nil)
        #expect(PacklinAI.apple.installURL == nil)
        for provider in PacklinAI.allCases where provider != .apple {
            let url = try #require(provider.launchURL(ticket: ticket))
            let parts = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
            #expect(parts.scheme == "shortcuts")
            #expect(parts.host == "run-shortcut")
            #expect(parts.queryItems == [
                URLQueryItem(name: "name", value: provider.name),
                URLQueryItem(name: "input", value: "text"),
                URLQueryItem(name: "text", value: ticket.uuidString)
            ])
        }
    }

    // コピー・共有の依頼を再起動後に復元し、別パックや期限切れの回答を除く
    @Test("手動の修正依頼は元のパックに限って再開できる")
    func resumeManualRevision() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let original = source
        let id = UUID()
        let now = Date()
        let draft = ExternalRequestDraft(packID: "A", defaults: defaults)
        try draft.rememberRevision(id, source: original, now: now)
        let restored = ExternalRequestDraft(packID: "A", defaults: defaults)
        let other = ExternalRequestDraft(packID: "B", defaults: defaults)
        #expect(other.pendingRevision(for: original) == nil)
        let reply = #"{"requestID":"\#(id.uuidString)","name":"出張","items":[{"name":"服","ref":1}]}"#
        let result = try ExternalPack.preview(reply, source: original, requestID: restored.pendingRevision(for: original))
        #expect(result.dto.groups[0].items[0].memo == "非公開1")
        var changed = original
        changed.classifyMode = "tag"
        #expect(restored.pendingRevision(for: changed) == nil)
        try draft.rememberRevision(id, source: original, now: now)
        #expect(restored.pendingRevision(for: original, now: now + PacklinAIRequest.lifetime) == nil)
        try draft.rememberRevision(id, source: original)
        restored.clearRevision()
        #expect(draft.pendingRevision(for: original) == nil)
    }

    // アプリを開き直した場合と同じく、受け渡しのたびにファイルから読み直す
    @Test("依頼と回答は一度だけ渡し、元の内容と修正依頼を照合する")
    func shortcutRoundTrip() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let snapshot = source
        let pending = try PacklinAIRequest(text: "整理", packID: "private-id", source: snapshot, shortcut: .claude)
        let ticket = pending.ticket.uuidString
        try pending.store(at: url)
        #expect(throws: ShortcutFailure.expired) {
            _ = try PacklinAIRequest.finish(ticket, at: url)
        }
        let prompt = try PacklinAIRequest.takePrompt(ticket, at: url)
        let id = try #require(pending.requestID)
        #expect(prompt.contains(id.uuidString))
        #expect(!prompt.contains("private-id"))
        #expect(!prompt.contains(ticket))
        #expect(!prompt.contains("非公開"))
        #expect(throws: ShortcutFailure.expired) {
            _ = try PacklinAIRequest.takePrompt(ticket, at: url)
        }
        let received = try PacklinAIRequest.finish(ticket, at: url)
        #expect(received.shortcut == .claude)
        let matches = try received.matches(snapshot)
        #expect(matches)
        var changed = snapshot
        changed.classifyMode = "tag"
        let stale = try received.matches(changed)
        #expect(!stale)
        let reply = #"{"requestID":"\#(id.uuidString)","name":"出張","items":[{"name":"上着","ref":2}]}"#
        let result = try ExternalPack.preview(reply, source: snapshot, requestID: received.requestID)
        #expect(result.dto.groups.first?.items.first?.memo == "非公開2")
        #expect(throws: ShortcutFailure.expired) {
            _ = try PacklinAIRequest.finish(ticket, at: url)
        }
    }

    // 古い受付番号で最新の依頼を取り出したり消したりできないことを確認する
    @Test("別の依頼と30分以上前の依頼は拒否する")
    func shortcutLifetime() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let request = try PacklinAIRequest(text: "日帰り", packID: nil, source: nil, shortcut: .chatGPTApp)
        try request.store(at: url)
        #expect(throws: ShortcutFailure.expired) {
            _ = try PacklinAIRequest.takePrompt(UUID().uuidString, at: url)
        }
        let ticket = request.ticket.uuidString
        let current = try PacklinAIRequest.load(ticket, at: url, now: request.created.addingTimeInterval(1799))
        #expect(current.requestID == nil)
        #expect(throws: ShortcutFailure.expired) {
            _ = try PacklinAIRequest.load(ticket, at: url, now: request.created.addingTimeInterval(1800))
        }
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    // ヘルプに載せる例が実際の取り込み形式と一致することを確認する
    @Test("依頼文とヘルプで使う回答例を取り込める")
    func exampleReply() throws {
        let json = ExternalPack.exampleJSON
        let prompt = try ExternalPack.prompt(request: "旅行", source: nil)
        // 改行やインデントを含まない回答例にする
        let hasNewline = json.contains { $0.isNewline }
        #expect(!hasNewline)
        #expect(!json.contains(": "))
        #expect(prompt.contains(json))
        // コピーした依頼文の中の見本は回答として扱わない
        #expect(throws: ExternalPack.Failure.prompt) {
            _ = try ExternalPack.preview(prompt)
        }
        let result = try ExternalPack.preview(json)
        #expect(result.dto.importedItemCount == 1)
        #expect(result.dto.groups.first?.items.first?.need == 2)
    }


    // 端末のAIモデルを呼ばず、構造化された回答から保存前の内容を確認する
    @Test("端末内の新規作成はタグ式で数量と重量を引き継ぐ")
    func localCreation() throws {
        let draft = ExternalPack(name: "旅行", items: [
            .init(name: "靴下", need: 3, tags: ["衣類"], weight: 40)
        ])
        let preview = try draft.localPreview(source: nil)
        let item = try #require(preview.dto.groups.first?.items.first)
        #expect(preview.dto.classifyMode == "tag")
        #expect(preview.removed == nil)
        #expect(item.need == 3 && item.weight == 40)
    }

    @Test("変更のない行と、変更した行のメモ・進捗を維持する")
    func localEdits() throws {
        let draft = ExternalPack(name: "出張", items: [
            .init(name: "上着", need: 3, ref: 2),
            .init(name: "靴下", need: 2, group: "旅行")
        ])
        let preview = try draft.localPreview(source: source)
        let items = try #require(preview.dto.groups.first?.items)
        #expect(preview.removed == [])
        #expect(items.map(\.name) == ["服", "上着", "靴下"])
        #expect(items.first?.memo == "非公開1")
        let changed = try #require(items.first { $0.name == "上着" })
        #expect(changed.need == 3 && changed.stock == 2 && changed.check)
        #expect(changed.memo == "非公開2" && changed.weight == 180)
        #expect(changed.tags == ["衣類"])
    }

    @Test("削除は明示された番号だけを対象にし、変更と削除の競合は拒否する")
    func localRemoval() throws {
        let draft = ExternalPack(name: "出張", items: [.init(name: "上着", ref: 2)])
        let result = try draft.localPreview(source: source, removing: [1])
        #expect(result.removed == ["服"])
        #expect(result.dto.groups.first?.items.first?.memo == "非公開2")
        for invalid in [[2], [0], [1, 1], [3]] {
            #expect(throws: ExternalPack.Failure.reference) {
                _ = try draft.localPreview(source: source, removing: invalid)
            }
        }
    }

    // 同名の2件を番号で区別し、メモと進捗の引き継ぎも検証する
    private var source: PackJsonDTO {
        let items = [1, 2].map { index in
            PackJsonDTO.Group.Item(id: nil, order: nil, name: "服", memo: "非公開\(index)",
                                   check: index == 2, stock: index, need: 2, weight: 180, tags: ["衣類"])
        }
        let group = PackJsonDTO.Group(id: nil, order: nil, name: "旅行", memo: "非公開", items: items)
        return PackJsonDTO(productName: PACK_JSON_DTO_PRODUCT_NAME, copyright: PACK_JSON_DTO_COPYRIGHT,
                           version: PACK_JSON_DTO_VERSION, id: nil, order: nil, name: "出張", memo: "非公開",
                           createdAt: Date(), groups: [group], classifyMode: "group")
    }

    @Test("回答の前後の説明を除き、必要数の初期値とタグを整える")
    func fencedJSON() throws {
        let text = """
        持ち物です
        ```json
        {"name":"出張","items":[{"name":"充電器","tags":[" 必須 ","必須"]}]}
        ```
        """
        let result = try ExternalPack.preview(text)
        #expect(result.dto.classifyMode == "tag")
        #expect(result.dto.groups.first?.isTagModeGroup == true)
        let item = try #require(result.dto.groups.first?.items.first)
        #expect(item.need == 1)
        #expect(item.tags == ["必須"])
        #expect(result.removed == nil)
    }

    @Test("依頼文にメモや進捗を含めず同名の元項目を区別する")
    func revision() throws {
        let original = source
        let id = UUID()
        let prompt = try ExternalPack.prompt(request: "整理", source: original, requestID: id)
        #expect(prompt.contains(id.uuidString))
        #expect(!prompt.contains("非公開"))
        #expect(!prompt.contains("\"stock\""))
        #expect(!prompt.contains("\"check\""))
        #expect(prompt.contains("\"ref\":2"))
        let text = #"{"requestID":"\#(id.uuidString)","name":"出張","items":[{"name":"シャツ","ref":2},{"name":"靴","group":"旅行"}]}"#
        let result = try ExternalPack.preview(text, source: original, requestID: id)
        #expect(result.removed == ["服"])
        #expect(result.dto.groups.count == 1)
        let item = try #require(result.dto.groups.first?.items.first)
        #expect(item.memo == "非公開2")
        #expect(item.check && item.stock == 2 && item.weight == 180)
        #expect(result.dto.memo == original.memo)
        #expect(result.dto.classifyMode == "group")
    }

    // 同じ連番でも、依頼が異なる回答や識別子のない旧形式では上書きさせない
    // 外部から開いた回答を照合し、新規パックへの取り違えを防ぐ
    @Test("直接開いた修正回答は依頼を照合してから元の進捗を引き継ぐ")
    func directRevision() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let draft = ExternalRequestDraft(packID: "A", defaults: defaults)
        let id = UUID()
        let snapshot = source
        try draft.rememberRevision(id, source: snapshot)
        let reply = #"{"requestID":"\#(id.uuidString)","name":"出張","items":[{"name":"上着","ref":2}]}"#
        let result = try ExternalPack.preview(reply) { received in
            guard draft.hasRevision(received), draft.pendingRevision(for: snapshot) == received else {
                throw ExternalPack.Failure.reference
            }
            return snapshot
        }
        #expect(result.dto.groups[0].items[0].check)
        #expect(result.dto.groups[0].items[0].memo == "非公開2")
        #expect(result.removed != nil)
        #expect(!draft.hasRevision(UUID()))
        // 修正先が不明な回答と依頼番号のない参照を新規作成では受け付けない
        for text in [reply, #"{"name":"旅行","items":[{"name":"服","ref":1}]}"#] {
            #expect(throws: ExternalPack.Failure.reference) {
                _ = try ExternalPack.preview(text)
            }
        }
    }

    @Test("最新の修正依頼と回答の識別子が一致しなければ拒否する")
    func mismatchedRevision() {
        let id = UUID()
        let reply = #"{"requestID":"\#(id.uuidString)","name":"出張","items":[{"name":"服","ref":1}]}"#
        let legacy = #"{"name":"出張","items":[{"name":"服","ref":1}]}"#
        #expect(throws: ExternalPack.Failure.reference) {
            _ = try ExternalPack.preview(reply, source: source, requestID: UUID())
        }
        #expect(throws: ExternalPack.Failure.reference) {
            _ = try ExternalPack.preview(legacy, source: source, requestID: id)
        }
        #expect(throws: ExternalPack.Failure.reference) {
            _ = try ExternalPack.preview(reply, source: source)
        }
    }

    @Test("照合できない回答と共有ファイルは修正時だけ再依頼を求める")
    func newOnly() throws {
        let raw = #"{"name":"出張","items":[{"name":"服"}]}"#
        let native = String(decoding: try JSONEncoder().encode(source), as: UTF8.self)
        // 新規作成ではどちらもこれまでどおり取り込める
        for text in [raw, native] {
            #expect(throws: ExternalPack.Failure.reference) {
                _ = try ExternalPack.preview(text, source: source)
            }
            let result = try ExternalPack.preview(text)
            #expect(result.removed == nil)
            #expect(result.dto.importedItemCount == (text == raw ? 1 : 2))
        }
    }

    @Test("不正な回答やバックアップを単体のパックとして取り込まない")
    func invalid() {
        // 依頼の照合を通したうえで、値と連番の検証を確認する
        let id = UUID()
        for text in [
            #"{"packs":[]}"#,
            #"{"requestID":"\#(id.uuidString)","name":"A","items":[]}"#,
            #"{"requestID":"\#(id.uuidString)","name":"A","items":[{"name":"B","need":-1}]}"#,
            #"{"requestID":"\#(id.uuidString)","name":"A","items":[{"name":"B","ref":0}]}"#,
            #"{"requestID":"\#(id.uuidString)","name":"A","items":[{"name":"B","ref":1},{"name":"C","ref":1}]}"#
        ] {
            #expect(throws: ExternalPack.Failure.self) {
                _ = try ExternalPack.preview(text, source: source, requestID: id)
            }
        }
    }
}
