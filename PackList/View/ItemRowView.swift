//
//  ItemRowView.swift
//  PackList
//
//  Created by sumpo on 2025/09/05.
//

import SwiftUI
import SwiftData
import UIKit

struct ItemRowView: View {
    let item: M3Item
    let isBulkMoveMode: Bool
    let isBulkMoveSelected: Bool
    let onEdit: (M3Item, CGPoint) -> Void
    let onToggleBulkMoveSelection: () -> Void
    /// スワイプの「コピー」で複製したとき、複製したアイテムを渡す（縦覧でコピー元の直下に並べるため）
    let onDuplicated: (M3Item) -> Void
    /// 名前の字間を詰めて見える文字数を増やす（アイテム縦覧だけ）。明細表示が「最小」「極小」なら文字も小さくする
    let compactsName: Bool

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @AppStorage(AppStorageKey.linkCheckWithStock) private var linkCheckWithStock: Bool = DEF_linkCheckWithStock
    @AppStorage(AppStorageKey.linkCheckOffWithZero) private var linkCheckOffWithZero: Bool = DEF_linkCheckOffWithZero
    // 表示モード（初心者／達人）を同じキーで共有し、ヘッダー表示を切り替える
    @AppStorage(AppStorageKey.displayMode) private var displayMode: DisplayMode = .default
    @AppStorage(AppStorageKey.fontScale) private var fontScale: FontScale = .default
    @AppStorage(AppStorageKey.rowTextLines) private var rowTextLines: RowTextLines = .default
    @AppStorage(AppStorageKey.weightDisplayInKg) private var weightDisplayInKg: Bool = DEF_weightDisplayInKg

    /// 名前の基準の文字サイズ（.title3 と同じ 20pt を、文字サイズ設定に合わせて拡大縮小する）
    @ScaledMetric(relativeTo: .title3) private var nameBaseSize: CGFloat = 20

    @State private var rowFrame: CGRect?
    /// 数量カプセルの位置（グローバル座標）。数量パネルの吹き出しの先をここへ向ける
    @State private var quantityFrame: CGRect?
    /// 数量（重量・カプセル）ボタンの測った幅。どちらのレイアウトでも測る
    /// （回り込みのときだけ測ると、下段へ切り替わったあと桁が減っても古い広い幅のままになり、回り込みに戻れないため）
    @State private var measuredQuantityWidth: CGFloat = 0
    /// 名前の書き出し位置（チェックボタンの幅）。2行目のタグ・3行目のメモをここへそろえる
    @State private var nameIndent: CGFloat = 30

    /// チェックを入れた回数。増えたときにアイコンを弾ませる
    @State private var checkBounce = 0

