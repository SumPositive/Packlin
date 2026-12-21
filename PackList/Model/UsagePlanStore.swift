// 利用プランと検証済みの買い切り購入を管理する

import Foundation
import Observation
import StoreKit
import SwiftData

// 数量やタグの数にかかわらず、保存されたアイテムを1行ずつ数える
struct PlanUsage: Equatable {
    let packs: Int
    let items: Int

    init(packs: Int, items: Int) {
        self.packs = packs
        self.items = items
    }

    init(_ packs: [M1Pack]) {
        self.init(packs: packs.count, items: packs.reduce(0) { $0 + $1.itemCount })
    }
}

enum UsagePlan: String, CaseIterable {
    case free, advertising, plus

    var limit: PlanUsage? {
        switch self {
        case .free: PlanUsage(packs: 5, items: 100)
        case .advertising: PlanUsage(packs: 20, items: 1000)
        case .plus: nil
        }
    }

    func fits(_ usage: PlanUsage) -> Bool {
        guard let limit else { return true }
        return usage.packs <= limit.packs && usage.items <= limit.items
    }

    // 旧版や復元で超過していても、件数を増やさない編集は続けられる
    func allows(_ usage: PlanUsage, packs: Int = 0, items: Int = 0) -> Bool {
        if packs <= 0 && items <= 0 || limit == nil { return true }
        return fits(PlanUsage(packs: usage.packs + packs, items: usage.items + items))
    }
}

extension PackJsonDTO {
    // タグ式の入れ物も含めて全件を確認する
    var importedItemCount: Int { groups.reduce(0) { $0 + $1.items.count } }
}

