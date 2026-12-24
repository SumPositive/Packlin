#if DEBUG
// パックごとに変更を判定し、送信がすべて成功してから一覧を切り替える
import CloudKit
import CryptoKit
import Foundation

struct DebugCloudPacks {
    typealias Snapshot = UndoStackService.Snapshot

    // 一度保存したパックは更新せず、変更時には新しいレコードを作る
    struct Entry: Codable, Equatable {
        let name: String
        let digest: Data
        var id: CKRecord.ID { CKRecord.ID(recordName: name) }
    }
    let entries: [Entry]
    let uploads: [(Entry, Data)]
    let removed: [Entry]

    init(snapshot: Snapshot, previous: [Entry]) throws {
        try snapshot.validateCloudIDs()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var reusable = Dictionary(previous.map { ($0.digest, $0) }, uniquingKeysWith: { first, _ in first })
        var next: [Entry] = []
        var changed: [(Entry, Data)] = []
        for pack in snapshot.packs {
            let data = try encoder.encode(pack)
            // IDと並び順も含む。再起動後も未変更のパックを再送しない
            let digest = Data(SHA256.hash(data: data))
            if let old = reusable.removeValue(forKey: digest) {
                next.append(old)
            } else {
                let entry = Entry(name: "pack-" + UUID().uuidString, digest: digest)
                changed.append((entry, data))
                next.append(entry)
            }
        }
        entries = next
        uploads = changed
        removed = Array(reusable.values)
    }

    static func index(_ record: CKRecord) throws -> [Entry] {
        guard let version = record["version"] as? String, ["3", "4"].contains(version) else { return [] }
        guard let data = record["manifest"] as? Data else { throw DebugCloudError.invalid }
        let entries = try JSONDecoder().decode([Entry].self, from: data)
        // 壊れた一覧から無関係なレコードの取得・削除を行わない
        var names = Set<String>()
        for entry in entries {
            guard entry.name.hasPrefix("pack-"), UUID(uuidString: String(entry.name.dropFirst(5))) != nil,
                  names.insert(entry.name).inserted else { throw DebugCloudError.invalid }
        }
        return entries
    }

    // 添付ファイルはCloudKitへの送信完了まで保持する
    func upload(to database: CKDatabase) async throws {
        for start in stride(from: 0, to: uploads.count, by: 50) {
            try Task.checkCancellation()
            var files: [URL] = []
            defer { for file in files { try? FileManager.default.removeItem(at: file) } }
            var records: [CKRecord] = []
            for (entry, data) in uploads[start..<min(start + 50, uploads.count)] {
                let record = CKRecord(recordType: "PacklinPack", recordID: entry.id)
                if DebugCloudSync.usesInlineData(byteCount: data.count) {
                    record["packData"] = data as NSData
                } else {
                    let url = FileManager.default.temporaryDirectory.appendingPathComponent(entry.name)
                    try data.write(to: url, options: .atomic)
                    files.append(url)
                    record["payload"] = CKAsset(fileURL: url)
                }
                records.append(record)
            }
            let result = try await database.modifyRecords(saving: records, deleting: [],
                                                          savePolicy: .ifServerRecordUnchanged, atomically: false)
            for record in records {
                guard let saved = result.saveResults[record.recordID] else { throw DebugCloudError.unavailable }
                _ = try saved.get()
            }
        }
    }

