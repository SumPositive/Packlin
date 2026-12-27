// 外部AIには短いJSONだけを渡し、端末のIDや進捗は公開しない
import Foundation

// 入力した依頼文だけを新規作成用とパックごとの修正用に分けて保持する
struct ExternalRequestDraft {
    private let defaults: UserDefaults
    private let key: String
    // 依頼文とは別に、回答の照合に必要な情報だけをパックごとに保持する
    private struct Revision: Codable {
        let id: UUID
        let fingerprint: Data
        let created: Date
    }
    private var revisionKey: String { "external.pending." + key }

    func rememberRevision(_ id: UUID, source: PackJsonDTO, now: Date = Date()) throws {
        let revision = Revision(id: id, fingerprint: try PacklinAIRequest.digest(source), created: now)
        defaults.set(try JSONEncoder().encode(revision), forKey: revisionKey)
    }

    // 回答ファイルを直接開いたときは、依頼番号が一致したパックだけ内容を照合する
    func hasRevision(_ id: UUID) -> Bool {
        guard let data = defaults.data(forKey: revisionKey),
              let revision = try? JSONDecoder().decode(Revision.self, from: data) else { return false }
        return revision.id == id
    }

    // 再起動後も元のパックが変わっていない場合だけ照合番号を戻す
    func pendingRevision(for source: PackJsonDTO, now: Date = Date()) -> UUID? {
        guard let data = defaults.data(forKey: revisionKey) else { return nil }
        guard let revision = try? JSONDecoder().decode(Revision.self, from: data),
              revision.created <= now, now.timeIntervalSince(revision.created) < PacklinAIRequest.lifetime,
              let digest = try? PacklinAIRequest.digest(source), digest == revision.fingerprint else {
            clearRevision()
            return nil
        }
        return revision.id
    }

    func clearRevision() {
        defaults.removeObject(forKey: revisionKey)
    }

    var text: String {
        didSet {
            if text.isEmpty {
                defaults.removeObject(forKey: key)
            } else {
                defaults.set(text, forKey: key)
            }
        }
    }

    // パック削除時に対応する修正用の依頼文も消せるようキーを共通化する
    private static func editKey(_ id: M1Pack.ID) -> String { "external.draft.edit." + id }

    static func discardEdit(for id: M1Pack.ID, defaults: UserDefaults = .standard) {
        ExternalRequestDraft(packID: id, defaults: defaults).clearRevision()
        defaults.removeObject(forKey: editKey(id))
    }

    init(packID: M1Pack.ID?, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        key = packID.map { Self.editKey($0) } ?? "external.draft.create"
        text = defaults.string(forKey: key) ?? ""
    }
}

struct ExternalPack: Codable {
    struct Item: Codable {
        let name: String
        var need: Int?
        var tags: [String]?
        var weight: Int?
        var memo: String?
        var ref: Int?
        var group: String?
    }

    let name: String
    var memo: String?
    let items: [Item]
    // 修正依頼ごとに発行し、端末やパックの内部IDは渡さない
    var requestID: UUID?

    enum Failure: LocalizedError {
        case format, size, backup, reference, prompt
        var errorDescription: String? {
            switch self {
            case .prompt: String(localized: "external.help.paste")
            case .format: String(localized: "external.invalid")
            case .size: String(localized: "external.size")
            case .backup: String(localized: "external.backup")
            case .reference: String(localized: "external.reference")
            }
        }
    }

