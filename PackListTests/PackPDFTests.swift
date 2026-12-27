// 印刷用データの分類と、生成したPDFのページ構成を検証する
import Testing
import PDFKit
import SwiftData
@testable import Packlin

@MainActor
struct PackPDFTests {
    private func makeContainer() throws -> ModelContainer {
        try ModelContainer(for: M1Pack.self, M2Group.self, M3Item.self,
                           configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
    }

    @Test("同名グループを区別し、複数タグがあっても各アイテムは1回だけ載せる")
    func sections() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let pack = M1Pack(name: "旅行")
        context.insert(pack)
        let first = M2Group(name: "衣類", order: 0, parent: pack)
        let second = M2Group(name: "衣類", order: 1, parent: pack)
        context.insert(first)
        context.insert(second)
        context.insert(M3Item(name: "靴下", tags: ["冬", "予備"], parent: first))
        context.insert(M3Item(name: "帽子", tags: ["冬"], parent: second))
        context.insert(M3Item(name: "シャツ", order: 1, parent: second))

        let groups = PackPDF(pack: pack, byTag: false).sections
        #expect(groups.map { $0.rows.count } == [1, 2])
        let tags = PackPDF(pack: pack, byTag: true).sections
        #expect(tags.map(\.title) == ["冬", String(localized: "tag.none")])
        #expect(tags.flatMap(\.rows).map(\.name) == ["靴下", "帽子", "シャツ"])
        #expect(tags.first?.rows.first?.tags == ["予備"])
    }

    @Test("個重量を必要数の前に置き、重量が0なら必要数だけを表示する")
    func weightAndQuantity() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let pack = M1Pack(name: "Trip")
        context.insert(pack)
        let group = M2Group(name: "Kit", parent: pack)
        context.insert(group)
        context.insert(M3Item(name: "A", need: 2, weight: 10, parent: group))
        context.insert(M3Item(name: "B", need: 3, weight: 0, order: 1, parent: group))
        let source = PackPDF(pack: pack, byTag: false)
        for count in 1...4 {
            let options = PackPDF.Options(columns: count, weight: true)
            let document = try #require(PDFDocument(data: source.render(options)))
            // PDFの抽出時に入る空白や改行は比較から除く
            let text = try #require(document.string).filter { !$0.isWhitespace }
            #expect(text.contains("10g×2"))
            #expect(text.contains("×3"))
            #expect(!text.contains("0g×3"))
        }
    }

    @Test("A4縦横の1〜4列で左から順に列を使い、すべての明細を出力する")
    func columns() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let pack = M1Pack(name: "Trip", memo: "PackMemo")
        context.insert(pack)
        let group = M2Group(name: "Kit", parent: pack)
        context.insert(group)
        // 4列でも2ページ目に続く件数を用意する
        for index in 0..<120 {
            context.insert(M3Item(name: "Row\(1000 + index)", need: 2, weight: 50, order: index, parent: group))
        }
        let source = PackPDF(pack: pack, byTag: false)
        for landscape in [false, true] {
            for count in 1...4 {
                let options = PackPDF.Options(landscape: landscape, columns: count, weight: true, memo: true)
                let document = try #require(PDFDocument(data: source.render(options)))
                let first = try #require(document.page(at: 0))
                let hits = document.findString("Row", withOptions: [])
                #expect(hits.count == 120)
                // 先頭ページの明細の開始位置から、実際に描画された列数を確認する
                let positions = hits.filter { $0.pages.first === first }.map { Int($0.bounds(for: first).minX.rounded()) }
                #expect(Set(positions).count == count)
                #expect(1 < document.pageCount)
            }
        }
    }

    @Test("A4縦横で改ページし、表示しないメモは出力しない")
    func pagination() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let pack = M1Pack(name: "Trip", memo: "PrivateNote")
        context.insert(pack)
        let group = M2Group(name: "Clothing", parent: pack)
        context.insert(group)
        // 横向きの1ページに収まらない長さのメモを先頭に置く
        let memo = String(repeating: "A\n", count: 80) + "MemoEnd"
        context.insert(M3Item(name: "FirstItem", memo: memo, parent: group))
        for n in 1...40 {
            context.insert(M3Item(name: "Item-\(n)", order: n, parent: group))
        }
        let source = PackPDF(pack: pack, byTag: false)
        for landscape in [false, true] {
            let settings = PackPDF.Options(landscape: landscape, memo: landscape)
            let document = try #require(PDFDocument(data: source.render(settings)))
            #expect(1 < document.pageCount)
            let page = try #require(document.page(at: 0))
            let size = page.bounds(for: .mediaBox).size
            #expect(size.width == (landscape ? 842 : 595))
            #expect(size.height == (landscape ? 595 : 842))
            let text = try #require(document.string)
            #expect(text.contains("PrivateNote") == landscape)
            #expect(text.contains("MemoEnd") == landscape)
            #expect(text.contains("FirstItem"))
            #expect(text.contains("Item-40"))
        }
    }
}
