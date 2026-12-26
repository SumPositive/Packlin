import Foundation

// 共有リンクは購入確認後に順番に処理し、成功直後の重複通知だけを除く
struct PublicPackLinkQueue {
    private var waiting: [String] = []
    private var completed: [String: ContinuousClock.Instant] = [:]
    private(set) var current: String?

    mutating func enqueue(_ id: String, now: ContinuousClock.Instant = ContinuousClock().now) {
        completed = completed.filter { now < $0.value + .seconds(3) }
        guard current != id, !waiting.contains(id), completed[id] == nil else { return }
        waiting.append(id)
    }

    mutating func startNext(isChecking: Bool) -> String? {
        guard !isChecking, current == nil, !waiting.isEmpty else { return nil }
        current = waiting.removeFirst()
        return current
    }

    mutating func finish(succeeded: Bool, now: ContinuousClock.Instant = ContinuousClock().now) {
        // 失敗時はすぐに同じリンクから再試行できる
        if succeeded, let current { completed[current] = now }
        current = nil
    }
}

// 公式作者名と誤認される固定のニックネームを端末側で軽く拒否する
func isUnavailableAuthorNickname(_ nickname: String) -> Bool {
    let normalized = nickname
        .trimmingCharacters(in: .whitespacesAndNewlines)
        .lowercased(with: Locale(identifier: "en_US_POSIX"))
    return normalized.hasPrefix("sumpo")
}

/// 公開パック一覧・検索の1件（他ユーザー向け。作者ニックネームを含む）
/// createdAt/updatedAt はUI表示に使わないため、デコード対象から外して日付フォーマット差異を避ける
struct PublicPackSummary: Decodable, Identifiable, Hashable {
    let id: String
    let name: String
    let memo: String
    let locale: String?
    let groupCount: Int
    let itemCount: Int
    let totalWeight: Int
    let downloadCount: Int
    /// 作者ニックネーム。サーバー側で未設定なら「匿名」が入る
    let author: String
    /// 閲覧者自身が公開したパックなら true（削除ボタンを出す）
    let isMine: Bool
    /// 公開日時（エポックミリ秒）。端末側でローカル時刻・分まで整形する
    let publishedAtMs: Double?
    /// 分類方式（"group" / "tag"）。サーバーが返さない旧版や未知の値はグループ式として扱う
    let classifyMode: String?
    /// タグの種類数（payload から集計）。サーバーが返さない旧版では nil
    let tagCount: Int?

    var packClassifyMode: PackClassifyMode {
        classifyMode.flatMap(PackClassifyMode.init(rawValue:)) ?? .group
    }

    /// 公開日時の Date 表現
    var publishedAt: Date? {
        guard let publishedAtMs else { return nil }
        return Date(timeIntervalSince1970: publishedAtMs / 1000)
    }
}

/// 自分の公開済みパック1件（公開管理画面用。status と sourcePackId を含む）
struct OwnPublishedSummary: Decodable, Identifiable {
    let id: String
    let sourcePackId: String
    let name: String
    let memo: String
    let locale: String?
    let groupCount: Int
    let itemCount: Int
    let totalWeight: Int
    let downloadCount: Int
    let status: String
}