    private var rowHeight: CGFloat { appRowHeight(fontScale) }
    private var isNamePlaceholder: Bool { item.name.isEmpty }
    /// 名前を薄くするか。チェック済み（残りを探しやすくする）と必要数0（今回は持っていかない）
    /// まとめて操作中は選択の状態と紛らわしいので薄くしない
    private var isNameDimmed: Bool {
        if isNamePlaceholder { return true }
        guard !isBulkMoveMode else { return false }
        return item.check || item.need == 0
    }
    // 説明文を出すかどうかのフラグを共通にまとめる
    private var isBeginnerMode: Bool { displayMode == .beginner }
    // 行数設定をまとめた補助値
    // アイテム行は「1行目：名称・重量・数量」を基本にし、2行の設定で2行目にタグ、3行の設定で3行目にメモを足す
    // 名前はどの設定でも折り返して全部出す（nil＝制限なし。数量は名前の高さの中央にそろう）
    private var nameLineLimit: Int? { nil }
    /// 1行レイアウトで名前に最低限残す幅（これも取れないほど数量が幅を取るときは2行レイアウトにする）
    private let itemNameMinWidth: CGFloat = 80
    /// 数量ボタンの幅。測った幅と、文字から見積もった幅の大きい方
    /// 測るのは表示のあとなので、最初の表示や桁が増えた直後は測った幅が足りない。見積もりで補い、名前と数量が重ならないようにする
    private var quantityWidth: CGFloat {
        max(measuredQuantityWidth,
            ItemRowQuantityMetrics.estimatedWidth(weight: weightLabelText,
                                                  quantity: quantityLabelText,
                                                  capsulePadding: quantityHorizontalPadding,
                                                  dynamicTypeSize: dynamicTypeSize))
    }
    /// 回り込みレイアウトで数量が取る幅（ボタンの幅＋左の余白）
    private var quantityReservedWidth: CGFloat { quantityWidth + quantityLeadingPadding }
    /// 名前の最終行と数量のあいだの最小の空き
    private let nameQuantityGap: CGFloat = 8
    private var memoLineLimit: Int { 1 }
    private var showTagLine: Bool { rowTextLines.itemShowsTagLine && !item.tags.isEmpty }
    private var showMemo: Bool {
        guard rowTextLines.itemShowsMemoLine else { return false }
        // 初心者で名称・メモとも空のときは、メモ行に説明を出す
        return !item.memo.isEmpty || (isBeginnerMode && item.name.isEmpty)
    }
    private var isExtraSmallRow: Bool { rowTextLines.usesExtraSmallItemRow }
    /// 最小は、上下の余白を1行と極小の中間にする（どちらも1行目だけの表示なので、詰め具合で差を付ける）
    private var isMinimalRow: Bool { rowTextLines == .minimal }
    private var itemRowHeight: CGFloat {
        if isExtraSmallRow { return appExtraSmallRowHeight(fontScale) }
        if isMinimalRow { return appMinimalRowHeight(fontScale) }
        return rowHeight
    }
    // 文字サイズに合わせて上下余白を広げる（極小モードは 0 のまま、最小は1行の半分）
    private var contentVerticalPadding: CGFloat {
        let padding = appItemContentVerticalPadding(fontScale, isExtraSmall: isExtraSmallRow)
        return isMinimalRow ? padding / 2 : padding
    }
    private var checkTopPadding: CGFloat { isExtraSmallRow ? 0 : (isMinimalRow ? 4 : 8) }
    private var checkBottomPadding: CGFloat { isExtraSmallRow ? 0 : (isMinimalRow ? 6 : 12) }
    private var checkTrailingPadding: CGFloat { isExtraSmallRow ? 5 : 8 }
    private var quantityHorizontalPadding: CGFloat { isExtraSmallRow ? 4 : 5 }
    private var quantityVerticalPadding: CGFloat { isExtraSmallRow ? 0 : (isMinimalRow ? 2 : 3) }
    private var quantityLeadingPadding: CGFloat { isExtraSmallRow ? 5 : 8 }
    private var itemIconScale: Image.Scale { .large }
    /// 名前を詰める倍率と字間（字間は文字サイズに対する割合。マイナスで詰める）
    /// ふつう・タグ付きなど：1倍・字間 -5%、最小：0.9倍・字間 -5%、極小：0.8倍・字間 -7.5%
    private var nameCompaction: (scale: CGFloat, tracking: CGFloat)? {
        guard compactsName else { return nil }
        if isExtraSmallRow { return (0.8, -0.075) }
        if isMinimalRow { return (0.9, -0.05) }
        return (1.0, -0.05)
    }
    private var nameFont: Font {
        guard let nameCompaction else { return FONT_NAME }
        // 英数字は幅の狭い字形にする（日本語の字形には効かないので、字間でも詰める）
        return .system(size: nameBaseSize * nameCompaction.scale).width(.condensed)
    }
    /// 字間は全角の文字（日本語など）だけ詰める
    /// 英数字は幅の狭い字形にしてあるので、さらに字間を詰めると文字同士が接して読みにくいため
    private var trackedName: AttributedString {
        var result = AttributedString()
        for character in limitedName {
            var piece = AttributedString(String(character))
            if !character.isASCII {
                piece.tracking = nameTracking
            }
            result.append(piece)
        }
        return result
    }
    private var nameTracking: CGFloat {
        guard let nameCompaction else { return 0 }
        return nameBaseSize * nameCompaction.scale * nameCompaction.tracking
    }
    private var quantityFont: Font { FONT_WEIGHT }
    private var limitedName: String {
        // 行数の制限があるときは、改行数で切ってから標準の末尾トランケートに任せる
        guard let nameLineLimit else { return item.name }
        return item.name.limitedByNewlines(maxLines: nameLineLimit)
    }
    private var limitedMemo: String {
        item.memo.limitedByNewlines(maxLines: memoLineLimit)
    }
    private var detailRowNeeded: Bool {
        // 数量は常に1行目なので、メモ行を出すときだけ必要
        showMemo
    }

    
    init(item: M3Item,
         isBulkMoveMode: Bool = false,
         isBulkMoveSelected: Bool = false,
         onEdit: @escaping (M3Item, CGPoint) -> Void,
         onToggleBulkMoveSelection: @escaping () -> Void = {},
         onDuplicated: @escaping (M3Item) -> Void = { _ in },
         compactsName: Bool = false) {
        self.item = item
        self.isBulkMoveMode = isBulkMoveMode
        self.isBulkMoveSelected = isBulkMoveSelected
        self.onEdit = onEdit
        self.onToggleBulkMoveSelection = onToggleBulkMoveSelection
        self.onDuplicated = onDuplicated
        self.compactsName = compactsName
    }
    private var weightLabelText: String? {
        guard 0 < item.weight else { return nil }
        // 個重量も「重量1,000gからkg表示」の設定に従う（入力は常にg）
        return RowWeightFormatter.weight(item.weight, inKg: weightDisplayInKg)
    }
    private var quantityLabelText: String {
        "\(item.stock.decimalGrouped)/\(item.need.decimalGrouped)"
    }
    private var quantityCapsuleState: QuantityCapsuleState {
        guard 0 < item.need else { return 0 < item.stock ? .just : .over }
        if item.stock < item.need { return .under }
        return .just
    }


