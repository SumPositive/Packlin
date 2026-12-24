#if DEBUG
// 実際のCloudKitへ接続せず、取得要求の対象と件数を確認する
import CloudKit
import Foundation
import Testing
@testable import Packlin

struct DebugCloudDownloadTests {
    private typealias Snapshot = UndoStackService.Snapshot
    private typealias Entry = DebugCloudPacks.Entry

    // 保存処理が作成した本体を返し、取得したレコード名を記録する
    private actor Server {
        var requests: [String] = []
        private let data: [String: Data]

        init(_ uploads: [(Entry, Data)]) {
            data = Dictionary(uniqueKeysWithValues: uploads.map { ($0.0.name, $0.1) })
        }

        func fetch(_ entries: [Entry]) -> [String: Data] {
            var result: [String: Data] = [:]
            for entry in entries {
                requests.append(entry.name)
                result[entry.name] = data[entry.name]
            }
            return result
        }
    }

    private func pack(_ id: Int, name: String = "旅行") -> Snapshot.Pack {
        .init(id: String(id), order: id, name: name, memo: "", createdAt: Date(timeIntervalSince1970: 1),
              classifyModeRaw: nil, tagModeGroupID: nil, publishedId: nil, groups: [])
    }

    @Test("受信前に消されたパックは取り直しの対象にし、他の失敗は区別する")
    func removedBeforeDownload() throws {
        let entry = Entry(name: "pack-" + UUID().uuidString, digest: Data(count: 32))
        let record = CKRecord(recordType: "PacklinPack", recordID: entry.id)
        record["packData"] = Data("{}".utf8) as NSData
        #expect(try DebugCloudPacks.bytes([entry], results: [entry.id: .success(record)]) == [entry.name: Data("{}".utf8)])
        #expect(throws: DebugCloudError.packsMoved) {
            _ = try DebugCloudPacks.bytes([entry], results: [entry.id: .failure(CKError(.unknownItem))])
        }
        #expect(throws: CKError.self) {
            _ = try DebugCloudPacks.bytes([entry], results: [entry.id: .failure(CKError(.networkFailure))])
        }
        #expect(throws: DebugCloudError.invalid) { _ = try DebugCloudPacks.bytes([entry], results: [:]) }
    }

    @Test("1000パックのうち変更した1件だけを受信し、削除と並び順も反映する")
    func changedOnly() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = DebugCloudPacks.DownloadCache(directory: directory)
        let local = Snapshot(packs: (0..<1000).map { pack($0) })
        let first = try DebugCloudPacks(snapshot: local, previous: [])
        var packs = local.packs
        packs[123] = pack(123, name: "出張")
        let updated = Snapshot(packs: packs)
        let next = try DebugCloudPacks(snapshot: updated, previous: first.entries)
        let server = Server(first.uploads + next.uploads)
        let unchanged = try await cache.load(first.entries, account: "a", local: local) { await server.fetch($0) }
        #expect(unchanged == local)
        #expect(await server.requests.isEmpty)
        let result = try await cache.load(next.entries, account: "a", local: local) { await server.fetch($0) }
        #expect(result == updated)
        let trimmed = try await cache.load([next.entries[123], next.entries[1]], account: "a", local: nil) {
            await server.fetch($0)
        }
        #expect(trimmed.packs == [packs[123], packs[1]])
        #expect(await server.requests == [next.entries[123].name])
    }

    @Test("再起動時に受信済みの内容を使い、破損時や別アカウントでは取得し直す")
    func persistedCache() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cloud = Snapshot(packs: [pack(0)])
        let plan = try DebugCloudPacks(snapshot: cloud, previous: [])
        let server = Server(plan.uploads)
        for _ in 0..<2 {
            let cache = DebugCloudPacks.DownloadCache(directory: directory)
            let result = try await cache.load(plan.entries, account: "a", local: nil) { await server.fetch($0) }
            #expect(result == cloud)
        }
        #expect(await server.requests.count == 1)
        let folders = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        for folder in folders {
            let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            for file in files { try Data([0]).write(to: file) }
        }
        for account in ["a", "b"] {
            let cache = DebugCloudPacks.DownloadCache(directory: directory)
            let result = try await cache.load(plan.entries, account: account, local: nil) { await server.fetch($0) }
            #expect(result == cloud)
        }
        #expect(await server.requests.count == 3)
    }
}
#endif
