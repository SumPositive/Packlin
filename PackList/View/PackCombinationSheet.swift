// パックを選び、同名アイテムの扱いを指定して合成する
import SwiftUI
import SwiftData

struct PackCombinationSheet: View {
    let onCreate: (String, PackCombination) -> Void
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \M1Pack.order) private var packs: [M1Pack]
    @State private var selected: Set<M1Pack.ID> = []
    @State private var name = ""
    @State private var rule: PackCombination.Rule = .maximum
    @State private var showingPlans = false
    private let store = UsagePlanStore.shared

    var body: some View {
        // タップ順によって重複時の採用内容が変わらないよう一覧順で合成する
        let sources = packs.filter { selected.contains($0.id) }
        let hasItems = sources.contains { 0 < $0.itemCount }
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        NavigationStack {
            List {
                Section {
                    TextField("pack.name", text: $name)
                        .onChange(of: name) { _, value in
                            if APP_MAX_NAME_INPUT_LEN < value.count {
                                name = String(value.prefix(APP_MAX_NAME_INPUT_LEN))
                            }
                        }
                    // 購入の確認中はプレミアムの案内を出さない
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            if !store.isChecking && store.plan != .plus {
                                Text("combine.premium").fontWeight(.semibold)
                                // 作成前に身近な組み合わせを紹介する
                                Text("combine.useCase")
                            } else {
                                Text("combine.info")
                            }
                        }
                        .font(.subheadline)
                        Spacer(minLength: 0)
                        ScreenHelpButton(page: .combination)
                    }
                    Picker("combine.duplicates", selection: $rule) {
                        Text("combine.maximum").tag(PackCombination.Rule.maximum)
                        Text("combine.sum").tag(PackCombination.Rule.sum)
                        Text("combine.separate").tag(PackCombination.Rule.separate)
                    }
                }

                Section("combine.select") {
                    ForEach(packs) { pack in
                        sourceRow(pack)
                    }
                }
            }
            .sheetContentBackground()
            .scrollDismissesKeyboard(.immediately)
            .navigationTitle("combine.title")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    SheetCloseButton { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if store.isChecking {
                        ProgressView()
                    } else if store.plan == .plus {
                        Button("combine.create") {
                            // 全アイテムの合成は作成時に一度だけ行う
                            onCreate(title, PackCombination(packs: sources, rule: rule))
                            dismiss()
                        }
                        .disabled(title.isEmpty || sources.count < 2 || !hasItems)
                    } else {
                        Button("plan.plus") { showingPlans = true }
                    }
                }
            }
            .navigationDestination(isPresented: $showingPlans) {
                UsagePlanSheet(isPushed: true, feature: .combine)
            }
            // 「？」のヘルプも合成シート内のナビで開く
            .sheetNavigationHost()
        }
        .opaqueSheetBackground()
    }

    // 選択状態と元パックの件数を並べて表示する
    private func sourceRow(_ pack: M1Pack) -> some View {
        let checked = selected.contains(pack.id)
        return Button {
            if checked { selected.remove(pack.id) } else { selected.insert(pack.id) }
        } label: {
            HStack {
                Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(checked ? Color.accentColor : Color.secondary)
                pack.name.placeholderText("new.pack").foregroundStyle(.primary)
                Spacer()
                Text(pack.itemCount, format: .number).foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(checked ? .isSelected : [])
    }
}