@MainActor
@Observable
final class UsagePlanStore {
    static let shared = UsagePlanStore()
    var pending = PendingGeneration.load()
    static let productID = "com.azukid.packlin.plus"
    private static let choiceKey = "usagePlan.freeChoice"
    private enum Entitlement { case checking, none, plus, unverified }
    private var entitlement: Entitlement = .checking
    private let defaults: UserDefaults
    private var freePlan: UsagePlan
    private var refreshGeneration = 0
    private(set) var product: StoreKit.Product?
    private(set) var productLoadFailed = false
    private(set) var isBusy = false
    private var productRequestID: UUID?
    @ObservationIgnored private var productRequest: Task<Void, Never>?
    @ObservationIgnored private var productRequestTimeout: Task<Void, Never>?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // 購入済みかどうかは端末の設定から復元しない
        freePlan = defaults.string(forKey: Self.choiceKey) == UsagePlan.advertising.rawValue ? .advertising : .free
    }

    var plan: UsagePlan { entitlement == .plus ? .plus : freePlan }
    var showsAds: Bool { entitlement == .none && plan == .advertising }
    var isChecking: Bool { entitlement == .checking }
    var needsVerification: Bool { entitlement == .unverified }

    // 初回だけ、パックとアイテムの両方に空きがあれば広告なしで始める
    func setInitialPlanIfNeeded(_ currentUsage: @autoclosure () -> PlanUsage) {
        guard defaults.object(forKey: Self.choiceKey) == nil, let limit = UsagePlan.free.limit else { return }
        let usage = currentUsage()
        freePlan = usage.packs < limit.packs && usage.items < limit.items ? .free : .advertising
        defaults.set(freePlan.rawValue, forKey: Self.choiceKey)
    }

    // 上限を超えるプランへの変更で既存データを削除しない
    func choose(_ option: UsagePlan, usage: PlanUsage) {
        guard option != .plus, plan != .plus, !isBusy, !isChecking, option.fits(usage) else { return }
        freePlan = option
        defaults.set(option.rawValue, forKey: Self.choiceKey)
    }

    func refreshEntitlement() async {
        refreshGeneration += 1
        let generation = refreshGeneration
        // 返金やファミリー共有の解除も現在の購入権利から判定する
        var status: Entitlement = .none
        for await result in StoreKit.Transaction.currentEntitlements {
            switch result {
            case .verified(let transaction) where transaction.productID == Self.productID && transaction.revocationDate == nil:
                status = .plus
            case .unverified(let transaction, _) where transaction.productID == Self.productID && status != .plus:
                status = .unverified
            default:
                break
            }
            if status == .plus { break }
        }
        guard !Task.isCancelled, generation == refreshGeneration else { return }
        entitlement = status
    }

    func observePurchases() async {
        // 承認待ちの購入や他の端末での変更も受け取る
        for await result in StoreKit.Transaction.updates {
            guard !Task.isCancelled else { return }
            switch result {
            case .verified(let transaction) where transaction.productID == Self.productID:
                await refreshEntitlement()
                await transaction.finish()
            case .unverified(let transaction, _) where transaction.productID == Self.productID:
                await refreshEntitlement()
            default:
                continue
            }
        }
    }

    func loadProduct() {
        guard product == nil, productRequestID == nil, !isBusy else { return }
        let requestID = UUID()
        productRequestID = requestID
        productLoadFailed = false

        // StoreKitの応答を待つ処理と表示の期限を分け、応答が止まっても再試行できるようにする
        productRequest = Task { [weak self] in
            let product = try? await StoreKit.Product.products(for: [Self.productID]).first
            self?.finishProductLoad(product, requestID: requestID)
        }
        productRequestTimeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
            self?.finishProductLoad(nil, requestID: requestID)
        }
    }

    private func finishProductLoad(_ product: StoreKit.Product?, requestID: UUID) {
        // 期限を過ぎた要求の応答で、新しい要求の状態を上書きしない
        guard productRequestID == requestID else { return }
        productRequestID = nil
        productRequest?.cancel()
        productRequestTimeout?.cancel()
        productRequest = nil
        productRequestTimeout = nil
        // 別種の課金商品が設定されていたら購入ボタンを出さない
        self.product = product?.type == .nonConsumable ? product : nil
        productLoadFailed = self.product == nil
    }

    func purchase() async -> String? {
        guard let product, entitlement == .none, !isBusy else { return nil }
        isBusy = true
        defer { isBusy = false }
        do {
            switch try await product.purchase() {
            case .success(.verified(let transaction)) where transaction.productID == Self.productID && transaction.revocationDate == nil:
                // 購入が確認できた時点で広告を止め、件数制限を解除する
                refreshGeneration += 1
                entitlement = .plus
                await transaction.finish()
                return nil
            case .success:
                return String(localized: "plan.unverified")
            case .pending:
                return String(localized: "plan.approval")
            case .userCancelled:
                return nil
            @unknown default:
                return String(localized: "plan.unverified")
            }
        } catch {
            return String(localized: "plan.failed")
        }
    }

    func restore() async -> String? {
        guard !isBusy else { return nil }
        isBusy = true
        defer { isBusy = false }
        do {
            // 認証が必要なため、設定のボタンを押された時だけ強制同期する
            try await AppStore.sync()
            await refreshEntitlement()
            if entitlement == .plus { return String(localized: "plan.restored") }
            if entitlement == .unverified { return String(localized: "plan.unverified") }
            return String(localized: "plan.missing")
        } catch {
            return String(localized: "plan.restore.failed")
        }
    }
}

// 生成後に件数超過が分かった場合も、利用券を再消費せずに取り込めるよう端末に保管する
struct PendingGeneration: Identifiable {
    let id: URL
    let dto: PackJsonDTO

    static var directory: URL {
        URL.applicationSupportDirectory.appending(path: "PendingGenerations", directoryHint: .isDirectory)
    }

    static func load() -> [Self] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.compactMap { url in
            guard let data = try? Data(contentsOf: url),
                  let dto = try? JSONDecoder().decode(PackJsonDTO.self, from: data) else { return nil }
            return Self(id: url, dto: dto)
        }
    }

    init(id: URL, dto: PackJsonDTO) {
        self.id = id
        self.dto = dto
    }

    init(saving dto: PackJsonDTO) throws {
        try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
        self.init(id: Self.directory.appending(path: UUID().uuidString + ".json"), dto: dto)
        try JSONEncoder().encode(dto).write(to: id, options: .atomic)
    }
}