    // 依頼文とヘルプには、文字列内の空白を保った1行のJSONを使う
    static var exampleJSON: String {
        let item = Item(name: String(localized: "external.help.shirt"), need: 2,
                        tags: [String(localized: "external.help.clothing")])
        let example = Self(name: String(localized: "external.help.trip"), items: [item])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(example) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    // 端末内モデルと外部AIで同じ連番を使い、メモや進捗を渡さない
    static func revisionInput(_ source: PackJsonDTO, requestID: UUID? = nil) -> Self {
        var rows: [Item] = []
        for group in source.groups {
            for item in group.items {
                rows.append(Item(name: item.name, need: item.need, tags: item.tags,
                                 weight: item.weight, ref: rows.count + 1, group: group.name))
            }
        }
        return Self(name: source.name, items: rows, requestID: requestID)
    }

    // コピーと共有で同じ依頼文を使用する。メモ・用意数・チェックは除外する
    static func prompt(request: String, source: PackJsonDTO?, requestID: UUID? = nil) throws -> String {
        var lines = [String(localized: "external.instructions"), exampleJSON]
        if let source {
            guard let requestID else { throw Failure.reference }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            let data = try encoder.encode(revisionInput(source, requestID: requestID))
            lines.append(String(localized: "external.revise.instructions"))
            lines.append(String(decoding: data, as: UTF8.self))
        }
        lines.append(request)
        return lines.joined(separator: "\n\n")
    }

    // iCloud Driveも含め、ファイルを開ける間に上限付きで読み込む
    static let maxBytes = 4 * 1024 * 1024
    static func read(_ url: URL) throws -> String {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var error: NSError?
        var result: Result<String, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &error) { file in
            result = Result {
                let handle = try FileHandle(forReadingFrom: file)
                defer { try? handle.close() }
                let data = try handle.read(upToCount: maxBytes + 1) ?? Data()
                guard data.count <= maxBytes else { throw Failure.size }
                guard let text = String(data: data, encoding: .utf8) else { throw Failure.format }
                return text
            }
        }
        if let error { throw error }
        guard let result else { throw Failure.format }
        return try result.get()
    }

    struct Preview {
        let dto: PackJsonDTO
        // 既存項目を参照できる簡易形式だけ、元パックへの反映を許可する
        let removed: [String]?
    }

    static func preview(_ text: String, source: PackJsonDTO? = nil, requestID: UUID? = nil,
                        resolveRevision: (UUID) throws -> PackJsonDTO = { _ in throw Failure.reference }) throws -> Preview {
        // コードフェンスや回答の前後の説明は除き、複数のJSONは拒否する
        guard text.utf8.count <= maxBytes else { throw Failure.size }
        // 回答の代わりに依頼文を貼り付けても、見本のJSONを取り込まない
        guard !text.hasPrefix(String(localized: "external.instructions") + "\n\n" + exampleJSON) else {
            throw Failure.prompt
        }
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end else {
            throw Failure.format
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.hasPrefix("["), !trimmed.hasSuffix("]") else { throw Failure.format }
        let data = Data(text[start...end].utf8)
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Failure.format
        }
        if object["packs"] != nil { throw Failure.backup }
        let decoder = JSONDecoder()
        if object["groups"] != nil {
            // 通常の共有ファイルはヘッダーを検証し、新規追加だけを許可する
            guard let dto = try? decoder.decode(PackJsonDTO.self, from: data),
                  dto.productName == PACK_JSON_DTO_PRODUCT_NAME, dto.copyright == PACK_JSON_DTO_COPYRIGHT,
                  dto.version == PACK_JSON_DTO_VERSION else { throw Failure.format }
            // 通常の共有ファイルは元のアイテムと照合できない
            guard source == nil, object["requestID"] == nil else { throw Failure.reference }
            return Preview(dto: dto, removed: nil)
        }
        guard let response = try? decoder.decode(Self.self, from: data),
              !response.items.isEmpty else { throw Failure.format }
        // 別の依頼の連番でメモや進捗を引き継がないよう、項目の照合前に確認する
        if source != nil {
            guard let requestID, response.requestID == requestID else { throw Failure.reference }
        } else if let id = response.requestID {
            // 修正回答を新規パックとして扱わず、照合済みの元データを必須にする
            return try response.convert(resolveRevision(id))
        } else if response.items.contains(where: { $0.ref != nil }) {
            throw Failure.reference
        }
        return try response.convert(source)
    }

    // 端末内の回答は変更分だけを反映する。回答にない元の項目も残す
    func localPreview(source: PackJsonDTO?, removing: [Int] = []) throws -> Preview {
        guard let source else {
            guard !items.isEmpty, removing.isEmpty, items.allSatisfy({ $0.ref == nil }) else { throw Failure.format }
            return try convert(nil)
        }
        var original = Self.revisionInput(source).items
        var additions: [Item] = []
        var used = Set<Int>()
        for ref in removing {
            guard 1 <= ref, ref <= original.count, used.insert(ref).inserted else { throw Failure.reference }
        }
        for item in items {
            guard let ref = item.ref else {
                additions.append(item)
                continue
            }
            guard 1 <= ref, ref <= original.count, used.insert(ref).inserted else { throw Failure.reference }
            original[ref - 1] = item
        }
        // 削除対象は番号でまとめて除き、残りの順序と元の連番を保つ
        let deleted = Set(removing)
        original.removeAll { deleted.contains($0.ref ?? 0) }
        return try Self(name: name, items: original + additions).convert(source)
    }

