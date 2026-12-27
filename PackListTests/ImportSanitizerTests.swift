//
//  ImportSanitizerTests.swift
//  PackListTests
//
//  Fix 5（PackImporter のサニタイズ層）の動作検証。
//  Sanitizer は private なので、公開 API である PackImporter.insertPack を通じて
//  「壊れた DTO を流し込んだら正しくクランプされたモデルが保存される」ことを確認する。
//

import Testing
import Foundation
import SwiftData
@testable import Packlin

@MainActor
struct ImportSanitizerTests {

    // 同名なら全件を一覧順に返し、IDのあるファイルでは別パックを候補にしない
    @Test("単体パックの上書き候補はIDを優先する")
    func replacementCandidates() {
        let a = M1Pack(id: "A", name: "旅行", order: 1)
        let b = M1Pack(id: "B", name: "旅行", order: 0)
        let other = M1Pack(id: "C", name: "出張", order: 2)
        let packs = [a, other, b]
        let matches = PackImporter.replacementCandidates(for: a.exportRepresentation(), in: packs)
        #expect(matches.map(\.id) == ["B", "A"])
        let saved = a.backupRepresentation()
        let exact = PackImporter.replacementCandidates(for: saved, in: packs)
        #expect(exact.map(\.id) == ["A"])
        #expect(PackImporter.replacementCandidates(for: saved, in: [b]).isEmpty)
    }