    // アカウントごとに内容の一致を確認したパックを再利用する
    actor DownloadCache {
        private let directory: URL
        private var account: String?
        private var recent: [Data: Snapshot.Pack] = [:]

        init(directory: URL = URL.cachesDirectory.appending(path: "DebugCloudPacks", directoryHint: .isDirectory)) {
            self.directory = directory
        }

        // レコード名やパック名をファイル名に使わず、内容の変更時だけ別ファイルにする
        private func key(_ data: Data) -> String {
            data.map { String(format: "%02x", $0) }.joined()
        }

        func load(_ entries: [Entry], account: String, local: Snapshot?,
                  fetch: ([Entry]) async throws -> [String: Data]) async throws -> Snapshot {
            try Task.checkCancellation()
            let folder = directory.appending(path: key(Data(SHA256.hash(data: Data(account.utf8)))), directoryHint: .isDirectory)
            let needed = Set(entries.map(\.digest))
            guard needed.count == entries.count, needed.allSatisfy({ $0.count == SHA256.Digest.byteCount }) else {
                throw DebugCloudError.invalid
            }
            var packs = self.account == account ? recent.filter { needed.contains($0.key) } : [:]
            // 再起動後やキャッシュ消去後も、端末の実データと一致するものは再取得しない
            if packs.count != entries.count, let local {
                let knownIDs = Set(packs.values.map(\.id))
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys]
                for pack in local.packs where !knownIDs.contains(pack.id) {
                    try Task.checkCancellation()
                    let digest = Data(SHA256.hash(data: try encoder.encode(pack)))
                    if needed.contains(digest) { packs[digest] = pack }
                }
            }

            // 閲覧中など端末の保存内容と違う版は、前回受信したデータも照合する
            var missing: [Entry] = []
            for entry in entries where packs[entry.digest] == nil {
                try Task.checkCancellation()
                let url = folder.appending(path: key(entry.digest))
                if let data = try? Data(contentsOf: url), Data(SHA256.hash(data: data)) == entry.digest,
                   let pack = try? JSONDecoder().decode(Snapshot.Pack.self, from: data) {
                    packs[entry.digest] = pack
                } else {
                    missing.append(entry)
                }
            }

            // 未取得・破損・変更のあったパックだけを最大50件ずつ受信する
            if !missing.isEmpty {
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            }
            for start in stride(from: 0, to: missing.count, by: 50) {
                try Task.checkCancellation()
                let batch = Array(missing[start..<min(start + 50, missing.count)])
                let bytes = try await fetch(batch)
                for entry in batch {
                    guard let data = bytes[entry.name], Data(SHA256.hash(data: data)) == entry.digest else {
                        throw DebugCloudError.invalid
                    }
                    packs[entry.digest] = try JSONDecoder().decode(Snapshot.Pack.self, from: data)
                    // キャッシュの保存に失敗しても同期自体は継続する
                    try? data.write(to: folder.appending(path: key(entry.digest)), options: .atomic)
                }
            }
            try Task.checkCancellation()
            // 一覧の順序と削除をそのまま反映し、不完全な結果は渡さない
            let snapshot = Snapshot(packs: try entries.map { entry in
                guard let pack = packs[entry.digest] else { throw DebugCloudError.invalid }
                return pack
            })
            try snapshot.validateCloudIDs()
            // 一覧にない古いキャッシュだけを削除する
            if (self.account != account || !needed.isSubset(of: recent.keys) || recent.count != needed.count),
               let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil),
               !files.isEmpty {
                let names = Set(needed.map(key))
                for file in files where !names.contains(file.lastPathComponent) {
                    try? FileManager.default.removeItem(at: file)
                }
            }
            self.account = account
            recent = packs
            return snapshot
        }
    }

    // 本体は一覧との照合で不足したレコードだけ取得する
    static func download(_ batch: [Entry], from database: CKDatabase) async throws -> [String: Data] {
        let results = try await database.records(for: batch.map(\.id), desiredKeys: ["packData", "payload"])
        return try bytes(batch, results: results)
    }

    // 受信前に編集側が一覧を更新して古いパックを消した場合は、一覧から取り直せるよう区別する
    static func bytes(_ batch: [Entry], results: [CKRecord.ID: Result<CKRecord, any Error>]) throws -> [String: Data] {
        var bytes: [String: Data] = [:]
        for entry in batch {
            guard let result = results[entry.id] else { throw DebugCloudError.invalid }
            let record: CKRecord
            do {
                record = try result.get()
            } catch let error as CKError where error.code == .unknownItem {
                throw DebugCloudError.packsMoved
            }
            if let data = record["packData"] as? Data {
                bytes[entry.name] = data
            } else if let asset = record["payload"] as? CKAsset, let url = asset.fileURL {
                bytes[entry.name] = try Data(contentsOf: url)
            } else {
                throw DebugCloudError.invalid
            }
        }
        return bytes
    }

    // 削除できたか、すでに存在しないことを確認できた名前だけを返す
    static func delete(_ names: [String], from database: CKDatabase) async -> [String] {
        var gone: [String] = []
        for start in stride(from: 0, to: names.count, by: 100) {
            let batch = Array(names[start..<min(start + 100, names.count)])
            guard let result = try? await database.modifyRecords(
                saving: [], deleting: batch.map { CKRecord.ID(recordName: $0) }, atomically: false) else { continue }
            for name in batch {
                switch result.deleteResults[CKRecord.ID(recordName: name)] {
                case .success: gone.append(name)
                case .failure(let error as CKError) where error.code == .unknownItem: gone.append(name)
                default: break
                }
            }
        }
        return gone
    }

    // 送信結果が不明なレコードと削除に失敗したレコードを、端末に記録して後から片付ける
    struct Cleanup: Codable, Equatable {
        struct Staging: Codable, Equatable {
            var names: [String]
            // 送信時に照合した一覧の変更タグ。新規作成時はnil
            let baseTag: String?
        }
        var staged: [Staging] = []
        var trash: [String] = []

        var isEmpty: Bool { staged.isEmpty && trash.isEmpty }

        // 一覧の保存より前に記録し、途中で終了しても名前を失わない
        mutating func stage(_ names: [String], baseTag: String?) {
            guard !names.isEmpty else { return }
            staged.append(Staging(names: names, baseTag: baseTag))
        }

        // 一覧に載ったレコードは片付けの対象から外す
        mutating func confirm(_ names: [String]) {
            let done = Set(names)
            for index in staged.indices { staged[index].names.removeAll { done.contains($0) } }
            staged.removeAll { $0.names.isEmpty }
        }

        // 一覧に載らないことが確定したレコードを削除対象にする
        mutating func discard(_ names: [String]) {
            confirm(names)
            for name in names where !trash.contains(name) { trash.append(name) }
        }

        mutating func deleted(_ names: [String]) {
            let gone = Set(names)
            trash.removeAll { gone.contains($0) }
        }

        // 一覧が送信時と別の版へ進んだのに含まれていないレコードだけを孤立とみなす
        // 同じ版のままなら、遅れて保存が成立する可能性があるため残す
        mutating func sweep(manifest: Set<String>, tag: String) -> [String] {
            var waiting: [Staging] = []
            for staging in staged {
                if staging.baseTag == tag {
                    waiting.append(staging)
                } else {
                    discard(staging.names.filter { !manifest.contains($0) })
                }
            }
            staged = waiting
            // 確定済みの一覧にあるレコードは絶対に削除しない
            trash.removeAll { manifest.contains($0) }
            return trash
        }
    }
}
#endif
