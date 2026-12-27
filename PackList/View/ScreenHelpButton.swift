// 各画面の操作と状態の見方を、ヘッダーの「？」から開く
import SwiftUI

enum ScreenHelpPage {
    // 状態によって説明や操作が変わる画面にも共通のヘッダーと本文を使う
    case sections(LocalizedStringKey, [HelpTextSection], footer: AnyView? = nil)
    case packs
    case combination
    case comparison
    case packEdit(usesNewLayout: Bool)
    case groupEdit(usesNewLayout: Bool)
    case tags
    case fontSize
    case externalAI(editing: Bool, shortcut: PacklinAI?)
    case groups
    case items
    case browse(isTagMode: Bool, options: [ItemSortOption])
    case edit(usesDial: Bool, usesNewLayout: Bool)

    // 画面名または項目名をヘルプシートのタイトルにする
    var screenTitle: LocalizedStringKey {
        switch self {
        case .sections(let title, _, _): title
        case .packs: "pack.list"
        case .combination: "combine.title"
        case .comparison: "compare.title"
        case .groups: "group.list"
        case .items, .browse: "item.list"
        case .edit: "item.edit"
        case .packEdit: "edit.pack"
        case .groupEdit: "edit.group"
        case .tags: "tags"
        case .fontSize: "font.size"
        case .externalAI(let editing, _): editing ? "external.edit" : "external.create"
        }
    }
}

// 初期画面と同じ15ptで画面名を1行に収め、隣のヘルプボタンの幅を確保する
struct ScreenHeaderTitle: View {
    let title: LocalizedStringKey

    var body: some View {
        Text(title)
            .font(.system(size: 15))
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .layoutPriority(1)
    }
}

struct ScreenHelpButton: View {
    let page: ScreenHelpPage
    // 項目名の横では従来の小さな疑問符を使う
    var isInline = false
    @State private var showsHelp = false
    @AppStorage(AppStorageKey.fontScale) private var fontScale: FontScale = .default
    // シートの中ではシートを重ねず、元シートのナビへ積む
    @Environment(\.sheetPush) private var sheetPush

    private func openHelp() {
        if let sheetPush {
            sheetPush(AnyView(ScreenHelpSheet(page: page, isPushed: true)))
        } else {
            showsHelp = true
        }
    }

    var body: some View {
        Group {
            if isInline {
                HelpQuestionButton(accessibilityLabel: page.screenTitle) { openHelp() }
            } else {
                Button {
                    openHelp()
                } label: {
                    Image(systemName: "questionmark.circle")
                        .font(.body.weight(.medium))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 44, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("screen.help"))
            }
        }
        .sheet(isPresented: $showsHelp) {
            ScreenHelpSheet(page: page)
                .appFontScale(fontScale)
                .opaqueSheetBackground()
                .presentationDragIndicator(.visible)
        }
    }
}

