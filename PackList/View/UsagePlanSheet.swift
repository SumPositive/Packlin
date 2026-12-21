// 設定と追加時の案内で共通の利用状況を表示する
import SwiftUI
import SwiftData
import StoreKit

private extension UsagePlan {
    var title: LocalizedStringKey {
        switch self {
        case .free: "plan.free"
        case .advertising: "plan.ads"
        case .plus: "plan.plus"
        }
    }
}

struct UsagePlanSettings: View {
    @Query private var packs: [M1Pack]
    @State private var showingPlans = false

    var body: some View {
        Button { showingPlans = true } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("plan.title", systemImage: "chart.bar")
                    Spacer()
                    if UsagePlanStore.shared.isChecking {
                        ProgressView()
                    } else {
                        Text(UsagePlanStore.shared.plan.title).foregroundStyle(Color.accentColor)
                    }
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                }
                UsageMeters(usage: PlanUsage(packs))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $showingPlans) { UsagePlanSheet() }
    }
}

private struct UsageMeters: View {
    let usage: PlanUsage
    var addingPacks = 0
    var addingItems = 0
    private let store = UsagePlanStore.shared

    var body: some View {
        let limit = store.plan.limit
        let blocked = !store.plan.allows(usage, packs: addingPacks, items: addingItems)
        meter("plan.packs", usage.packs, limit?.packs)
        meter("plan.items", usage.items, limit?.items)
        // 一括コピーや取り込みでは、現在の件数に加えて操作後の合計も示す
        if !store.isChecking && blocked {
            Text(String(format: String(localized: "plan.projected"), usage.packs + addingPacks, usage.items + addingItems))
                .font(.footnote).bold()
        }
        if !store.isChecking && (!store.plan.fits(usage) || blocked) {
            Label("plan.limit", systemImage: "exclamationmark.triangle")
                .font(.footnote).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
        }
    }

    // 超過した場合も数値は実数を示し、バーだけを満杯にする
    private func meter(_ title: LocalizedStringKey, _ count: Int, _ limit: Int?) -> some View {
        VStack(spacing: 5) {
            HStack {
                Text(title)
                Spacer()
                if let limit, !store.isChecking {
                    Text("\(count.formatted()) / \(limit.formatted())").monospacedDigit()
                } else {
                    Text(count.formatted()).monospacedDigit()
                }
            }.font(.subheadline)
            if let limit, !store.isChecking {
                ProgressView(value: Double(min(count, limit)), total: Double(limit))
                    .tint(count < limit ? Color.accentColor : .orange)
            }
        }
    }
}

// 画面やシートの階層を問わず、変更前に現在の使用量と切り替え先を示す
extension UsagePlanStore {
    func allow(_ context: ModelContext, packs: Int = 0, items: Int = 0) -> Bool {
        if plan == .plus || (packs <= 0 && items <= 0) { return true }
        do {
            let usage = PlanUsage(try context.fetch(FetchDescriptor<M1Pack>()))
            if plan.allows(usage, packs: packs, items: items) { return true }
            if let presenter = UIApplication.topMostViewController() {
                let sheet = UsagePlanSheet(addingPacks: packs, addingItems: items)
                    .modelContainer(context.container)
                presenter.present(UIHostingController(rootView: sheet), animated: true)
            }
        } catch {
            logError(error, domain: "usage_count", message: "利用状況の取得失敗")
            let alert = UIAlertController(title: String(localized: "plan.title"), message: error.localizedDescription, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default))
            UIApplication.topMostViewController()?.present(alert, animated: true)
        }
        return false
    }

    // 上書きは差分だけを計上する
    func allow(_ context: ModelContext, importing dto: PackJsonDTO, replacing pack: M1Pack? = nil) -> Bool {
        allow(context, packs: pack == nil ? 1 : 0, items: dto.importedItemCount - (pack?.itemCount ?? 0))
    }
}

private struct UsagePlanSheet: View {
    let addingPacks: Int
    let addingItems: Int

    // 追加操作から開いた場合は切り替え後も今回の件数で判定する
    init(addingPacks: Int = 0, addingItems: Int = 0) {
        self.addingPacks = addingPacks
        self.addingItems = addingItems
    }

    @Query private var packs: [M1Pack]
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @AppStorage(AppStorageKey.appearanceMode) private var appearanceMode: AppearanceMode = .default
    @State private var message: String?
    private let store = UsagePlanStore.shared

