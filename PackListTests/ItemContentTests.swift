//
//  ItemContentTests.swift
//  PackListTests
//
//  続けて追加で作ったアイテムを、空欄のまま終えたときに消してよいかの判定（M3ItemContent）の検証
//  作ったときの中身から何か1つでも変えていたら「編集した」とみなして残す
//

import Testing
import Foundation
import SwiftData
@testable import Packlin

@MainActor
struct ItemContentTests {

    /// container を強参照で保持する（スコープ外で解放されると SwiftData が trap するため）
    private struct Fixture {
        let container: ModelContainer
        let context: ModelContext
    }

    private func makeFixture() throws -> Fixture {
        let configuration = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(
            for: M1Pack.self, M2Group.self, M3Item.self,
            configurations: configuration
        )
        return Fixture(container: container, context: container.mainContext)
    }

    /// 続けて追加と同じく、直前のタグを引き継いだ空のアイテムを作る
    private func makeAddedItem(_ fixture: Fixture) -> M3Item {
        let item = M3Item(name: "", tags: ["衣類"])
        fixture.context.insert(item)
        return item
    }

    @Test("何も変えていなければ、作ったときと同じ（消してよい）")
    func untouchedIsSame() throws {
        let fixture = try makeFixture()
        let item = makeAddedItem(fixture)
        let initial = M3ItemContent(item)
        #expect(M3ItemContent(item) == initial)
    }

    @Test("必要数を変えたら残す")
    func needChanged() throws {
        let fixture = try makeFixture()
        let item = makeAddedItem(fixture)
        let initial = M3ItemContent(item)
        item.need = 2
        #expect(M3ItemContent(item) != initial)
    }

    @Test("タグを外したら残す（引き継いだタグも作ったときの値と比べる）")
    func tagRemoved() throws {
        let fixture = try makeFixture()
        let item = makeAddedItem(fixture)
        let initial = M3ItemContent(item)
        item.tags = []
        #expect(M3ItemContent(item) != initial)
    }

    @Test("タグを足したら残す")
    func tagAdded() throws {
        let fixture = try makeFixture()
        let item = makeAddedItem(fixture)
        let initial = M3ItemContent(item)
        item.tags.append("洗面")
        #expect(M3ItemContent(item) != initial)
    }

    @Test("メモ・個重量・用意数・チェックを変えたら残す")
    func otherFieldsChanged() throws {
        let fixture = try makeFixture()
        let edits: [(M3Item) -> Void] = [
            { $0.memo = "予備" },
            { $0.weight = 120 },
            { $0.stock = 1 },
            { $0.check = true },
        ]
        for edit in edits {
            let item = makeAddedItem(fixture)
            let initial = M3ItemContent(item)
            edit(item)
            #expect(M3ItemContent(item) != initial)
        }
    }

    // MARK: - 名前の候補のタグ（sanitizedTags で上限を守る）

    @Test("タグが上限まであるアイテムに候補のタグを足しても、上限を超えない")
    func suggestionTagsRespectLimit() {
        let full = (1...APP_MAX_ITEM_TAGS).map { "tag\($0)" }
        let merged = M3Item.sanitizedTags(full + ["候補"])
        #expect(merged.count == APP_MAX_ITEM_TAGS)
        #expect(merged == full)
    }

    @Test("候補のタグがすでにあれば、重ねて足さない")
    func suggestionTagsNoDuplicate() {
        let merged = M3Item.sanitizedTags(["衣類"] + ["衣類", "洗面"])
        #expect(merged == ["衣類", "洗面"])
    }
}