// 操作を確定して閉じるシートでも共通の画面ヘルプを使う
struct ScreenHelpSheet: View {
    @Environment(\.packlinPalette) private var palette
    // 文中のバッジにも画面と同じ配色・文字サイズ・解像度を使う
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.displayScale) private var displayScale
    @Environment(\.locale) private var locale
    let page: ScreenHelpPage
    // 元シートのナビへ積むときは、閉じるボタンの代わりにナビの戻るを使う
    var isPushed = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SheetNavigationContainer(isPushed: isPushed) {
            List {
                topics
            }
            // タグを含めてすべてのヘルプでタイトル下の余白をそろえる
            .contentMargins(.top, 4, for: .scrollContent)
            // ヘルプのカード間にも選択中の背景色を使う
            .sheetContentBackground()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(page.screenTitle).font(.headline).lineLimit(1).minimumScaleFactor(0.75)
                }
                if !isPushed {
                    ToolbarItem(placement: .topBarLeading) {
                        SheetCloseButton { dismiss() }
                    }
                }
            }
        }
    }

    // 一覧では用語の説明を先頭に置き、その後に目的別の操作を並べる
    @ViewBuilder private var topics: some View {
        switch page {
        case let .sections(_, sections, footer):
            // 説明を再生成してもパネル内の確認操作を維持する
            ForEach(sections.indices, id: \.self) { index in
                let section = sections[index]
                topic(LocalizedStringKey(section.title)) {
                    row(message: Text(verbatim: section.paragraphs.joined(separator: "\n\n"))) {
                        Image(systemName: section.systemImage ?? "info.circle").imageScale(.large)
                    }
                    // 関連する操作は最後のパネル内に収める
                    if index == sections.indices.last, let footer {
                        footer.frame(maxWidth: .infinity)
                    }
                }
            }
        case .comparison:
            // 比較の流れに沿って、数量の読み方とコピー先を説明する
            topic("compare.second") {
                row("arrow.left.arrow.right", "compare.help")
                row("chevron.backward", "compare.reselect")
            }
            topic("needed") {
                row("number", "compare.rules")
                row("0.circle", "compare.zero")
            }
            topic("compare.only") {
                row("line.3.horizontal.decrease.circle", "compare.filter")
            }
            topic("compare.copy") {
                row("plus.circle", "compare.example")
                row("checklist", "compare.progress")
                row("arrow.uturn.backward", "compare.undo")
            }
        case .combination:
            // 同じ数量の例で3つの処理の違いを説明する
            topic("combine.title") {
                row("square.stack.3d.up", "combine.steps")
                row("tag", "combine.details")
            }
            topic("combine.duplicates") {
                row("number", "combine.example")
                row("text.alignleft", "combine.priority")
            }
        case .packs:
            topic("guide.pack.what") {
                row("case", "packs.gather.everything.bag.backpack")
            }
            topic("guide.pack.create") {
                row("guide.pack.create.intro") { PackAddIcon() }
                // 追加メニュー（PackAddPopoverView）と同じ記号を使い、導入文の下にインデントして並べる
                VStack(alignment: .leading, spacing: 0) {
                    row("hand.tap", "guide.pack.create.manual")
                    row("wand.and.stars", "guide.pack.create.ai")
                    row(sfSymbolName("square.and.arrow.down.on.square", fallback: "square.and.arrow.down"), "guide.pack.create.public")
                    row(message: combinationMessage) {
                        Image(systemName: "square.stack.3d.up").imageScale(.large)
                    }
                    .accessibilityLabel(Text("\(Text("combine.info")) \(Text("plan.plus"))"))
                }
                .padding(.leading, 20)
                row("guide.pack.append") { PackAddIcon() }
            }
            topic("guide.pack.rename") {
                row("case", "guide.pack.rename.step")
                // 一覧と同じタグ付きのかばんで分類方式の切り替えを案内する
                row("guide.pack.classify") {
                    PackStatusIcon(allItemsChecked: false, allSufficientStock: false)
                        .overlay(alignment: .top) {
                            PackTagModeHangingIcon(outlineColor: Color(.secondarySystemGroupedBackground))
                        }
                }
            }
            topic("guide.pack.contents") {
                row("hand.tap", "guide.pack.contents.step")
            }
            // 未購入でも検索できる内容を確認できるようにする
            topic("search.allPacks", premium: true) {
                row("magnifyingglass", "search.allPacks.help")
            }
            mistakes
            topic("guide.pack.delete") { deleteRow }
            status
            topic("guide.backup") {
                row("gearshape", "guide.settings")
                row("square.and.arrow.up", "guide.export")
            }
        case .groups:
            topic("guide.group.what") {
                row("square", "groups.split.gear.into.pouches.such")
            }
            topic("guide.group.create") {
                row("plus.square", "guide.add")
                row("plus.square", "screen.help.append")
            }
            topic("guide.group.edit") {
                row("square", "guide.group.rename")
                row("hand.tap", "guide.group.open")
            }
            topic("guide.find") {
                row("list.bullet.rectangle", "guide.find.step")
            }
            mistakes
            topic("guide.group.delete") { deleteRow }
            status
        case .packEdit(let usesNewLayout):
            editorTopics(isPack: true, usesNewLayout: usesNewLayout)
            // 購入前でも手順を確認できるよう、対象プランを見出しに示す
            topic("pdf.title", premium: true) { row("printer", "pdf.help") }
            topic("external.edit") { row("wand.and.stars", "external.guide") }
            // 比較はパック編集の操作パネルから開く
            topic("compare.title", premium: true) {
                row("arrow.left.arrow.right", "compare.help")
            }
        case .groupEdit(let usesNewLayout):
            editorTopics(isPack: false, usesNewLayout: usesNewLayout)
        case .tags:
            tagTopics
        case .fontSize:
            fontSizeTopics
        case .externalAI(let editing, let shortcut):
            externalTopics(editing: editing, shortcut: shortcut)
        case .items:
            itemIntroduction
            addItem
            itemTopics
        case .browse(let isTagMode, let options):
            itemIntroduction
            if isTagMode { addItem }
            topic("guide.find") {
                row("magnifyingglass", "guide.search")
            }
            // 並べ替え条件ごとに短い説明だけを表示する
            topic("guide.sort") {
                row("chevron.down", "guide.sort.step")
                ForEach(options) { option in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(option.title).fontWeight(.medium)
                        Text(option.helpDescription).foregroundStyle(.secondary)
                    }
                }
            }
            filterTopic
            if isTagMode {
                topic("guide.bulk") { row("checklist", "guide.bulk.step") }
            }
            itemTopics
        case .edit(let usesDial, _):
            addItem
            topic("guide.repeat") { row("return", "item.name.returnHint") }
            topic("guide.quantity") {
                // 現在の入力方式にかかわらず、選べる3通りの操作を案内する
                row("number.square", "guide.keypad")
                row("plus.forwardslash.minus", "guide.stepper")
                row("dial.medium", "guide.dial")
                Text("guide.quantity.switch")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if usesDial {
                    row("slider.horizontal.3", "item.quantity.dialSettings")
                }
            }
            mistakes
            status
        }
        if let destination = backLabel {
            topic("guide.back") { row("chevron.backward", destination) }
        }
    }

    // タグ式はグループ一覧を経由しない
    private var backLabel: LocalizedStringKey? {
        switch page {
        case .sections, .packs, .combination, .comparison, .packEdit, .groupEdit, .tags, .fontSize, .externalAI: nil
        case .groups, .browse(true, _): "back.packs"
        case .items, .browse(false, _): "back.groups"
        case .edit: "back.items"
        }
    }

    // パックとグループに共通する操作は同じ順序で案内する
    @ViewBuilder private func editorTopics(isPack: Bool, usesNewLayout: Bool) -> some View {
        topic("guide.editor.name") {
            row("pencil", "guide.editor.fields")
            row("chevron.down", "guide.editor.close")
        }
        topic("guide.editor.check") {
            if usesNewLayout {
                row("chevron.compact.down", "guide.editor.expand")
                row("checkmark.circle.fill", "guide.editor.check.on")
                row("circle", "guide.editor.check.off")
            } else {
                row(isPack ? "case" : "square", "guide.editor.toggle")
            }
        }
        if isPack {
            topic("guide.editor.classify") {
                row("tag.fill", "guide.pack.classify")
                row("questionmark.circle", "guide.editor.compare")
            }
        }
        topic(isPack ? "guide.editor.pack.copy" : "guide.editor.group.copy") {
            row("plus.square.on.square", "guide.editor.copy.step")
        }
        if isPack {
            topic("guide.editor.share") {
                row(usesNewLayout ? "arrow.up.doc" : "square.and.arrow.up", "guide.editor.file")
                row(usesNewLayout ? "globe" : sfSymbolName("square.and.arrow.up.on.square", fallback: "square.and.arrow.up"),
                    "guide.editor.publish")
            }
        } else {
            topic("guide.editor.move") {
                row("hand.point.up.left.and.text", "guide.editor.move.step")
                row("plus.square.on.square", "guide.editor.keep")
            }
        }
        topic(isPack ? "guide.pack.delete" : "guide.group.delete") {
            row("trash", "guide.editor.delete")
        }
    }

    // 外部AIの操作手順を、依頼から取り込みまで画面と同じ順に示す
    @ViewBuilder private func externalTopics(editing: Bool, shortcut: PacklinAI?) -> some View {
        topic("external.request") {
            row("square.and.pencil", editing ? "external.example.edit" : "external.example")
            // 端末内生成にはショートカットが不要なことを案内する
            if PacklinAI.appleAvailable { row("iphone", "ai.local.note") }
        }
        // 標準のコピー方式を先に説明し、再追加は有効な経路だけに表示する
        topic("Claude / ChatGPT") {
            row("doc.on.doc", "ai.copy.guide")
            row("link", "ai.instructions")
            row("checkmark.shield", "ai.first")
            // キャンセルや削除後は選択中の経路だけを再追加できる
            if let shortcut, let url = shortcut.installURL {
                Link(destination: url) {
                    Label("ai.reinstall", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                Text(verbatim: shortcut.name).font(.footnote).foregroundStyle(.secondary)
            }
        }
        topic("ai.manual") {
            row("doc.on.doc", "external.help.send")
            if editing { row("lock", "external.privacy") }
        }
        topic("external.reply") {
            row("curlybraces", "external.help.json")
            // 小さな画面でも横スクロールせずに読める短い例にする
            Text(verbatim: ExternalPack.exampleJSON)
                .font(.system(.footnote, design: .monospaced))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10))
        }
        topic("external.receive") {
            row("doc.on.clipboard", "external.help.paste")
            row("folder", "external.help.file")
            // 修正時は新規追加専用の共有ファイルを案内しない
            row("doc.text", editing ? "external.guide" : "external.formats")
            if editing { row("arrow.triangle.2.circlepath", "external.help.edit") }
        }
        // 実際に回答を取り込めたサービスだけを載せる
        if !ExternalPack.verifiedApps.isEmpty {
            topic("external.help.verified") {
                ForEach(ExternalPack.verifiedApps, id: \.self) { app in
                    Text(verbatim: "・\(app)")
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                // 確認済みの一覧と、ほかのAIについての補足を分ける
                Text("external.help.other")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        topic("external.skill") {
            row("shippingbox", "external.skill.hint")
            // スキルはアプリに同梱し、ネットワーク接続なしでも配布できる
            if let url = Bundle.main.url(forResource: "packlin", withExtension: "zip") {
                ShareLink(item: url) { Label("external.skill", systemImage: "square.and.arrow.up") }
                    .buttonStyle(.borderless)
            }
        }
    }

    // 設定アプリへのリンクを変更手順のすぐ下に置く
    @ViewBuilder private var fontSizeTopics: some View {
        topic("help.font.size.change") {
            row("textformat.size", "help.font.size.intro")
            row("gearshape", "help.font.size.steps")
            Text(AttributedString(localized: "font.size.systemNote").underliningLinks())
                .frame(maxWidth: .infinity, alignment: .trailing)
                .multilineTextAlignment(.trailing)
        }
        topic("help.font.size.larger") {
            row("accessibility", "help.font.size.accessibility")
        }
        topic("help.font.size.follow") {
            row("iphone", "help.font.size.auto")
        }
    }

    // タグ欄の説明も、目的と実際の操作を組み合わせたカードにする
    @ViewBuilder private var tagTopics: some View {
        topic("guide.tags.what") {
            row("tag", "guide.tags.intro")
            row("line.3.horizontal.decrease.circle", "guide.tags.filter")
        }
        topic("guide.tags.find") {
            row("magnifyingglass", "guide.tags.search")
            row("plus.circle.fill", "guide.tags.add")
        }
        topic("guide.tags.change") {
            row("hand.tap", "guide.tags.toggle")
            row("guide.tags.unused") {
                // 未使用のタグは実際の点線と斜線で示す
                TagChip(title: "A", isSelected: false, isUnused: true) {}
                    .allowsHitTesting(false)
            }
        }
        topic("guide.tags.manage") {
            row("square.and.pencil", "guide.tags.edit")
        }
    }

    // ボタンを押す順に、各状態で表示されるアイテムを説明する
    private var filterTopic: some View {
        topic("guide.filter") {
            Text("guide.filter.step")
            ForEach(RemainingFilter.allCases, id: \.self) { filter in
                HStack(spacing: 12) {
                    RemainingFilterBadge(filter: filter)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(filter.title).fontWeight(.semibold)
                        Group {
                            switch filter {
                            case .all: Text("guide.filter.all")
                            case .unchecked: Text("guide.filter.unchecked")
                            case .short: Text("guide.filter.short")
                            }
                        }
                        .foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var mistakes: some View {
        topic("guide.undo") {
            row("arrow.uturn.backward", "undo.last.change")
            row("arrow.uturn.forward", "redo.undone.change")
        }
    }

    private var deleteRow: some View {
        row("trash", "guide.delete.step")
    }

    private var addItem: some View {
        topic("guide.item.create") {
            row("plus.circle", "guide.add")
            switch page {
            case .items: row("plus.circle", "screen.help.append")
            case .browse: row("plus", "screen.help.append")
            default: EmptyView()
            }
        }
    }

    private var itemIntroduction: some View {
        topic("guide.item.what") {
            row("circle", "items.things.smallest.pieces")
        }
    }

    // アイテム一覧と縦覧では名前、数量、チェックのタップ位置が共通
    @ViewBuilder private var itemTopics: some View {
        topic("guide.item.edit") {
            row("hand.tap", "guide.item.edit.step")
            row("circle", "guide.item.check")
        }
        mistakes
        topic("guide.item.delete") { deleteRow }
        status
    }

    // 説明が折り返されても文末に続くよう、バッジを文中の画像として配置する
    private var combinationMessage: Text {
        let renderer = ImageRenderer(content: PremiumBadge()
            .fixedSize()
            .environment(\.colorScheme, colorScheme)
            .environment(\.dynamicTypeSize, dynamicTypeSize)
            .environment(\.locale, locale))
        renderer.scale = displayScale
        guard let image = renderer.uiImage else {
            return Text("\(Text("combine.info")) \(Text("plan.plus"))")
        }
        let badge = Text(Image(uiImage: image).renderingMode(.original)).baselineOffset(-3)
        return Text("\(Text("combine.info")) \(badge)")
    }

    // 見出しと手順を同じカードに収め、読み上げでも見出しを移動できるようにする
    private func topic<Content: View>(_ title: LocalizedStringKey, premium: Bool = false,
                                      @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(title).font(.headline)
                if premium {
                    Spacer(minLength: 0)
                    PremiumBadge()
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            content()
                .font(.subheadline)
        }
        .padding(.vertical, 6)
    }

    // 一覧で使うマークと説明を一対一で対応させる
    @ViewBuilder private var status: some View {
        switch page {
        case .sections, .combination, .comparison, .packEdit, .groupEdit, .tags, .fontSize, .externalAI:
            EmptyView()
        case .packs:
            topic("guide.pack.status") {
                row("lacking") { PackStatusIcon(allItemsChecked: false, allSufficientStock: false) }
                row("enough") { PackStatusIcon(allItemsChecked: false, allSufficientStock: true) }
                row("pack.items.all.checked") { PackStatusIcon(allItemsChecked: true, allSufficientStock: true) }
            }
        case .groups:
            topic("guide.group.status") {
                row("square", "lacking")
                row("circle.square", "enough")
                row("checkmark.square", "group.items.all.checked")
            }
        case .edit(_, true):
            // 新しい編集画面ではチェック済みが塗りつぶしになり、点線の表示はない
            topic("guide.item.status") {
                row("circle", "lacking")
                row("circle.circle", "enough")
                row("checkmark.circle.fill", "checked.regardless.count")
            }
        case .items, .browse, .edit(_, false):
            topic("guide.item.status") {
                row("circle", "lacking")
                row("circle.circle", "enough")
                row("checkmark.circle", "checked.regardless.count")
                row("circle.dashed", "not.needed")
            }
        }
    }

    private func row(_ symbol: String, _ text: LocalizedStringKey) -> some View {
        row(text) { Image(systemName: symbol).imageScale(.large) }
    }

    // 合成アイコンも同じ幅に揃え、長い説明は省略せず折り返す
    private func row<Icon: View>(_ text: LocalizedStringKey, @ViewBuilder icon: () -> Icon) -> some View {
        row(message: Text(text), icon: icon)
    }

    // 文中にバッジがある行も通常の説明と同じ位置にそろえる
    private func row<Icon: View>(message: Text, @ViewBuilder icon: () -> Icon) -> some View {
        HStack(spacing: 12) {
            icon()
                .foregroundStyle(Color.accentColor)
                .frame(width: 36)
                .accessibilityHidden(true)
            message
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 4)
    }
}

// ヘルプと利用プランで同じプレミアムバッジを使う
struct PremiumBadge: View {
    var body: some View {
        HStack(spacing: 2) {
            // 追加機能で便利になることを輝きで表す
            Image(systemName: "sparkles").accessibilityHidden(true)
            Text("plan.plus")
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(.primary)
        .padding(.horizontal, 5)
        .padding(.vertical, 2)
        .background(Color.orange.opacity(0.2), in: Capsule())
        .layoutPriority(1)
    }
}
