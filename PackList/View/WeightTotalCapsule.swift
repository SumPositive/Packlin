//
//  WeightTotalCapsule.swift
//  PackList
//
//  合計重量のカプセル。パック行の重量カプセルと同じ表記・色の決まりで表示する
//  （必要重量の表示設定・kg 表示設定に従い、全て充足なら青）
//

import SwiftUI

struct WeightTotalCapsule: View {
    let stockWeight: Int
    let needWeight: Int
    /// 全アイテムが充足しているか（青く表示する）
    let isSufficient: Bool

    @AppStorage(AppStorageKey.showNeedWeight) private var showNeedWeight: Bool = DEF_showNeedWeight
    @AppStorage(AppStorageKey.weightDisplayInKg) private var weightDisplayInKg: Bool = DEF_weightDisplayInKg

    private var label: RowWeightLabel? {
        RowWeightFormatter.label(stock: stockWeight,
                                 need: needWeight,
                                 showNeed: showNeedWeight,
                                 inKg: weightDisplayInKg)
    }

    private var state: QuantityCapsuleState { isSufficient ? .just : .over }

    var body: some View {
        if let label {
            RowCapsule(label, state: state)
        }
    }
}
