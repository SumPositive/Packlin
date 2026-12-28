// パック編集のナビ内で、編集中のパックAと比較するパックBを選ぶ
import SwiftUI
import SwiftData

struct PackComparisonView: View {
    let source: M1Pack
    @Query(sort: \M1Pack.order) private var packs: [M1Pack]
    @State private var secondID: M1Pack.ID?
    private let store = UsagePlanStore.shared

    var body: some View {
        if store.isChecking {
            ProgressView()
        } else if store.plan != .plus {
            // 購入前に見比べ方とコピーの例を案内する
            UsagePlanSheet(isPushed: true, feature: .compare)
        } else {
            let candidates = packs.filter { $0.id != source.id }
            List {
                Section {
                    HStack {
                        Image(systemName: "a.circle.fill").foregroundStyle(Color.accentColor)
                        source.name.placeholderText("new.pack")
                        Spacer()
                        Text(source.itemCount, format: .number).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                Section {
                    if candidates.isEmpty {
                        Text("compare.minimum").foregroundStyle(.secondary)
                    }
                    ForEach(candidates) { pack in
                        Button {
                            secondID = pack.id
                        } label: {
                            HStack {
                                pack.name.placeholderText("new.pack")
                                Spacer()
                                Text(pack.itemCount, format: .number).monospacedDigit().foregroundStyle(.secondary)
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    Text("compare.second")
                } footer: {
                    Text("compare.help")
                }
            }
            .sheetContentBackground()
            .comparisonNavigation()
            // 比較から戻ったときは別のパックBを選び直せる
            .navigationDestination(item: $secondID) { id in
                if let target = candidates.first(where: { $0.id == id }) {
                    PackComparisonResults(left: source, right: target)
                } else {
                    Text("no.packs.found")
                }
            }
        }
    }
}

// 選択画面と比較結果のどちらからも、同じナビで使い方を開く
private extension View {
    func comparisonNavigation() -> some View {
        navigationTitle("compare.title")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    ScreenHelpButton(page: .comparison)
                }
            }
            .sheetNavigationHost()
    }
}

private struct PackComparisonResults: View {
    let left: M1Pack
    let right: M1Pack
    @Environment(\.modelContext) private var context
    @EnvironmentObject private var history: UndoStackService
    // 最初は両方のパックに共通するアイテムも表示する
    @State private var differencesOnly = false
    @State private var pending: PackComparison.Row?
    @State private var copyFailed = false
    @ScaledMetric(relativeTo: .body) private var scaledNumberWidth: CGFloat = 56
    // 文字サイズが大きい場合も名称の幅を残す
    private var numberWidth: CGFloat { min(scaledNumberWidth, 78) }

    var body: some View {
        let rows = PackComparison(left: left, right: right).rows
        let visible = differencesOnly ? rows.filter(\.differs) : rows
        List {
            // 集計とコピーの詳しい説明は右上のヘルプにまとめる
            Toggle("compare.only", isOn: $differencesOnly)
            Section {
                if visible.isEmpty {
                    Text(LocalizedStringKey(rows.isEmpty ? "compare.empty" : "compare.same"))
                        .foregroundStyle(.secondary)
                }
                ForEach(visible) { row in
                    HStack(spacing: 6) {
                        Text(row.id)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        quantity(row.leftNeed, row: row, destination: left)
                        quantity(row.rightNeed, row: row, destination: right)
                    }
                }
            } header: {
                // 長い一覧でもパック名と数量の列を一緒に確認できるよう見出しにまとめる
                VStack(alignment: .leading, spacing: 6) {
                    packLabel(left, icon: "a.circle.fill")
                    packLabel(right, icon: "b.circle.fill")
                    HStack(spacing: 6) {
                        Text("needed").frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "a.circle.fill").frame(width: numberWidth)
                        Image(systemName: "b.circle.fill").frame(width: numberWidth)
                    }
                }
                .font(.subheadline.weight(.semibold))
                .textCase(nil)
            }
        }
        .listStyle(.plain)
        .sheetContentBackground()
        .comparisonNavigation()
        .alert(item: $pending) { row in
            // 同名の複数行をコピーする場合も件数とコピー先を先に確認する
            let destination = row.leftNeed == nil ? left : right
            let name = destination.name.isEmpty ? String(localized: "new.pack") : destination.name
            // パック名が同じ場合もA・Bの記号でコピー先を区別する
            let target = (row.leftNeed == nil ? "A · " : "B · ") + name
            let message = String(format: String(localized: "compare.confirm"), row.itemIDs.count, target)
            return Alert(title: Text(verbatim: row.id), message: Text(message),
                         primaryButton: .default(Text("compare.copy")) { copy(row) },
                         secondaryButton: .cancel(Text("cancel")))
        }
        .alert("compare.failed", isPresented: $copyFailed) { Button("OK") {} }
    }

    private func packLabel(_ pack: M1Pack, icon: String) -> some View {
        HStack {
            Image(systemName: icon).foregroundStyle(Color.accentColor)
            pack.name.placeholderText("new.pack").lineLimit(2)
        }
    }

    // 未登録の側にだけ追加ボタンを出し、登録済みの必要数を上書きしない
    @ViewBuilder
    private func quantity(_ value: Int?, row: PackComparison.Row, destination: M1Pack) -> some View {
        if let value {
            Text(value, format: .number)
                .monospacedDigit()
                .fontWeight(row.differs ? .bold : .regular)
                .minimumScaleFactor(0.7)
                .lineLimit(1)
                .frame(width: numberWidth)
                .accessibilityLabel(destination.name.placeholderText("new.pack"))
                .accessibilityValue(Text(value, format: .number))
        } else {
            Button { pending = row } label: {
                Image(systemName: "plus.circle")
                    .font(.title3)
                    .frame(width: numberWidth, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(Text("compare.copy"))
            .accessibilityValue(destination.name.placeholderText("new.pack"))
        }
    }

    private func copy(_ row: PackComparison.Row) {
        guard UsagePlanStore.shared.plan == .plus else { return }
        let source = row.leftNeed == nil ? right : left
        let destination = row.leftNeed == nil ? left : right
        let items = PackComparison.copyCandidates(row, from: source, to: destination)
        guard !items.isEmpty else {
            copyFailed = true
            return
        }
        // 縦覧の一括コピーと同じ扱いで、まとめて取り消せるようにする
        history.perform(context: context) {
            destination.appendCopies(of: items, sourcePackName: source.name, in: context)
        }
        let name = destination.name.isEmpty ? String(localized: "new.pack") : destination.name
        let message = String(format: String(localized: "bulk.copy.done"), items.count, name)
        ToastCenter.shared.show(ToastMessage(text: message, systemImage: "checkmark.circle", tint: .accentColor))
    }
}