    var body: some View {
        HStack(spacing: 0) {
            // グループ縦線（透明スペース）
            Rectangle()
                .fill(.clear)
                .frame(width: 12)
                .padding(.leading, 0)
                .padding(.trailing, 8)

            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    // アイテム・アイコン・チェック
                    Button {
                        if isBulkMoveMode {
                            // まとめて移動中は在庫チェックではなく移動対象の選択に使う
                            onToggleBulkMoveSelection()
                            return
                        }
                        item.check.toggle()
                        if item.check {
                            // チェックを入れたときだけアイコンを軽く弾ませる
                            checkBounce += 1
                            if linkCheckWithStock {
                                // チェックON時だけ在庫を必要数へ寄せる
                                item.stock = item.need
                            }
                        }else{
                            if linkCheckOffWithZero {
                                // チェックOFF時は明示的に在庫を0へ戻す
                                item.stock = 0
                            }
                        }
                    } label: {
                        Image(systemName: itemIconName)
                        .imageScale(itemIconScale)
                        .tint(itemIconTint)
                        .symbolRenderingMode(.hierarchical) // 奥行きや立体感のある見た目になる
                        // アイコンの切り替え（○→✓など）を、形がなめらかに入れ替わる動きにする
                        .contentTransition(.symbolEffect(.replace))
                        .animation(.snappy(duration: 0.25), value: itemIconName)
                        .symbolEffect(.bounce, value: checkBounce)
                    }
                    .buttonStyle(BorderlessButtonStyle())
                    .padding(.top, checkTopPadding)
                    .padding(.bottom, checkBottomPadding)// タップ範囲を広げるため
                    .padding(.leading, 0)
                    .padding(.trailing, checkTrailingPadding)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                        nameIndent = width
                    }

                    // 名前 + 数量バッジ：長い名前は数量の左で折り返して全部出す
                    // 文字サイズが大きく、名前を少しも出せないほど数量が幅を取るときだけ2行レイアウトに切り替える
                    ViewThatFits(in: .horizontal) {
                        // Layout 1: 回り込みレイアウト — 名前は右端まで使って折り返し、数量は名前の最終行の右に重ねる
                        // 名前の最後に数量の幅だけ見えない空きを足し、最終行だけ数量を避けて折り返させる
                        // （最終行に空きが入らなければ、空きごと次の行へ送られ、数量はその行の右に出る）
                        // ZStack は重ねた両方を包む大きさになるので、カプセルが文字より背が高くても行からはみ出ない
                        ZStack(alignment: Alignment(horizontal: .trailing, vertical: .lastTextBaseline)) {
                            itemNameView(reserving: quantityReservedWidth + nameQuantityGap)
                                // 理想幅を小さく見せて、長い名前でも回り込みレイアウトを選ばせる（実際は行の幅いっぱいに出す）
                                .frame(minWidth: 0, idealWidth: itemNameMinWidth + quantityReservedWidth,
                                       maxWidth: .infinity, alignment: .leading)
                            quantityButton()
                                .padding(.leading, quantityLeadingPadding)
                        }

                        // Layout 2: 2行レイアウト — 横幅が足りず1行に収まらないとき
                        // 名前は1行目左寄せ、重量と数量カプセルは2行目右寄せ
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 0) {
                                itemNameView()
                                Spacer(minLength: 0)
                            }
                            HStack(spacing: 0) {
                                Spacer(minLength: 0)
                                quantityButton()
                            }
                        }
                    }
                }

                // 2行目：タグ（1行に収まらない分は右端で切る）
                if showTagLine {
                    // 書き出しは名前の左端にそろえる
                    tagLineView
                        .padding(.leading, nameIndent)
                        .padding(.bottom, 2)
                }

                // 3行目：メモ
                if detailRowNeeded {
                    // 書き出しは名前の左端にそろえる
                    HStack(spacing: 0) {
                        if isBeginnerMode, item.name.isEmpty, item.memo.isEmpty {
                            Text("items.things.smallest.pieces")
                                .font(FONT_MEMO)
                                // 改行で行数を切り、lineLimitで末尾トランケートする
                                .multilineTextAlignment(.leading)
                                .lineLimit(memoLineLimit)
                                .foregroundStyle(.secondary)
                                // 初心者ヘルプ（プレースホルダー説明文）を「大」までで頭打ち
                                .cappedAtLargeFontSize()
                        } else {
                            Text(verbatim: limitedMemo)
                                .font(FONT_MEMO)
                                .multilineTextAlignment(.leading)
                                // 改行を優先して指定行数に収め、超過はlineLimitに任せる
                                .lineLimit(memoLineLimit, reservesSpace: false)
                                .foregroundStyle(COLOR_MEMO)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, nameIndent)
                }

                if DEBUG_SHOW_ORDER_ID {
                    Text("item (\(item.order)) [\(item.id)]")
                }
            }
            .padding(.vertical, contentVerticalPadding)
        }
        .frame(minHeight: itemRowHeight)
        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))// List標準余白を無くす
        .padding(.leading, 0)
        .transition(.move(edge: .top).combined(with: .opacity))
        //.contentShape(Rectangle()) // 全体をタップ可能領域にする
        .background(COLOR_ROW_BACK)
        .background(
            // Row本体に置くとRowサイズが固定化されてしまうため
            GeometryReader { geo in
                Color.clear
                    .onAppear {
                        rowFrame = geo.frame(in: .global)
                    }
                    .onChange(of: geo.frame(in: .global)) { oldFrame, newFrame in
                        rowFrame = newFrame
                    }
            }
        )
        .overlay(alignment: .bottom) {
            COLOR_LIST_SEPARATOR
                .frame(height: LIST_SEPARATOR_THICKNESS)
                .ignoresSafeArea(edges: .horizontal)
                .padding(.leading, 50)
                .padding(.trailing, 30)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) { // 左スワイプ・アクション（フルスワイプ即削除を無効化）
            if !isBulkMoveMode {
                // 選択モード中はスワイプ操作より選択操作を優先する
                // アイテム削除（必ずボタンタップを挟み、誤操作を防ぐ）
                Button {
                    // 消したら名前が読めなくなるので、先に控えておく
                    let name = item.name
                    item.delete()
                    ToastCenter.shared.show(.deleted(name: name, placeholder: "new.item"))
                } label: {
                    Label("delete", systemImage: "trash")
                }
                .tint(.red)
                .disabled(item.parent == nil)
                // アイテム複製
                Button {
                    if let copied = item.duplicate() {
                        onDuplicated(copied)
                        ToastCenter.shared.show(.copied(name: item.name, placeholder: "new.item"))
                    }
                } label: {
                    Label("copy", systemImage: "plus.square.on.square")
                }
                .tint(.blue)
                .disabled(item.parent?.parent?.canAddItems() != true)
            }
        }
    }

}

