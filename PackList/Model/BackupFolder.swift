//  バックアップの保存先
//  アプリ内の非公開のフォルダに保存し、設定の一覧から読み込む

import Foundation

enum BackupFolder {
    /// 単体パックの共有（.packlin）と分け、中身が分かる標準の拡張子にする
    static let fileExtension = "json"
    /// 外に書き出しても何のアプリのファイルか分かるよう、アプリ名で始める
    static let namePrefix = "Packlin_"

    /// ファイルアプリや他のアプリからは見えない場所に置く
    /// 端末のバックアップ（iCloud・パソコン）には含まれる
    static var url: URL {
        URL.applicationSupportDirectory.appending(path: "Backups", directoryHint: .isDirectory)
    }

    struct File: Identifiable, Equatable {
        let url: URL
        let modified: Date?
        /// 別の保存先で、中身がまだ端末に届いていないか
        var needsDownload = false
        var id: URL { url }
        var name: String { url.lastPathComponent }
    }

    /// 新しい順に並べる。以前の .packlin で保存したバックアップも復元できるようにする
    static func files(in folder: URL = url) throws -> [File] {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: folder.path) else { return [] }
        let urls = try fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey],
                                                       options: [.skipsHiddenFiles])
        return urls
            .filter { [fileExtension, PACK_FILE_EXTENSION].contains($0.pathExtension.lowercased()) }
            .map { File(url: $0, modified: try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) }
            .sorted { ($0.modified ?? .distantPast, $0.name) > ($1.modified ?? .distantPast, $1.name) }
    }

    /// 同じ秒に保存しても既存のファイルを上書きしない
    static func save(_ data: Data, date: Date = Date(), in folder: URL = url) throws -> URL {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let base = fileName(for: date)
        var target = folder.appending(path: base).appendingPathExtension(fileExtension)
        if fileManager.fileExists(atPath: target.path) {
            target = folder.appending(path: "\(base)_\(UUID().uuidString.prefix(6))").appendingPathExtension(fileExtension)
        }
        try data.write(to: target, options: .atomic)
        return target
    }

    /// アプリ内に残す個数
    static let maxCount = 5

    /// 新しい順に maxCount 個だけ残し、古いものを削除する
    /// 端末の時計が戻っていても、保存したばかりの latest は必ず残す
    static func removeOldFiles(keeping latest: URL, in folder: URL = url) throws {
        let others = try files(in: folder).filter { $0.name != latest.lastPathComponent }
        for file in others.dropFirst(maxCount - 1) {
            try FileManager.default.removeItem(at: file.url)
        }
    }

    /// 端末の言語・暦設定に左右されず、西暦の数字で付ける
    static func fileName(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        return "\(namePrefix)\(formatter.string(from: date))"
    }

    // DB本体と付属ファイルを同じ名前で退避し、既存の退避版を残す
    @discardableResult
    static func archiveStore(at store: URL) throws -> URL {
        let files = FileManager.default
        let backup = store.appendingPathExtension(UUID().uuidString).appendingPathExtension("bak")
        let suffixes = ["", "-wal", "-shm", "-journal"]
        var copies: [(original: URL, saved: URL)] = []
        do {
            for suffix in suffixes {
                let original = URL(fileURLWithPath: store.path + suffix)
                let saved = URL(fileURLWithPath: backup.path + suffix)
                // 存在しない付属ファイルだけを省き、読み取りやコピーの失敗は必ず伝える
                if !suffix.isEmpty {
                    do { _ = try files.attributesOfItem(atPath: original.path) }
                    catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
                        continue
                    }
                }
                try files.copyItem(at: original, to: saved)
                copies.append((original, saved))
            }
        } catch {
            // コピー中の失敗では元のDBに触れない
            for copy in copies { try? files.removeItem(at: copy.saved) }
            throw error
        }

        // 本体を最後に外し、途中で失敗したら退避版から付属ファイルを戻す
        var removed: [(original: URL, saved: URL)] = []
        do {
            for copy in copies.reversed() {
                try files.removeItem(at: copy.original)
                removed.append(copy)
            }
        } catch {
            for copy in removed.reversed() {
                try files.copyItem(at: copy.saved, to: copy.original)
            }
            throw error
        }
        return backup
    }
}
