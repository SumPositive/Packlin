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
        // 設定のシートを重ねず、このナビへ積む
        .navigationDestination(isPresented: $showingPlans) { UsagePlanSheet(isPushed: true) }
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
    func allow(_ context: ModelContext, packs: Int = 0, items: Int = 0,
               onLimit: (() -> Void)? = nil) -> Bool {
        if packs <= 0 && items <= 0 { return true }
        // 確認中に操作が届いても、仮の無料枠でプラン変更を促さない
        guard !isChecking else {
            ToastCenter.shared.show(ToastMessage(text: String(localized: "plan.checking"),
                                                 systemImage: "hourglass", tint: .accentColor))
            return false
        }
        if plan == .plus { return true }
        do {
            let usage = PlanUsage(try context.fetch(FetchDescriptor<M1Pack>()))
            if plan.allows(usage, packs: packs, items: items) { return true }
            // 表示元がシートを管理できる場合は、閉じかけのポップオーバーを経由しない
            if let onLimit {
                onLimit()
            } else if let presenter = UIApplication.topMostViewController() {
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

struct UsagePlanSheet: View {
    let addingPacks: Int
    let addingItems: Int
    /// 設定のシートから開くときは、シートを重ねずにそのナビへ積む
    let isPushed: Bool

    // 機能から開いたときだけ、使い道をプランの上に表示する
    let feature: PremiumFeature?

    // 追加操作から開いた場合は切り替え後も今回の件数で判定する
    init(addingPacks: Int = 0, addingItems: Int = 0, isPushed: Bool = false, feature: PremiumFeature? = nil) {
        self.feature = feature
        self.addingPacks = addingPacks
        self.addingItems = addingItems
        self.isPushed = isPushed
    }

    @Query private var packs: [M1Pack]
    @Environment(\.dismiss) private var dismiss
    @AppStorage(AppStorageKey.appearanceMode) private var appearanceMode: AppearanceMode = .default
    @State private var message: String?
    private let store = UsagePlanStore.shared

    var body: some View {
        let usage = PlanUsage(packs)
        SheetNavigationContainer(isPushed: isPushed) {
            List {
                if let feature, store.plan != .plus {
                    Section("plan.plus") { feature }
                }
                Section {
                    UsageMeters(usage: usage, addingPacks: addingPacks, addingItems: addingItems)
                } header: {
                    HStack {
                        Text("plan.usage")
                        Spacer()
                        if store.isChecking { ProgressView() } else { Text(store.plan.title) }
                    }
                }
                #if DEBUG
                // 購入ボタンとは別に、商品情報の取得前でも切り替えられるようにする
                Section {
                    @Bindable var debugStore = store
                    Toggle("plan.plus", isOn: $debugStore.debugPremium)
                        .disabled(store.isBusy)
                        .onChange(of: store.debugPremium) { _, enabled in
                            if !enabled && store.plan != .plus { store.loadProduct() }
                        }
                } header: {
                    Text(verbatim: "DEBUG")
                }
                #endif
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
                    // 購入ボタンから独立させ、商品情報の取得中や購入後も説明を開けるようにする
                    NavigationLink {
                        PremiumFeaturesView()
                    } label: {
                        HStack(spacing: 10) {
                            PremiumBadge()
                            // リンク名を遷移先のタイトルとそろえる
                            Text("plan.features.title")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Color.accentColor)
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
            .sheetContentBackground()
            .navigationTitle("plan.title")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // ほかのシートと同じ左上の閉じるボタン。積んだときはナビの戻るで設定へ戻る
                if !isPushed {
                    ToolbarItem(placement: .topBarLeading) {
                        SheetCloseButton { dismiss() }
                    }
                }
            }
            .alert("plan.title", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("OK") { message = nil }
            } message: { Text(message ?? "") }
            .onAppear { if store.plan != .plus { store.loadProduct() } }
        }
        // 単独で開くときだけ配色を渡し、設定から開くときはその配色を引き継ぐ
        .modifier(PacklinAppearance(mode: appearanceMode, isEnabled: !isPushed))
        .opaqueSheetBackground()
    }

    // 買い切り価格はストアから取得した現地通貨で表示する
    private func planRow(_ option: UsagePlan, price: String? = nil) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 5) {
                // 価格はプラン名の右に並べ、横幅が足りないときだけ次の行に送る
                // 購入画面だけ商品名に買い切り表記を付ける
                let title = Text(option == .plus ? "plan.premium.displayName" : option.title).font(.headline)
                if let price {
                    let priceLabel = Text(verbatim: price).bold()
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

// 利用プランと同じナビ内で、購入前にも各機能の使い道を確認できる
private struct PremiumFeaturesView: View {
    var body: some View {
        List {
            PremiumFeature.combine
            PremiumFeature.compare
            PremiumFeature.pdf
            PremiumFeature.search
        }
        .sheetContentBackground()
        .navigationTitle("plan.features.title")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// 購入前の案内とプレミアム機能一覧で同じ使用例を見せる
enum PremiumFeature: View {
    case combine, compare, pdf, search

    var body: some View {
        switch self {
        case .combine:
            feature("combine.title", icon: "square.stack.3d.up", detail: "combine.useCase")
        case .compare:
            feature("compare.title", icon: "arrow.left.arrow.right", detail: "plan.features.compare")
        case .pdf:
            feature("pdf.title", icon: "printer", detail: "plan.features.pdf")
        case .search:
            feature("search.allPacks", icon: "magnifyingglass", detail: "plan.features.search")
        }
    }

    // アイコンの右側に機能名と短い説明をそろえる
    private func feature(_ title: LocalizedStringKey, icon: String, detail: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(Color.accentColor)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }
}