    // 旧DBの準備失敗時は、旧ストアを開かずに移行を保留する
    @Test("旧DBを移動できないときはサンプル投入も保留する")
    func migrationWaitsForDocuments() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let fixture = try makeFixture()
        let migration = MigratingFromV2toV3(userDefaults: defaults)
        let result = migration.migrateIfNeeded(modelContainer: fixture.container, documentsReady: false)
        #expect(result == .failed)
        #expect(!result.allowsSampleLoading)
        // 保留中にパックが作られても移行済みと取り違えない
        fixture.context.insert(M1Pack(name: "移行待ち", order: 0))
        try fixture.context.save()
        let retry = migration.migrateIfNeeded(modelContainer: fixture.container, documentsReady: false)
        #expect(retry == .failed)
    }

    // 復元元と端末のどちらに同名があっても、IDなしで上書きしない
    @Test("バックアップの上書き先を復元前に確定する")
    func backupTargets() throws {
        let a = M1Pack(id: "A", name: "旅行", order: 1)
        let b = M1Pack(id: "B", name: "旅行", order: 2)
        let old = a.exportRepresentation()
        let saved = a.backupRepresentation()
        let unique = try #require(PackImporter.backupTargets(for: [old], in: [a]))
        #expect(unique[0]?.id == a.id)
        let ambiguous = try #require(PackImporter.backupTargets(for: [old], in: [a, b]))
        #expect(ambiguous[0] == nil)
        let repeated = try #require(PackImporter.backupTargets(for: [old, old], in: [a]))
        #expect(repeated.count == 2 && repeated.allSatisfy { $0 == nil })
        let exact = try #require(PackImporter.backupTargets(for: [old, saved], in: [b, a]))
        #expect(exact[0] == nil && exact[1]?.id == a.id)
        #expect(PackImporter.backupTargets(for: [saved, saved], in: []) == nil)
    }

    // MARK: - Fixture

    /// container を強参照で保持するための構造体。
    /// ローカル変数で ModelContainer を作って context.mainContext だけ返すと
    /// container がスコープ外で解放され、SwiftData の insert/fetch が trap する。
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

    /// テスト用に最小限のフィールドを持つ DTO を作る
    private func makePackDTO(
        name: String = "Pack",
        memo: String = "",
        createdAt: Date = Date(),
        groups: [PackJsonDTO.Group] = []
    ) -> PackJsonDTO {
        PackJsonDTO(
            productName: PACK_JSON_DTO_PRODUCT_NAME,
            copyright: PACK_JSON_DTO_COPYRIGHT,
            version: PACK_JSON_DTO_VERSION,
            id: nil,
            order: nil,
            name: name,
            memo: memo,
            createdAt: createdAt,
            groups: groups
        )
    }

    private func makeItemDTO(
        name: String = "Item",
        memo: String = "",
        check: Bool = false,
        stock: Int? = 0,
        need: Int = 1,
        weight: Int = 0
    ) -> PackJsonDTO.Group.Item {
        .init(id: nil, order: nil, name: name, memo: memo,
              check: check, stock: stock, need: need, weight: weight)
    }

    private func makeGroupDTO(
        name: String = "Group",
        items: [PackJsonDTO.Group.Item] = []
    ) -> PackJsonDTO.Group {
        .init(id: nil, order: nil, name: name, memo: "", items: items)
    }

    // MARK: - 文字列長クランプ

    @Test("取り込んだアイテム名の改行は空白にする")
    func itemNameLineBreaks() throws {
        let fixture = try makeFixture()
        let source = M1Pack(name: "旅行")
        fixture.context.insert(source)
        let group = M2Group(name: "洗面", order: 0, parent: source)
        fixture.context.insert(group)
        fixture.context.insert(M3Item(name: "歯ブラシ\n予備", order: 0, parent: group))
        let pack = PackImporter.insertPack(from: source.exportRepresentation(), into: fixture.context, order: 1)
        #expect(pack.child.flatMap(\.child).map(\.name) == ["歯ブラシ 予備"])
    }

    @Test("保存済みのアイテム名の改行は一度だけ直す")
    func existingItemNameLineBreaks() throws {
        let fixture = try makeFixture()
        let suite = "ImportSanitizerTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let group = M2Group(name: "洗面", order: 0, parent: nil)
        fixture.context.insert(group)
        let item = M3Item(name: "歯ブラシ\n予備", order: 0, parent: group)
        fixture.context.insert(item)
        M3Item.joinNameLinesIfNeeded(in: fixture.context, defaults: defaults)
        #expect(item.name == "歯ブラシ 予備")
        item.name = "a\nb"
        M3Item.joinNameLinesIfNeeded(in: fixture.context, defaults: defaults)
        #expect(item.name == "a\nb")
    }

    @Test("200文字を超える Pack.name は APP_MAX_NAME_LEN に切り詰められる")
    func packNameIsTruncatedToMaxLength() throws {
        let fx = try makeFixture()
        let longName = String(repeating: "あ", count: 500) // 500文字
        let dto = makePackDTO(name: longName)

        let pack = PackImporter.insertPack(from: dto, into: fx.context, order: 0)
        try fx.context.save()
        #expect(pack.name.count == APP_MAX_NAME_LEN)
    }

    @Test("200文字を超える Pack.memo は APP_MAX_MEMO_LEN に切り詰められる")
    func packMemoIsTruncatedToMaxLength() throws {
        let fx = try makeFixture()
        let longMemo = String(repeating: "x", count: 1000)
        let dto = makePackDTO(memo: longMemo)

        let pack = PackImporter.insertPack(from: dto, into: fx.context, order: 0)
        try fx.context.save()
        #expect(pack.memo.count == APP_MAX_MEMO_LEN)
    }

    @Test("200文字以内の Pack.name はそのまま保持される")
    func shortPackNameIsPreserved() throws {
        let fx = try makeFixture()
        let name = "通常のパック名"
        let dto = makePackDTO(name: name)

        let pack = PackImporter.insertPack(from: dto, into: fx.context, order: 0)
        try fx.context.save()
        #expect(pack.name == name)
    }

    // MARK: - 数値クランプ

    @Test("負の weight は 0 にクランプされる")
    func negativeWeightIsClampedToZero() throws {
        let fx = try makeFixture()
        let item = makeItemDTO(weight: -100)
        let group = makeGroupDTO(items: [item])
        let dto = makePackDTO(groups: [group])

        let pack = PackImporter.insertPack(from: dto, into: fx.context, order: 0)
        try fx.context.save()
        let importedItem = pack.child.first?.child.first
        #expect(importedItem?.weight == 0)
    }

    @Test("APP_MAX_WEIGHT_NUM を超える weight は上限にクランプされる")
    func excessiveWeightIsClampedToMax() throws {
        let fx = try makeFixture()
        let item = makeItemDTO(weight: 99_999_999)
        let group = makeGroupDTO(items: [item])
        let dto = makePackDTO(groups: [group])

        let pack = PackImporter.insertPack(from: dto, into: fx.context, order: 0)
        try fx.context.save()
        let importedItem = pack.child.first?.child.first
        #expect(importedItem?.weight == APP_MAX_WEIGHT_NUM)
    }

    @Test("負の need は 0 にクランプされる")
    func negativeNeedIsClampedToZero() throws {
        let fx = try makeFixture()
        let item = makeItemDTO(need: -5)
        let group = makeGroupDTO(items: [item])
        let dto = makePackDTO(groups: [group])

        let pack = PackImporter.insertPack(from: dto, into: fx.context, order: 0)
        try fx.context.save()
        let importedItem = pack.child.first?.child.first
        #expect(importedItem?.need == 0)
    }

    @Test("APP_MAX_STOCK_NUM を超える stock は上限にクランプされる")
    func excessiveStockIsClampedToMax() throws {
        let fx = try makeFixture()
        let item = makeItemDTO(stock: 99_999)
        let group = makeGroupDTO(items: [item])
        let dto = makePackDTO(groups: [group])

        let pack = PackImporter.insertPack(from: dto, into: fx.context, order: 0)
        try fx.context.save()
        let importedItem = pack.child.first?.child.first
        #expect(importedItem?.stock == APP_MAX_STOCK_NUM)
    }

    // MARK: - 件数を失わない取り込み

    @Test("通常グループ30件とタグ式グループをすべて復元する")
    func tagModeGroupBeyondRegularLimitIsPreserved() throws {
        let fx = try makeFixture()
        // タグ式グループは通常グループの末尾に置く
        var groups = (0..<APP_MAX_PART_ROWS).map { i in
            makeGroupDTO(name: "G\(i)")
        }
        var tagGroup = makeGroupDTO(name: "タグ式グループ")
        tagGroup.isTagModeGroup = true
        groups.append(tagGroup)
        let dto = makePackDTO(groups: groups)

        let pack = PackImporter.insertPack(from: dto, into: fx.context, order: 0)
        try fx.context.save()
        #expect(pack.child.count == APP_MAX_PART_ROWS + 1)
        #expect(pack.regularGroupCount == APP_MAX_PART_ROWS)
        #expect(pack.child.contains { $0.id == pack.tagModeGroupID })
    }

    @Test("既存の3000件超のアイテムも全件復元する")
    func existingItemsBeyondNewLimitArePreserved() throws {
        let fx = try makeFixture()
        // 新しい上限を超える旧データもバックアップから失わない
        let items = (0..<(APP_MAX_PACK_ITEMS + 1)).map { i in
            makeItemDTO(name: "I\(i)")
        }
        let group = makeGroupDTO(items: items)
        let dto = makePackDTO(groups: [group])

        let pack = PackImporter.insertPack(from: dto, into: fx.context, order: 0)
        try fx.context.save()
        let importedGroup = pack.child.first
        #expect(importedGroup?.child.count == APP_MAX_PACK_ITEMS + 1)
        #expect(!pack.canAddItems())
    }

    // MARK: - 新規取り込みの件数上限

    @Test("新規取り込みは通常グループ30件とタグ式グループまで許可する")
    func validateLimitsAllowsRegularGroupLimitWithTagModeGroup() throws {
        var groups = (0..<APP_MAX_PART_ROWS).map { i in
            makeGroupDTO(name: "G\(i)")
        }
        var tagGroup = makeGroupDTO(name: "タグ式グループ")
        tagGroup.isTagModeGroup = true
        groups.append(tagGroup)

        try PackImporter.validateLimits(of: makePackDTO(groups: groups))
    }

    @Test("新規取り込みは通常グループ31件をエラーにする")
    func validateLimitsRejectsTooManyGroups() {
        let groups = (0..<(APP_MAX_PART_ROWS + 1)).map { i in
            makeGroupDTO(name: "G\(i)")
        }
        #expect(throws: PackImportLimitError.tooManyGroups) {
            try PackImporter.validateLimits(of: makePackDTO(groups: groups))
        }
    }

    @Test("新規取り込みはアイテム3000個まで許可し、3001個をエラーにする")
    func validateLimitsChecksItemCountAcrossGroups() throws {
        // アイテム数はグループごとではなくパック全体で数える
        let half = APP_MAX_PACK_ITEMS / 2
        let first = makeGroupDTO(items: (0..<half).map { makeItemDTO(name: "A\($0)") })
        let second = makeGroupDTO(items: (0..<(APP_MAX_PACK_ITEMS - half)).map { makeItemDTO(name: "B\($0)") })
        try PackImporter.validateLimits(of: makePackDTO(groups: [first, second]))

        let extra = makeGroupDTO(items: [makeItemDTO(name: "C")])
        // プレミアムは従来のパック単位の上限を超えても取り込める
        try PackImporter.validateLimits(of: makePackDTO(groups: [first, second, extra]), plan: .plus)
        #expect(throws: PackImportLimitError.tooManyItems) {
            try PackImporter.validateLimits(of: makePackDTO(groups: [first, second, extra]))
        }
    }

    // MARK: - 日付クランプ

    @Test("1990年以前の createdAt は現在時刻にフォールバックされる")
    func ancientCreatedAtFallsBackToNow() throws {
        let fx = try makeFixture()
        // 1970-01-02
        let ancientDate = Date(timeIntervalSince1970: 86400)
        let dto = makePackDTO(createdAt: ancientDate)

        let beforeImport = Date()
        let pack = PackImporter.insertPack(from: dto, into: fx.context, order: 0)
        let afterImport = Date()
        try fx.context.save()

        // フォールバックは現在時刻なので、import 前後の範囲に入る
        #expect(pack.createdAt >= beforeImport)
        #expect(pack.createdAt <= afterImport)
    }

    @Test("1年以上未来の createdAt は現在時刻にフォールバックされる")
    func farFutureCreatedAtFallsBackToNow() throws {
        let fx = try makeFixture()
        // 10年後
        let futureDate = Date().addingTimeInterval(10 * 365 * 24 * 60 * 60)
        let dto = makePackDTO(createdAt: futureDate)

        let beforeImport = Date()
        let pack = PackImporter.insertPack(from: dto, into: fx.context, order: 0)
        let afterImport = Date()
        try fx.context.save()

        #expect(pack.createdAt >= beforeImport)
        #expect(pack.createdAt <= afterImport)
    }

    @Test("妥当な範囲の createdAt はそのまま保持される")
    func validCreatedAtIsPreserved() throws {
        let fx = try makeFixture()
        // 2020-01-01
        let validDate = Date(timeIntervalSince1970: 1_577_836_800)
        let dto = makePackDTO(createdAt: validDate)

        let pack = PackImporter.insertPack(from: dto, into: fx.context, order: 0)
        try fx.context.save()
        #expect(pack.createdAt == validDate)
    }
}
