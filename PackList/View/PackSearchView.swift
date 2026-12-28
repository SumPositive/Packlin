// パック一覧から全パックを検索し、結果から直接アイテムを編集する
import SwiftUI
import SwiftData

struct PackSearchView: View {
    private let store = UsagePlanStore.shared

    var body: some View {
        // 購入状態を確認するまで全パックの検索データは読み込まない
        if store.isChecking {
            ProgressView()
        } else if store.plan == .plus {
            PackSearchSource()
        } else {
            // 購入前に横断検索の使い方を例で示す
            UsagePlanSheet(isPushed: true, feature: .search)
        }
    }
}

private struct PackSearchSource: View {
    @Query(sort: \M1Pack.order) private var packs: [M1Pack]

    var body: some View {
        // 検索語は子画面で管理し、編集で内容が変わったときに検索データを更新する
        PackSearchList(sources: packs.map { PackSearch($0) })
    }
}

private struct PackSearchList: View {
    let sources: [PackSearch]
    @Environment(\.packlinPalette) private var palette
    @State private var query = ""
    @State private var index: [PackSearch.Index]?
    @FocusState private var focused: Bool

    var body: some View {
        let key = query.trimmingCharacters(in: .whitespacesAndNewlines).fuzzySearchKey
        VStack(spacing: 0) {
            searchField
            if key.isEmpty {
                ContentUnavailableView("search.allPacks", systemImage: "magnifyingglass",
                                       description: Text("search.allPacks.help"))
            } else if let index {
                results(index, key: key)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(palette.canvas)
        .navigationTitle("search.allPacks")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { focused = query.isEmpty }
        .task(id: sources) {
            // 編集から戻ったときも検索語を残し、新しい内容で照合する
            if let index, index.map(\.pack) == sources { return }
            index = nil
            let input = sources
            let work = Task.detached(priority: .userInitiated) {
                var result: [PackSearch.Index] = []
                for pack in input {
                    if Task.isCancelled { break }
                    result.append(PackSearch.Index(pack))
                }
                return result
            }
            let updated = await withTaskCancellationHandler {
                await work.value
            } onCancel: {
                work.cancel()
            }
            if !Task.isCancelled { index = updated }
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("search.allPacks.placeholder", text: $query)
                .focused($focused)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                .onSubmit { focused = false }
            if !query.isEmpty {
                Button {
                    query = ""
                    focused = true
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .accessibilityLabel(Text("clear"))
            }
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    // 同名のパックやアイテムをまとめず、IDで区別する
    @ViewBuilder
    private func results(_ index: [PackSearch.Index], key: String) -> some View {
        let sections = PackSearch.results(in: index, key: key)
        if sections.isEmpty {
            ContentUnavailableView.search(text: query)
        } else {
            List {
                ForEach(sections) { section in
                    Section {
                        ForEach(section.hits) { item in
                            NavigationLink(value: AppDestination.itemEdit(packID: section.id,
                                                                          groupID: item.groupID,
                                                                          itemID: item.id, sort: nil)) {
                                resultRow(item)
                            }
                            .listRowBackground(Rectangle().fill(palette.rowStyle))
                        }
                    } header: {
                        HStack {
                            Image(systemName: "case")
                            section.name.placeholderText("new.pack")
                            Spacer()
                            Text(section.hits.count, format: .number).monospacedDigit()
                        }
                        .textCase(nil)
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.immediately)
        }
    }

    // 名称以外の一致も分かるよう、タグとメモを添える
    private func resultRow(_ item: PackSearch.Item) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                item.name.placeholderText("new.item").font(.body.weight(.semibold))
                Spacer()
                HStack(spacing: 4) {
                    Text("needed")
                    Text(item.need, format: .number).monospacedDigit()
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize()
            }
            if let group = item.groupName {
                HStack(spacing: 4) {
                    Image(systemName: "folder")
                    group.placeholderText("new.group")
                }
                .foregroundStyle(.secondary)
            }
            if !item.tags.isEmpty {
                Text(item.tags.map { "#" + $0 }.joined(separator: "  ")).foregroundStyle(palette.tagText)
            }
            if !item.memo.isEmpty {
                Text(item.memo).foregroundStyle(palette.memoText)
            }
        }
        .font(.subheadline)
        .padding(.vertical, 4)
    }
}
