// SwiftDataから印刷に必要な値だけを取り出し、元のパックを変更せずに出力する
import UIKit

struct PackPDF: Sendable {
    struct Options: Equatable, Sendable {
        var landscape = false
        // 既存の1列表示を初期値にする
        var columns = 1
        var quantity = true
        var weight = false
        var memo = false
        var checked = false
        var byTag = false
    }

    struct Row: Sendable {
        let name: String
        let memo: String
        let tags: [String]
        let need: Int
        let weight: Int
        let checked: Bool
    }

    struct Section: Sendable {
        let title: String
        var rows: [Row]
    }

    let title: String
    let memo: String
    let sections: [Section]

    @MainActor
    init(pack: M1Pack, byTag: Bool) {
        title = pack.name.isEmpty ? String(localized: "new.pack") : pack.name
        memo = pack.memo
        var result: [Section] = []
        var indices: [String: Int] = [:]
        for item in pack.itemsInManualOrder {
            guard let group = item.parent else { continue }
            // 先頭のタグで一度だけ掲載し、残りのタグは名称の下に添える
            let key = byTag ? (item.tags.first ?? "") : group.id
            if indices[key] == nil {
                let heading = byTag ? (item.tags.first ?? String(localized: "tag.none"))
                    : (group.name.isEmpty ? String(localized: "new.group") : group.name)
                indices[key] = result.count
                result.append(Section(title: heading, rows: []))
            }
            guard let index = indices[key] else { continue }
            result[index].rows.append(Row(name: item.name.isEmpty ? String(localized: "new.item") : item.name,
                                          memo: item.memo, tags: byTag ? Array(item.tags.dropFirst()) : [],
                                          need: item.need, weight: item.weight, checked: item.check))
        }
        sections = result
    }

    // A4の寸法をポイントに換算し、プレビュー・共有・印刷に同じデータを使う
    func render(_ options: Options) -> Data {
        let size = options.landscape ? CGSize(width: 842, height: 595) : CGSize(width: 595, height: 842)
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextTitle as String: title, kCGPDFContextCreator as String: "Packlin"]
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: size), format: format)
        return renderer.pdfData { context in
            let page = ChecklistPage(context: context, size: size, options: options, title: title)
            page.begin()
            if options.memo && !memo.isEmpty { page.drawMemo(memo) }
            for section in sections {
                if Task.isCancelled { return }
                page.draw(section)
            }
        }
    }
}

// 印刷には画面のダークモードに左右されない白地と濃い文字を使う
private final class ChecklistPage {
    private let context: UIGraphicsPDFRendererContext
    private let size: CGSize
    private let options: PackPDF.Options
    private let title: String
    private let margin: CGFloat = 36
    private let ink = UIColor(white: 0.12, alpha: 1)
    private let muted = UIColor(white: 0.32, alpha: 1)
    private let accent = UIColor(red: 0.04, green: 0.32, blue: 0.34, alpha: 1)
    private var number = 0
    private var y: CGFloat = 0
    // タイトルとパックメモは紙面全幅、明細は左から右へ段組みする
    private let gap: CGFloat = 14
    private var column = 0
    private var columnTop: CGFloat = 62
    private var count: Int { min(4, max(1, options.columns)) }
    private var pageWidth: CGFloat { size.width - 2 * margin }
    private var width: CGFloat { (pageWidth + gap) / CGFloat(count) - gap }
    private var left: CGFloat { margin + CGFloat(column) * (width + gap) }
    private var bottom: CGFloat { size.height - 52 }
    private var nameWidth: CGFloat {
        if 1 < count { return width - 26 }
        return width - 30 - (options.quantity ? 90 : 0) - (options.weight ? 120 : 0)
    }

    init(context: UIGraphicsPDFRendererContext, size: CGSize, options: PackPDF.Options, title: String) {
        self.context = context
        self.size = size
        self.options = options
        self.title = title
    }

