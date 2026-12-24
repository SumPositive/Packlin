// 利用プランごとの上限と既存データの扱いを確認する
import Foundation
import Testing
@testable import Packlin

struct UsagePlanTests {
    #if DEBUG
    // 検証用の切り替えで広告付きの選択や実際の購入確認状態を上書きしない
    @MainActor
    @Test("デバッグのプレミアムは再起動後も保持し、オフにすると元のプランに戻る")
    func debugPremiumOverride() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = UsagePlanStore(defaults: defaults)
        store.setInitialPlanIfNeeded(PlanUsage(packs: 6, items: 10))
        #expect(!store.debugPremium)
        store.debugPremium = true
        #expect(store.plan == .plus)
        #expect(!store.isChecking)
        #expect(!store.showsAds)
        // 同じ設定を読み直してオンとオフの両方を確認する
        let restarted = UsagePlanStore(defaults: defaults)
        #expect(restarted.debugPremium)
        #expect(restarted.plan == .plus)
        restarted.debugPremium = false
        #expect(restarted.plan == .advertising)
        #expect(restarted.isChecking)
        #expect(UsagePlanStore(defaults: defaults).plan == .advertising)
    }
    #endif

    // 初回の判定と再起動後の保持を独立した設定領域で確認する
    @MainActor
    @Test("両方が上限未満のときだけ広告なしで始め、再起動で切り替えない")
    func initialPlan() throws {
        let cases: [(Int, Int, UsagePlan)] = [
            (0, 0, .free), (4, 99, .free), (5, 99, .advertising),
            (4, 100, .advertising), (5, 100, .advertising), (21, 1001, .advertising)
        ]
        for (packs, items, expected) in cases {
            let suite = UUID().uuidString
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let store = UsagePlanStore(defaults: defaults)
            store.setInitialPlanIfNeeded(PlanUsage(packs: packs, items: items))
            #expect(store.plan == expected)

            let restarted = UsagePlanStore(defaults: defaults)
            restarted.setInitialPlanIfNeeded(PlanUsage(packs: expected == .free ? 5 : 0, items: 0))
            #expect(restarted.plan == expected)
        }
    }

    @Test("広告なしは5パック、全体で100アイテムまで")
    func freeLimits() {
        let usage = PlanUsage(packs: 4, items: 99)
        #expect(UsagePlan.free.allows(usage, packs: 1, items: 1))
        #expect(!UsagePlan.free.allows(usage, packs: 2))
        #expect(!UsagePlan.free.allows(usage, items: 2))
        // パック数が上限でも既存パックに追加できる
        #expect(UsagePlan.free.allows(PlanUsage(packs: 5, items: 99), items: 1))
    }

    @Test("広告付きの一括追加は20パック、全体で1000アイテムまで")
    func advertisingLimits() {
        let usage = PlanUsage(packs: 19, items: 900)
        #expect(UsagePlan.advertising.allows(usage, packs: 1, items: 100))
        #expect(!UsagePlan.advertising.allows(usage, packs: 1, items: 101))
        #expect(!UsagePlan.advertising.allows(usage, packs: 2))
    }

    @Test("復元で上限を超えた場合も編集と削減は許可する")
    func overLimit() {
        let usage = PlanUsage(packs: 21, items: 1234)
        #expect(UsagePlan.free.allows(usage))
        #expect(UsagePlan.advertising.allows(usage, items: -1))
        #expect(!UsagePlan.advertising.allows(usage, items: 1))
        #expect(UsagePlan.plus.allows(usage, packs: 20, items: 4000))
    }
}
