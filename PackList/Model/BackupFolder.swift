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

    // MARK: - 公開前の Documents の整理

    private static let legacyHiddenKey = "BackupFolder.legacyDocumentsHidden"

    /// Documents を公開する前からある内容（旧版のデータベースなど）を利用者に見せない
    /// 移行処理は Application Support の中を再帰的に探すため、移した後も旧データを読み込める
    /// 一部を移せなかった場合は、次回の起動で残りを移す
    static func hideLegacyDocuments(defaults: UserDefaults = .standard,
                                    documents: URL = .documentsDirectory,
                                    destination: URL = URL.applicationSupportDirectory
                                        .appending(path: "LegacyDocuments", directoryHint: .isDirectory)) {
        guard !defaults.bool(forKey: legacyHiddenKey) else { return }
        let fileManager = FileManager.default
        let items: [URL]
        do {
            items = try fileManager.contentsOfDirectory(at: documents, includingPropertiesForKeys: nil)
        } catch {
            // Documents がまだ無ければ移すものはない
            if !fileManager.fileExists(atPath: documents.path) { defaults.set(true, forKey: legacyHiddenKey) }
            return
        }
        // 共有で受け取ったファイルから起動すると、この後で Inbox の中を読むので移さない
        let targets = items.filter { ![url.lastPathComponent, "Inbox"].contains($0.lastPathComponent) }
        // 名前が1つでも重なったら、この回の分はまとめて別フォルダへ移す
        // 名前は変えず、SQLite の本体と付属ファイルを同じフォルダにそろえる
        let collides = targets.contains { fileManager.fileExists(atPath: destination.appending(path: $0.lastPathComponent).path) }
        let folder = collides ? destination.appending(path: UUID().uuidString, directoryHint: .isDirectory) : destination
        var moved = true
        for item in targets {
            do {
                try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
                try fileManager.moveItem(at: item, to: folder.appending(path: item.lastPathComponent))
            } catch {
                logError(error, domain: "backup_folder_hide_legacy", message: "公開前のファイルを移せませんでした")
                moved = false
            }
        }
        if moved { defaults.set(true, forKey: legacyHiddenKey) }
    }
}