    // 見出しと数値は指定した欄の中だけに描画する
    private func label(_ text: String, x: CGFloat, top: CGFloat, width: CGFloat,
                       font: UIFont, color: UIColor, right: Bool = false) {
        let style = NSMutableParagraphStyle()
        style.alignment = right ? .right : .left
        style.lineBreakMode = .byTruncatingTail
        let line = text.components(separatedBy: .newlines).joined(separator: " ")
        (line as NSString).draw(in: CGRect(x: x, y: top, width: width, height: ceil(font.lineHeight) + 2),
                                withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
    }

    private func line(at top: CGFloat, fullWidth: Bool = false) {
        UIColor(white: 0.78, alpha: 1).setFill()
        UIRectFill(CGRect(x: fullWidth ? margin : left, y: top, width: fullWidth ? pageWidth : width, height: 0.6))
    }

    func begin() {
        context.beginPage()
        number += 1
        column = 0
        columnTop = 62
        label(title, x: margin, top: 30, width: pageWidth, font: .boldSystemFont(ofSize: 18), color: ink)
        line(at: bottom + 5, fullWidth: true)
        label("Packlin", x: margin, top: bottom + 13, width: 100, font: .boldSystemFont(ofSize: 10), color: accent)
        label(String(number), x: margin, top: bottom + 13, width: pageWidth,
              font: .systemFont(ofSize: 10), color: muted, right: true)
        y = columnTop
    }

    // 最後の列を使い切ったときだけ改ページする
    private func advanceColumn() {
        if column + 1 < count {
            column += 1
            y = columnTop
        } else {
            begin()
        }
    }

    // 全列で「個重量 ×必要数」の順にそろえ、重量が0なら単位も省く
    private func formattedValues(for row: PackPDF.Row) -> NSAttributedString {
        let size: CGFloat = count == 1 ? 11 : 10
        let weight = options.weight && 0 < row.weight ? "\(row.weight)g" : ""
        let quantity = options.quantity ? "×\(row.need)" : ""
        let value = [weight, quantity].filter { !$0.isEmpty }.joined(separator: "\u{00A0}")
        let font = UIFont.monospacedDigitSystemFont(ofSize: size, weight: .medium)
        let result = NSMutableAttributedString(attributedString: textBlock(value, font: font, color: count == 1 ? ink : accent))
        // 2個以上は文字サイズを変えず、数字だけを太字にする
        if options.quantity && 2 <= row.need {
            let length = String(row.need).utf16.count
            let range = NSRange(location: result.length - length, length: length)
            result.addAttribute(.font, value: UIFont.monospacedDigitSystemFont(ofSize: size, weight: .bold), range: range)
        }
        return result
    }

    private func heading(_ text: String) {
        UIColor(white: 0.93, alpha: 1).setFill()
        UIRectFill(CGRect(x: left, y: y, width: width, height: 25))
        label(text, x: left + 6, top: y + 5, width: count == 1 ? nameWidth + 18 : width - 12,
              font: .boldSystemFont(ofSize: count == 1 ? 12 : 11), color: accent)
        if count == 1 {
            // 1列では個重量と必要数をまとめて右寄せする
            var titles: [String] = []
            if options.weight { titles.append(String(localized: "weight.per.item")) }
            if options.quantity { titles.append(String(localized: "needed")) }
            if !titles.isEmpty {
                label(titles.joined(separator: " × "), x: left + 30 + nameWidth, top: y + 6,
                      width: width - nameWidth - 38, font: .systemFont(ofSize: 10), color: accent, right: true)
            }
        }
        y += 25
    }

    // 名前とメモは同じ属性で高さを測って折り返す
    private func textBlock(_ value: String, font: UIFont, color: UIColor) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        // 段組みでは名称の後ろの数量や重量をなるべく分割しない
        style.lineBreakMode = 1 < count ? .byWordWrapping : .byCharWrapping
        return NSAttributedString(string: value, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
    }

    private func height(_ text: NSAttributedString, width: CGFloat) -> CGFloat {
        ceil(text.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                               options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height)
    }

    func drawMemo(_ memo: String) {
        let text = textBlock(memo, font: .systemFont(ofSize: 11), color: muted)
        drawText(text, width: pageWidth, section: nil)
        y += 10
        // 全列をメモの下から始め、見出しと最初の行が入らない場合は次ページへ送る
        columnTop = y
        if bottom < columnTop + 60 { begin() }
    }

    // 改行の多いメモが1ページを超える場合も文字の途中で切らない
    private func drawText(_ text: NSAttributedString, width: CGFloat, section: String?) {
        var remaining = text
        while 0 < remaining.length {
            let space = bottom - y - 7
            var part = remaining
            if space < height(remaining, width: width) {
                let characters = Array(remaining.string)
                var low = 0
                var high = characters.count
                while low < high {
                    let mid = (low + high + 1) / 2
                    let prefix = NSRange(location: 0, length: String(characters.prefix(mid)).utf16.count)
                    if height(remaining.attributedSubstring(from: prefix), width: width) <= space {
                        low = mid
                    } else {
                        high = mid - 1
                    }
                }
                let length = String(characters.prefix(max(1, low))).utf16.count
                part = remaining.attributedSubstring(from: NSRange(location: 0, length: length))
            }
            let h = height(part, width: width)
            // 長い明細が次の列に続く場合も新しい列の左端を使う
            let x = section == nil ? margin : left + (count == 1 ? 25 : 22)
            part.draw(with: CGRect(x: x, y: y, width: width, height: h),
                      options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
            y += h
            if part.length == remaining.length { break }
            remaining = remaining.attributedSubstring(from: NSRange(location: part.length, length: remaining.length - part.length))
            if let section {
                advanceColumn()
                heading(section)
            } else {
                begin()
            }
            y += 6
        }
    }

    func draw(_ section: PackPDF.Section) {
        var needsHeading = true
        for row in section.rows {
            if Task.isCancelled { return }
            let text = NSMutableAttributedString(attributedString: textBlock(row.name, font: .systemFont(ofSize: count == 1 ? 12 : 10.5), color: ink))
            // 複数列では数値を名称の後ろに添え、固定幅の数値欄で名前が狭くなるのを防ぐ
            let values = formattedValues(for: row)
            if 1 < count && 0 < values.length {
                text.append(textBlock("  ", font: .systemFont(ofSize: 10), color: accent))
                text.append(values)
            }
            var details = row.tags.map { "#" + $0 }.joined(separator: "  ")
            if options.memo && !row.memo.isEmpty {
                if !details.isEmpty { details += "\n" }
                details += row.memo
            }
            if !details.isEmpty {
                text.append(textBlock("\n" + details, font: .systemFont(ofSize: 10), color: muted))
            }
            // 通常の行は丸ごと次の列へ送り、分類見出しも再掲する
            let required = height(text, width: nameWidth) + 13 + (needsHeading ? 25 : 0)
            if bottom < y + required && columnTop < y {
                advanceColumn()
                needsHeading = true
            }
            if needsHeading { heading(section.title); needsHeading = false }
            let box = CGRect(x: left + (count == 1 ? 6 : 4), y: y + 7, width: 12, height: 12)
            muted.setStroke()
            UIBezierPath(roundedRect: box, cornerRadius: 2).stroke()
            if options.checked && row.checked {
                let mark = UIBezierPath()
                mark.move(to: CGPoint(x: box.minX + 2, y: box.midY))
                mark.addLine(to: CGPoint(x: box.midX - 1, y: box.maxY - 3))
                mark.addLine(to: CGPoint(x: box.maxX - 2, y: box.minY + 3))
                mark.lineWidth = 1.6
                mark.stroke()
            }
            if count == 1 && 0 < values.length {
                // 太字の数字もチェック欄の中央に合わせる
                let size = values.size()
                values.draw(at: CGPoint(x: left + width - 8 - size.width, y: box.midY - size.height / 2))
            }
            y += 6
            drawText(text, width: nameWidth, section: section.title)
            y += 7
            line(at: y)
        }
        y += 9
    }
}
