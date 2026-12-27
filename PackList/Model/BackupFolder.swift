//  バックアップの保存先
//  ファイルアプリの「このiPhone内 → モチメモ → Backups」に保存し、設定の一覧から読み込む

import Foundation
import UIKit

enum BackupFolder {
    /// ファイルアプリに公開する Documents 内の保存先
    static var url: URL {
        URL.documentsDirectory.appending(path: "Backups", directoryHint: .isDirectory)
    }

    struct File: Identifiable, Equatable {
        let url: URL
        let modified: Date?
        var id: URL { url }
        var name: String { url.lastPathComponent }
    }

    /// 新しい順に並べる。利用者が置いた単体パックも読み込めるよう、拡張子だけで絞る
    static func files(in folder: URL = url) throws -> [File] {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: folder.path) else { return [] }
        let urls = try fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey],
                                                       options: [.skipsHiddenFiles])
        return urls
            .filter { $0.pathExtension.lowercased() == PACK_FILE_EXTENSION }
            .map { File(url: $0, modified: try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) }
            .sorted { ($0.modified ?? .distantPast, $0.name) > ($1.modified ?? .distantPast, $1.name) }
    }

    /// 同じ秒に保存しても既存のファイルを上書きしない
    static func save(_ data: Data, date: Date = Date(), in folder: URL = url) throws -> URL {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let base = fileName(for: date)
        var target = folder.appending(path: base).appendingPathExtension(PACK_FILE_EXTENSION)
        if fileManager.fileExists(atPath: target.path) {
            target = folder.appending(path: "\(base)_\(UUID().uuidString.prefix(6))").appendingPathExtension(PACK_FILE_EXTENSION)
        }
        try data.write(to: target, options: .atomic)
        return target
    }

    /// ファイル名は端末の言語・暦設定に左右されず、西暦の数字で付ける
    static func fileName(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        return "Backup_\(formatter.string(from: date))"
    }

    /// ファイルアプリでの場所。アプリのフォルダ名は表示名と同じになる
    static var locationDescription: String {
        let appName = Bundle.main.localizedInfoDictionary?["CFBundleDisplayName"] as? String
            ?? Bundle.main.infoDictionary?["CFBundleDisplayName"] as? String
            ?? "Packlin"
        let format = UIDevice.current.userInterfaceIdiom == .pad
            ? String(localized: "backup.folder.ipad")
            : String(localized: "backup.folder.iphone")
        return String(format: format, appName)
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

    // MARK: - 公開前の Documents の整理

    private static let legacyHiddenKey = "BackupFolder.legacyDocumentsHidden"

    private static let movedNamesKey = legacyHiddenKey + ".movedNames"
    private static let folderKey = legacyHiddenKey + ".folder"

    // コンテナのパス変更に備え、移動先は相対名で記録する
    static func movedLegacyItems(defaults: UserDefaults, destination: URL) -> [URL] {
        let name = defaults.string(forKey: folderKey) ?? ""
        let folder = name.isEmpty ? destination : destination.appending(path: name, directoryHint: .isDirectory)
        return (defaults.stringArray(forKey: movedNamesKey) ?? []).map { folder.appending(path: $0) }
    }

    /// Documents を公開する前からある内容（旧版のデータベースなど）を利用者に見せない
    /// 移行処理は Application Support の中を再帰的に探すため、移した後も旧データを読み込める
    /// 一部を移せなかった場合は、次回の起動で残りを移す
    @discardableResult
    static func hideLegacyDocuments(defaults: UserDefaults = .standard,
                                    documents: URL = .documentsDirectory,
                                    destination: URL = URL.applicationSupportDirectory
                                        .appending(path: "LegacyDocuments", directoryHint: .isDirectory)) -> Bool {
        guard !defaults.bool(forKey: legacyHiddenKey) else { return true }
        let fileManager = FileManager.default
        let items: [URL]
        do {
            items = try fileManager.contentsOfDirectory(at: documents, includingPropertiesForKeys: nil)
        } catch {
            // Documents がまだ無ければ移すものはない
            guard (error as? CocoaError)?.code == .fileReadNoSuchFile else { return false }
            defaults.set(true, forKey: legacyHiddenKey)
            return true
        }
        // 共有で受け取ったファイルから起動すると、この後で Inbox の中を読むので移さない
        let targets = items.filter { ![url.lastPathComponent, "Inbox"].contains($0.lastPathComponent) }
        // 名前が1つでも重なったら、この回の分はまとめて別フォルダへ移す
        // 名前は変えず、SQLite の本体と付属ファイルを同じフォルダにそろえる
        let collides = targets.contains { fileManager.fileExists(atPath: destination.appending(path: $0.lastPathComponent).path) }
        // 中断してもSQLite本体と付属ファイルを同じ場所に集める
        let name = defaults.string(forKey: folderKey) ?? (collides ? UUID().uuidString : "")
        defaults.set(name, forKey: folderKey)
        let folder = name.isEmpty ? destination : destination.appending(path: name, directoryHint: .isDirectory)
        // 一部だけ移動した後の再起動でも、最初に移した本体の場所を忘れない
        let names = Set(defaults.stringArray(forKey: movedNamesKey) ?? []).union(targets.map(\.lastPathComponent))
        defaults.set(names.sorted(), forKey: movedNamesKey)
        for item in targets {
            do {
                try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
                try fileManager.moveItem(at: item, to: folder.appending(path: item.lastPathComponent))
            } catch {
                logError(error, domain: "backup_folder_hide_legacy", message: "公開前のファイルを移せませんでした")
                return false
            }
        }
        defaults.set(true, forKey: legacyHiddenKey)
        return true
    }
}
