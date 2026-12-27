//
//  StockFillTests.swift
//  PackListTests
//
//  数量の吹き出しの「充足」「不足」ボタンで使う、用意数の操作の検証
//  - 充足：足りないときだけ必要数にそろえる（多いときは減らさない・上限を超えない・チェックは付けない）
//  - 不足：用意数を0にする
//  - どちらのボタンを出すか（isStockFilled）
//

import Testing
import Foundation
import SwiftData
@testable import Packlin

@MainActor
struct StockFillTests {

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

    /// 保存先に入れたアイテムを作る
    private func makeItem(_ fixture: Fixture, stock: Int, need: Int, check: Bool = false) -> M3Item {
        let item = M3Item(name: "item", check: check, stock: stock, need: need)
        fixture.context.insert(item)
        return item
    }

    // MARK: - どちらのボタンを出すか

    @Test("足りないときは「充足」、届いていれば「不足」")
    func filledState() throws {
        let fixture = try makeFixture()
        #expect(makeItem(fixture, stock: 2, need: 3).isStockFilled == false)
        #expect(makeItem(fixture, stock: 3, need: 3).isStockFilled == true)
        #expect(makeItem(fixture, stock: 5, need: 3).isStockFilled == true)
        // 必要数0は届いている扱い（「不足」で0に戻せる）
        #expect(makeItem(fixture, stock: 0, need: 0).isStockFilled == true)
    }

    // MARK: - 充足

    @Test("充足：必要数にそろえ、チェックは付けない")
    func fillSetsStockToNeed() throws {
        let fixture = try makeFixture()
        let item = makeItem(fixture, stock: 1, need: 5)
        item.fillStockToNeed()
        #expect(item.stock == 5)
        #expect(item.check == false)
        #expect(item.isStockFilled)
    }

    @Test("充足：多いときは減らさない")
    func fillDoesNotReduce() throws {
        let fixture = try makeFixture()
        let item = makeItem(fixture, stock: 4, need: 2)
        item.fillStockToNeed()
        #expect(item.stock == 4)
    }

    @Test("充足：上限を超えない")
    func fillIsCapped() throws {
        let fixture = try makeFixture()
        let item = makeItem(fixture, stock: 0, need: APP_MAX_STOCK_NUM + 10)
        item.fillStockToNeed()
        #expect(item.stock == APP_MAX_STOCK_NUM)
    }

    // MARK: - 不足

    @Test("不足：用意数を0にし、ボタンは「充足」に戻る")
    func clearSetsStockToZero() throws {
        let fixture = try makeFixture()
        let item = makeItem(fixture, stock: 3, need: 3)
        item.clearStock()
        #expect(item.stock == 0)
        #expect(item.isStockFilled == false)
    }

    @Test("不足：チェック済みでもチェックを外す")
    func clearUnchecks() throws {
        let fixture = try makeFixture()
        let item = makeItem(fixture, stock: 3, need: 3, check: true)
        item.clearStock()
        #expect(item.stock == 0)
        #expect(item.check == false)
    }

    // MARK: - 絞り込み（全部 → 未チェックだけ → 不足だけ）

    @Test("絞り込みは 全部 → 未チェックだけ → 不足だけ → 全部 と回る")
    func filterCycles() {
        #expect(RemainingFilter.all.next == .unchecked)
        #expect(RemainingFilter.unchecked.next == .short)
        #expect(RemainingFilter.short.next == .all)
    }

    @Test("不足だけ：未チェックで用意数が足りないものだけ")
    func shortFilterMatches() throws {
        let fixture = try makeFixture()
        let short = makeItem(fixture, stock: 1, need: 3)
        let filled = makeItem(fixture, stock: 3, need: 3)
        let checkedShort = makeItem(fixture, stock: 0, need: 3, check: true)
        #expect(RemainingFilter.short.matches(short))
        #expect(!RemainingFilter.short.matches(filled))
        #expect(!RemainingFilter.short.matches(checkedShort))
        // 未チェックだけなら、充足していても出す
        #expect(RemainingFilter.unchecked.matches(filled))
        #expect(!RemainingFilter.unchecked.matches(checkedShort))
    }
}
