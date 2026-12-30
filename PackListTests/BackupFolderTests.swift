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

    @Test("新しい5個だけ残し、保存したばかりのファイルは時計が戻っていても消さない")
    func removesOldFiles() throws {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        var saved: [URL] = []
        for index in 0..<7 {
            let url = try BackupFolder.save(Data(), date: date + Double(index), in: folder)
            try FileManager.default.setAttributes([.modificationDate: date + Double(index)], ofItemAtPath: url.path)
            saved.append(url)
        }
        try Data().write(to: folder.appending(path: "memo.txt"))
        try BackupFolder.removeOldFiles(keeping: saved[6], in: folder)
        #expect(try BackupFolder.files(in: folder).map(\.name) == saved[2...].reversed().map(\.lastPathComponent))
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: "memo.txt").path))

        let latest = try BackupFolder.save(Data(), date: date - 60, in: folder)
        try FileManager.default.setAttributes([.modificationDate: date - 60], ofItemAtPath: latest.path)
        try BackupFolder.removeOldFiles(keeping: latest, in: folder)
        let names = try BackupFolder.files(in: folder).map(\.name)
        #expect(names.count == 5)
        #expect(names.contains(latest.lastPathComponent))
    }

    @Test("ファイル名は西暦の日時にする")
    func fileName() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let date = calendar.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 9, minute: 5, second: 7))!
        #expect(BackupFolder.fileName(for: date) == "Packlin_20261226_090507")
    }

    @Test("別の保存先にも同じ内容を保存し、同じ名前があっても上書きしない")
    func externalFolder() throws {
        let folder = temporaryFolder()
        let outside = temporaryFolder()
        defer {
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.removeItem(at: outside)
        }
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let file = try BackupFolder.save(Data("1".utf8), in: folder)
        let selection = try ExternalBackupFolder.select(outside)
        #expect(selection.name == outside.lastPathComponent)
        #expect(ExternalBackupFolder.Selection(stored: selection.stored) == selection)
        #expect(ExternalBackupFolder.Selection(stored: Data("x".utf8)) == nil)

        _ = try ExternalBackupFolder.copy(file, to: selection)
        let copied = outside.appending(path: file.lastPathComponent)
        #expect(try Data(contentsOf: copied) == Data("1".utf8))
        try Data("other".utf8).write(to: copied)
        _ = try ExternalBackupFolder.copy(file, to: selection)
        #expect(try Data(contentsOf: copied) == Data("other".utf8))
        #expect(try BackupFolder.files(in: outside).count == 2)

        // 途中までしか書けなければ失敗とし、書きかけを残さない
        let before = Set(try FileManager.default.contentsOfDirectory(atPath: outside.path))
        #expect((try? ExternalBackupFolder.copy(file, to: selection) { _, url in
            try Data().write(to: url)
        }) == nil)
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: outside.path)) == before)

        // 保存中に抜かれて残った古い書きかけは、次の保存で片付ける。新しいものは別の端末が使っているかもしれないので残す
        let abandoned = outside.appending(path: "Packlin_1.json.AAAAAA.partial")
        let active = outside.appending(path: "Packlin_2.json.BBBBBB.partial")
        try Data().write(to: abandoned)
        try Data().write(to: active)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: -7200)], ofItemAtPath: abandoned.path
        )
        let another = try BackupFolder.save(
            Data("2".utf8), date: Date(timeIntervalSince1970: 1_700_000_000), in: folder
        )
        _ = try ExternalBackupFolder.copy(another, to: selection)
        #expect(!FileManager.default.fileExists(atPath: abandoned.path))
        #expect(FileManager.default.fileExists(atPath: active.path))

        // 一覧には、このアプリのバックアップだけを出す
        try Data().write(to: outside.appending(path: "Vitalin_20261226_090507.json"))
        let waiting = "Packlin_20261225_090507.json"
        try Data().write(to: outside.appending(path: ".\(waiting).icloud"))
        let listed = try ExternalBackupFolder.files(in: selection)
        #expect(listed.count == 4)
        #expect(listed.filter(\.needsDownload).map(\.name) == [waiting])
        #expect(try ExternalBackupFolder.read(file.lastPathComponent, in: selection) == Data("other".utf8))

        // 保存先が無くなっていたら失敗を伝え、アプリ内のファイルには触れない
        try FileManager.default.removeItem(at: outside)
        #expect((try? ExternalBackupFolder.copy(file, to: selection)) == nil)
        #expect((try? ExternalBackupFolder.files(in: selection)) == nil)
        #expect(try Data(contentsOf: file) == Data("1".utf8))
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