/// 作り置きした透明な画像（幅 → 画像）
@MainActor private var spacerCache: [Int: UIImage] = [:]

/// 数量ボタンの幅の見積もり（quantityButton の作りに合わせる）
/// 重量：callout の数字＋caption の単位、間 6pt、カプセル：body の数字（スラッシュ前後 1pt ずつ）＋左右の余白、ボタンの左右 4pt ずつ
enum ItemRowQuantityMetrics {
    static func estimatedWidth(weight: String?, quantity: String, capsulePadding: CGFloat,
                               dynamicTypeSize: DynamicTypeSize) -> CGFloat {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(dynamicTypeSize))
        func width(_ text: String, _ style: UIFont.TextStyle) -> CGFloat {
            guard !text.isEmpty else { return 0 }
            let size = UIFont.preferredFont(forTextStyle: style, compatibleWith: traits).pointSize
            let font = UIFont.monospacedDigitSystemFont(ofSize: size, weight: .regular)
            return ceil((text as NSString).size(withAttributes: [.font: font]).width)
        }
        var total = width(quantity, .body) + (quantity.contains("/") ? 2 : 0) + capsulePadding * 2
        if let weight {
            let (number, unit) = RowSlashText.splitUnit(weight)
            total += width(number, .callout) + width(unit, .caption1) + 6
        }
        return total + 8
    }
}

