// 実際の Documents を使わず、一時フォルダでバックアップの保存先を検証する
import Foundation
import Testing
@testable import Packlin

struct BackupFolderTests {
    private func temporaryFolder() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "BackupFolderTests-\(UUID().uuidString)",
                                                         directoryHint: .isDirectory)
    }

    private func defaults() -> UserDefaults {
        let name = "BackupFolderTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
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
        // パック以外のファイルは一覧に出さない
        try Data().write(to: folder.appending(path: "memo.txt"))
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: first.path)
        try FileManager.default.setAttributes([.modificationDate: date + 60], ofItemAtPath: second.path)
        #expect(try BackupFolder.files(in: folder).map(\.url) == [second, first])
        #expect(try BackupFolder.files(in: folder.appending(path: "none")).isEmpty)
    }

    @Test("ファイル名は西暦の日時にする")
    func fileName() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let date = calendar.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 9, minute: 5, second: 7))!
        #expect(BackupFolder.fileName(for: date) == "Backup_20261226_090507")
    }

    @Test("公開前の内容を移し、Backups は残し、2回目は何もしない")
    func hideLegacyDocuments() throws {
        let root = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let documents = root.appending(path: "Documents", directoryHint: .isDirectory)
        let destination = root.appending(path: "Legacy", directoryHint: .isDirectory)
        let files = FileManager.default
        try files.createDirectory(at: documents.appending(path: "Backups"), withIntermediateDirectories: true)
        try files.createDirectory(at: documents.appending(path: "Inbox"), withIntermediateDirectories: true)
        for name in ["AzPackList.sqlite", "AzPackList.sqlite-wal"] {
            try Data(name.utf8).write(to: documents.appending(path: name))
        }
        let store = defaults()
        BackupFolder.hideLegacyDocuments(defaults: store, documents: documents, destination: destination)
        // 共有で受け取ったファイルから起動しても読めるよう、Inbox は残す
        #expect(Set(try files.contentsOfDirectory(atPath: documents.path)) == ["Backups", "Inbox"])
        #expect(Set(try files.contentsOfDirectory(atPath: destination.path))
                == ["AzPackList.sqlite", "AzPackList.sqlite-wal"])

        // 公開後に利用者が置いたファイルは移さない
        try Data().write(to: documents.appending(path: "mine.packlin"))
        BackupFolder.hideLegacyDocuments(defaults: store, documents: documents, destination: destination)
        #expect(files.fileExists(atPath: documents.appending(path: "mine.packlin").path))
    }

    // 移動先が使えないときは完了扱いにせず、復旧後に同じ保存先で再試行する
    @Test("旧DBの移動に失敗したら次回起動でやり直す")
    func retryLegacyMove() throws {
        let root = temporaryFolder()
        let files = FileManager.default
        defer { try? files.removeItem(at: root) }
        let documents = root.appending(path: "Documents")
        let destination = root.appending(path: "Legacy")
        try files.createDirectory(at: documents, withIntermediateDirectories: true)
        let store = defaults()
        try Data().write(to: destination)
        try Data().write(to: documents.appending(path: "Pack.sqlite"))
        #expect(!BackupFolder.hideLegacyDocuments(defaults: store, documents: documents, destination: destination))
        try files.removeItem(at: destination)
        #expect(BackupFolder.hideLegacyDocuments(defaults: store, documents: documents, destination: destination))
        #expect(files.fileExists(atPath: destination.appending(path: "Pack.sqlite").path))
    }

    @Test("移し先に同じ名前があれば、本体と付属ファイルをまとめて別フォルダへ移す")
    func collision() throws {
        let root = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let documents = root.appending(path: "Documents", directoryHint: .isDirectory)
        let destination = root.appending(path: "Legacy", directoryHint: .isDirectory)
        let files = FileManager.default
        try files.createDirectory(at: documents, withIntermediateDirectories: true)
        try files.createDirectory(at: destination, withIntermediateDirectories: true)
        try Data("old".utf8).write(to: destination.appending(path: "AzPackList.sqlite"))
        for name in ["AzPackList.sqlite", "AzPackList.sqlite-wal"] {
            try Data(name.utf8).write(to: documents.appending(path: name))
        }
        let store = defaults()
        #expect(BackupFolder.hideLegacyDocuments(defaults: store, documents: documents, destination: destination))
        #expect(try files.contentsOfDirectory(atPath: documents.path).isEmpty)
        #expect(try Data(contentsOf: destination.appending(path: "AzPackList.sqlite")) == Data("old".utf8))
        let folders = try files.contentsOfDirectory(atPath: destination.path).filter { $0 != "AzPackList.sqlite" }
        #expect(folders.count == 1)
        let moved = destination.appending(path: folders[0])
        #expect(Set(try files.contentsOfDirectory(atPath: moved.path)) == ["AzPackList.sqlite", "AzPackList.sqlite-wal"])
        // 旧版が先に列挙されても、今回の移動先だけが優先候補になる
        let recent = moved.appending(path: "AzPackList.sqlite")
        let old = destination.appending(path: "AzPackList.sqlite")
        let items = BackupFolder.movedLegacyItems(defaults: store, destination: destination)
        let preferred = MigratingFromV2toV3.preferredStores(in: [old, recent], moved: items)
        #expect(preferred.map(\.path) == [recent.path])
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
