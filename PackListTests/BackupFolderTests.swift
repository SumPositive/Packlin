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
        BackupFolder.hideLegacyDocuments(defaults: defaults(), documents: documents, destination: destination)
        #expect(try files.contentsOfDirectory(atPath: documents.path).isEmpty)
        #expect(try Data(contentsOf: destination.appending(path: "AzPackList.sqlite")) == Data("old".utf8))
        let folders = try files.contentsOfDirectory(atPath: destination.path).filter { $0 != "AzPackList.sqlite" }
        #expect(folders.count == 1)
        let moved = destination.appending(path: folders[0])
        #expect(Set(try files.contentsOfDirectory(atPath: moved.path)) == ["AzPackList.sqlite", "AzPackList.sqlite-wal"])
    }
}