private extension ItemRowView {
    /// 選択モードではオレンジのチェックトグルに差し替える
    var itemIconName: String {
        if isBulkMoveMode {
            return isBulkMoveSelected ? "checkmark.circle.fill" : "circle"
        }
        return item.check ? "checkmark.circle"     // Check ON
            : item.need == 0 ? "circle.dashed"    // Need = 0（今回は持っていかない）
            : item.need <= item.stock ? "circle.circle"
            : "circle"
    }

    /// 通常チェックとまとめて移動選択の色を分ける
    var itemIconTint: Color {
        if isBulkMoveMode {
            return .orange
        }
        return item.need == 0 ? .secondary : .accentColor
    }

    /// タグ行。選択中のタグボタンと同じ色の小さなカプセルを横に並べる
    var tagLineView: some View {
        HStack(spacing: 4) {
            ForEach(item.tags, id: \.self) { tag in
                Text(tag)
                    .font(.caption)
                    .foregroundStyle(COLOR_TAG_TEXT)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(
                        Capsule().fill(COLOR_TAG.opacity(0.16))
                    )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipped()
        // タグのカプセルが大きくなりすぎないよう「大」までで頭打ち
        .cappedAtLargeFontSize()
    }

    /// 名前テキスト（ViewThatFits の両レイアウトで共通利用するため切り出し）
    /// - Parameter reservedWidth: 最終行の末尾に空ける幅（数量を重ねる場所）。0 なら空けない
    func itemNameView(reserving reservedWidth: CGFloat = 0) -> some View {
        let name: Text
        if item.name.isEmpty {
            name = Text("new.item")
        } else if nameTracking == 0 {
            // 字間を詰めないときは、1文字ずつ組み立てずにそのまま出す
            name = Text(verbatim: limitedName)
        } else {
            name = Text(trackedName)
        }
        var label = name
        if 0 < reservedWidth {
            // 空白（ここで改行できる）＋透明な画像。画像は文字と同じく幅を持つので、行末でも必ず折り返しの判定に入る
            // （字間で幅を取る方法は、行末の字間が数えられず数量と重なったため使わない）
            // Text の連結で組む（文字列の式展開で組むと翻訳表を引くので、訳し方しだいで空きの位置が変わってしまう）
            label = name
                + Text(verbatim: " ")
                + Text(Image(uiImage: Self.clearSpacer(width: reservedWidth)))
        }
        return label
        .font(nameFont)
        .multilineTextAlignment(.leading)
        // 制限なしなら全部折り返す。制限ありなら指定行数まで折り返し、それ以上は末尾トランケートに任せる
        .lineLimit(nameLineLimit)
        // 1行レイアウトの中でも縦に伸びて、折り返した行を全部出す
        .fixedSize(horizontal: false, vertical: true)
        .foregroundStyle(isNameDimmed ? .secondary : COLOR_NAME)
        // 見えない空きは読み上げない
        .accessibilityLabel(item.name.isEmpty ? Text("new.item") : Text(verbatim: item.name))
    }

    /// 名前の最終行に空きを作る透明な画像（幅だけを持つ）。幅ごとに作り置きして使い回す
    static func clearSpacer(width: CGFloat) -> UIImage {
        let points = Int(max(1, width.rounded(.up)))
        if let cached = spacerCache[points] { return cached }
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: points, height: 1), format: format)
            .image { _ in }
        spacerCache[points] = image
        return image
    }

