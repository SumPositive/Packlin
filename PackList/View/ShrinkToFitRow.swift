//
//  ShrinkToFitRow.swift
//  PackList
//
//  横一列に並べたボタンなどを、全部同じ文字サイズのまま1行に収める
//  今の文字サイズで収まらなければ、一段ずつ全体の文字サイズを下げて、収まる大きさを選ぶ
//  （minimumScaleFactor だとボタンごとに縮み方が変わり、文字の大きさがそろわないため）
//
//  中の文字は .fixedSize で縮めない・省略しない形にしておくこと
//

import SwiftUI

struct ShrinkToFitRow<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// ここより小さくはしない
    var minimumSize: DynamicTypeSize = .xSmall
    @ViewBuilder let content: () -> Content

    var body: some View {
        ViewThatFits(in: .horizontal) {
            ForEach(candidateSizes, id: \.self) { size in
                content()
                    .dynamicTypeSize(size)
            }
        }
    }

    /// 今の文字サイズから小さい方へ順に並べた候補
    private var candidateSizes: [DynamicTypeSize] {
        let sizes = DynamicTypeSize.allCases
            .filter { minimumSize <= $0 && $0 <= dynamicTypeSize }
            .sorted(by: >)
        return sizes.isEmpty ? [dynamicTypeSize] : sizes
    }
}
