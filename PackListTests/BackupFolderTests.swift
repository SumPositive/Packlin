// 実際の保存先を使わず、一時フォルダでバックアップの保存先を検証する
import Foundation
import Testing
@testable import Packlin

struct BackupFolderTests {
    private func temporaryFolder() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "BackupFolderTests-\(UUID().uuidString)",
                                                         directoryHint: .isDirectory)
    }

    @Test("同じ秒に保存しても上書きせず、新しい順に一覧にする")
    func saveAndList() throws {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let first = try BackupFolder.save(Data("1".utf8), date: date, in: folder)
        let second = try BackupFolder.save(Data("2".utf8), date: date, in: folder)
        #expect(first != second)
        #expect(try Data(contentsOf: first) == Data("1".utf8))
        #expect(first.pathExtension == "json")
        // パック以外のファイルは一覧に出さない
        try Data().write(to: folder.appending(path: "memo.txt"))
        // 以前の拡張子で保存したバックアップは一覧に残す
        let old = folder.appending(path: "Backup_20261226_090507.packlin")
        try Data().write(to: old)
        try FileManager.default.setAttributes([.modificationDate: date - 60], ofItemAtPath: old.path)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: first.path)
        try FileManager.default.setAttributes([.modificationDate: date + 60], ofItemAtPath: second.path)
        #expect(try BackupFolder.files(in: folder).map(\.name) == [second, first, old].map(\.lastPathComponent))
        #expect(try BackupFolder.files(in: folder.appending(path: "none")).isEmpty)
    }

    @Test("ファイル名は西暦の日時にする")
    func fileName() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let date = calendar.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 9, minute: 5, second: 7))!
        #expect(BackupFolder.fileName(for: date) == "Packlin_20261226_090507")
    }

    // 過去の退避版と今回の退避版を分け、本体とWALを一緒に残す
    @Test("DBを繰り返し退避しても前回のファイルを上書きしない")
    func archiveStoreTwice() throws {
        let root = temporaryFolder()
        let files = FileManager.default
        defer { try? files.removeItem(at: root) }
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        let store = root.appending(path: "default.store")
        let wal = root.appending(path: "default.store-wal")
        try Data("first".utf8).write(to: store)
        try Data("changes".utf8).write(to: wal)
        let first = try BackupFolder.archiveStore(at: store)
        #expect(!files.fileExists(atPath: wal.path))
        #expect(!files.fileExists(atPath: store.path))
        try Data("second".utf8).write(to: store)
        let second = try BackupFolder.archiveStore(at: store)
        #expect(first != second)
        #expect(try Data(contentsOf: first) == Data("first".utf8))
        #expect(try Data(contentsOf: URL(fileURLWithPath: first.path + "-wal")) == Data("changes".utf8))
        #expect(try Data(contentsOf: second) == Data("second".utf8))
    }

    // 本体の退避に失敗したら付属ファイルは消さない
    @Test("本体を読めないときはDBのリセットを中止する")
    func archiveMissingStore() throws {
        let root = temporaryFolder()
        let files = FileManager.default
        defer { try? files.removeItem(at: root) }
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        let wal = root.appending(path: "default.store-wal")
        try Data("changes".utf8).write(to: wal)
        #expect(throws: (any Error).self) {
            _ = try BackupFolder.archiveStore(at: root.appending(path: "default.store"))
        }
        #expect(try Data(contentsOf: wal) == Data("changes".utf8))
    }
}