    // 元のグループ構成と進捗は端末上のデータから復元する
    private func convert(_ source: PackJsonDTO?) throws -> Preview {
        typealias Group = PackJsonDTO.Group
        let oldGroups = source?.groups ?? []
        let old = oldGroups.enumerated().flatMap { index, group in
            group.items.map { (index, $0) }
        }
        var used = Set<Int>()
        var groups = oldGroups.map { Group(id: nil, order: nil, name: $0.name, memo: $0.memo,
                                            items: [], isTagModeGroup: $0.isTagModeGroup) }
        var buckets = Array(repeating: [Group.Item](), count: groups.count)
        let tagMode = source == nil || source?.classifyMode == PackClassifyMode.tag.rawValue
        var target = groups.firstIndex { $0.isTagModeGroup == true }
        var names: [String: Int] = [:]
        for (index, group) in groups.enumerated() where group.isTagModeGroup != true {
            names[group.name] = index
        }
        for item in items {
            var original: Group.Item?
            var destination: Int?
            if let ref = item.ref, source != nil {
                guard 1 <= ref, ref <= old.count, used.insert(ref).inserted else { throw Failure.reference }
                destination = old[ref - 1].0
                original = old[ref - 1].1
            }
            let title = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let need = item.need ?? original?.need ?? 1
            let weight = item.weight ?? original?.weight ?? 0
            guard (!title.isEmpty || original != nil), title.count <= APP_MAX_NAME_LEN,
                  (0...APP_MAX_NEED_NUM).contains(need), (0...APP_MAX_WEIGHT_NUM).contains(weight) else {
                throw Failure.format
            }

            // 新規項目はタグ式なら専用グループ、グループ式なら指定された分類へ入れる
            if destination == nil {
                let label = tagMode ? "" : String((item.group ?? item.tags?.first ?? "").prefix(APP_MAX_NAME_LEN))
                if let existing = tagMode ? target : names[label] {
                    destination = existing
                } else {
                    destination = groups.count
                    if tagMode { target = groups.count } else { names[label] = groups.count }
                    groups.append(Group(id: nil, order: nil, name: label, memo: "", items: [],
                                        isTagModeGroup: tagMode ? true : nil))
                    buckets.append([])
                }
            }
            guard let destination else { throw Failure.format }
            let tags = M3Item.sanitizedTags(item.tags ?? original?.tags ?? [])
            buckets[destination].append(Group.Item(id: nil, order: nil, name: title,
                memo: original?.memo ?? String((item.memo ?? "").prefix(APP_MAX_MEMO_LEN)),
                check: original?.check ?? false, stock: original?.stock, need: need, weight: weight, tags: tags))
        }
        let output = groups.enumerated().map { index, group in
            Group(id: nil, order: nil, name: group.name, memo: group.memo,
                  items: buckets[index], isTagModeGroup: group.isTagModeGroup)
        }
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard title.count <= APP_MAX_NAME_LEN, !title.isEmpty || source != nil else { throw Failure.format }
        let dto = PackJsonDTO(productName: PACK_JSON_DTO_PRODUCT_NAME, copyright: PACK_JSON_DTO_COPYRIGHT,
            version: PACK_JSON_DTO_VERSION, id: nil, order: nil, name: title,
            memo: source?.memo ?? String((memo ?? "").prefix(APP_MAX_MEMO_LEN)),
            createdAt: source?.createdAt ?? Date(), groups: output,
            classifyMode: tagMode ? PackClassifyMode.tag.rawValue : PackClassifyMode.group.rawValue)
        let missing = old.indices.filter { !used.contains($0 + 1) }.map { old[$0].1.name }
        // 元のアイテムがあるのに一件も照合できない場合は再依頼を案内する
        guard old.isEmpty || !used.isEmpty else { throw Failure.reference }
        return Preview(dto: dto, removed: source == nil ? nil : missing)
    }
}
