//
//  PackAddIcon.swift
//  PackList
//
//  パック追加のアイコン（カバンの胴の中に「＋」）
//  ヘッダー右上の「新しいパックを追加する」と、パック一覧の「末尾に追加」で共通に使う
//
//  「＋」は鞄の大きさに合わせた相対の大きさにし、文字サイズの設定にも追従させる
//  胴の約半分の大きさで、線の太さを鞄に近づけ、取っ手を除いた胴の中心に置く
//

import SwiftUI

struct PackAddIcon: View {
    /// 本文（.body）の大きさ。文字サイズの設定に合わせて拡大縮小する
    @ScaledMetric(relativeTo: .body) private var baseSize: CGFloat = 17

    /// 「＋」の大きさ（鞄の大きさに対する割合）
    private let plusRatio: CGFloat = 12.0 / 22.0
    /// 「＋」を下へずらす量（鞄の大きさに対する割合）。取っ手の分だけ下げて、胴の中心に置く
    private let plusOffsetRatio: CGFloat = 10.0 / 88.0

    var body: some View {
        Image(systemName: "case")
            .font(.body)
            .imageScale(.large)
            .symbolRenderingMode(.hierarchical)
            .overlay {
                Image(systemName: "plus")
                    .font(.system(size: baseSize * plusRatio, weight: .medium))
                    .offset(y: baseSize * plusOffsetRatio)
            }
            .foregroundStyle(COLOR_ADD_ACTION)
    }
}