    /// 数量カプセルを1か所にまとめる
    @ViewBuilder
    func quantityButton() -> some View {
        Button {
            // 数量カプセルの中心を渡し、吹き出しの先をそこへ向ける（測れていなければ行の中心）
            if let qf = quantityFrame {
                onEdit(item, CGPoint(x: qf.midX, y: qf.midY))
            } else if let rf = rowFrame {
                onEdit(item, CGPoint(x: rf.midX, y: rf.midY))
            }
        } label: {
            HStack(spacing: 6) {
                // 重量はカプセルにせず小さな灰色の文字にし、カプセル＝数量（押せる所）と見分けやすくする
                if let weightLabelText {
                    RowSlashText(text: weightLabelText,
                                 color: COLOR_WEIGHT,
                                 unitFont: .caption)
                        .font(.callout)
                }
                RowCapsule(quantityLabelText,
                           state: quantityCapsuleState,
                           horizontalPadding: quantityHorizontalPadding,
                           verticalPadding: quantityVerticalPadding)
            }
            // 数量表示は折り返さず、収まらない時は親の2段レイアウトへ逃がす
            .fixedSize(horizontal: true, vertical: false)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                quantityFrame = frame
            }
            // カプセル間の隙間も含め、少し広めに数量編集のタップ対象にする
            .padding(.horizontal, 4)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(BorderlessButtonStyle())
        // 数量の幅は、回り込み・下段のどちらで出ていても測る
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
            measuredQuantityWidth = width
        }
        // スクショ撮影用: 数量部分（UIテストでタップして数量パネルを開く）
        .accessibilityIdentifier("itemRow_quantity")
    }
}