    var body: some View {
        let usage = PlanUsage(packs)
        NavigationStack {
            List {
                Section {
                    UsageMeters(usage: usage, addingPacks: addingPacks, addingItems: addingItems)
                } header: {
                    HStack {
                        Text("plan.usage")
                        Spacer()
                        if store.isChecking { ProgressView() } else { Text(store.plan.title) }
                    }
                }
                Section {
                    ForEach([UsagePlan.free, .advertising], id: \.self) { option in
                        Button {
                            store.choose(option, usage: usage)
                        } label: {
                            planRow(option)
                        }
                        .disabled(store.plan == .plus || !option.fits(usage) || store.isChecking || store.isBusy)
                    }
                    if store.plan == .plus {
                        planRow(.plus)
                    } else if let product = store.product {
                        Button {
                            Task { message = await store.purchase() }
                        } label: {
                            planRow(.plus, price: product.displayPrice)
                        }
                        .disabled(store.isBusy || store.isChecking || store.needsVerification)
                    } else {
                        // 販売情報がない間は同じセルの右下で再取得と進捗を切り替える
                        VStack(alignment: .trailing, spacing: 8) {
                            planRow(.plus)
                            if store.productLoadFailed {
                                Button("plan.retry") { store.loadProduct() }
                                    .buttonStyle(.bordered)
                                    .font(.subheadline.weight(.semibold))
                                    .disabled(store.isBusy)
                            } else {
                                ProgressView()
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        // 説明文の明るさを保ち、取得失敗時だけ背景を暗くする
                        .listRowBackground(
                            Color(uiColor: .secondarySystemGroupedBackground)
                                .brightness(store.productLoadFailed ? -0.08 : 0)
                        )
                    }
                }
                if !store.pending.isEmpty {
                    Section("plan.pending") {
                        ForEach(store.pending) { result in
                            VStack(alignment: .leading) {
                                Text(result.dto.name)
                                Button("plan.pending.add") { resolve(result, save: true) }
                                    .buttonStyle(.borderless)
                                    .disabled(!store.plan.allows(usage, packs: 1, items: result.dto.importedItemCount))
                            }
                            .swipeActions(allowsFullSwipe: false) {
                                Button("delete", role: .destructive) { resolve(result, save: false) }
                            }
                        }
                    }
                }
                Section {
                    if store.needsVerification { Text("plan.unverified").foregroundStyle(.orange) }
                    Button("plan.restore") { Task { message = await store.restore() } }
                        .disabled(store.isBusy || store.isChecking)
                    if store.isBusy { ProgressView() }
                }
            }
            .navigationTitle("plan.title")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("done") { dismiss() }
                }
            }
            .alert("plan.title", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("OK") { message = nil }
            } message: { Text(message ?? "") }
            .onAppear { if store.plan != .plus { store.loadProduct() } }
        }
        .modifier(PacklinAppearance(mode: appearanceMode))
    }

    // 保留中に元のパックが編集されても上書きしないよう、新規パックとして保存する
    private func resolve(_ result: PendingGeneration, save: Bool) {
        do {
            if save {
                guard store.allow(context, importing: result.dto) else { return }
                try context.save()
                PackImporter.insertPack(from: result.dto, into: context, order: M1Pack.nextPackOrder(packs))
                do { try context.save() } catch {
                    context.rollback()
                    throw error
                }
            }
            try FileManager.default.removeItem(at: result.id)
            store.pending.removeAll { $0.id == result.id }
        } catch {
            message = error.localizedDescription
        }
    }

    // 買い切り価格はストアから取得した現地通貨で表示する
    private func planRow(_ option: UsagePlan, price: String? = nil) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 5) {
                // 価格はプラン名の右に並べ、横幅が足りないときだけ次の行に送る
                let title = Text(option.title).font(.headline)
                if let price {
                    let priceLabel = Text(String(format: String(localized: "plan.once"), price)).bold()
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            title
                            priceLabel
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        VStack(alignment: .leading, spacing: 3) {
                            title
                            priceLabel
                        }
                    }
                } else {
                    title
                }
                // ボタンの色を引き継がず、補足文はダークで白系、ライトで濃いグレーにする
                Group {
                    if let limit = option.limit {
                        Text(String(format: String(localized: "plan.capacity"), limit.packs, limit.items))
                    } else {
                        Text("plan.unlimited")
                    }
                }
                .font(.subheadline)
                .foregroundStyle(Color(uiColor: .label).opacity(0.88))
            }
            Spacer()
            if store.plan == option && !store.isChecking {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor)
            }
        }.contentShape(Rectangle())
    }
}
