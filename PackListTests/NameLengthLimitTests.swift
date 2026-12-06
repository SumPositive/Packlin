//
//  NameLengthLimitTests.swift
//  PackListTests
//
//  名前の入力上限（APP_MAX_NAME_INPUT_LEN）の切り方の検証
//  上限を超える分は、文字が増えたときだけ切る。上限より長い既存の名前は、触っただけでは切らない
//

import Testing
@testable import Packlin

struct NameLengthLimitTests {

    private let max = 5

    @Test("上限以内はそのまま")
    func withinLimit() {
        #expect(PacklinMemoEditor.limited("あいうえ", previous: "あいう", maxLength: max) == "あいうえ")
        #expect(PacklinMemoEditor.limited("あいうえお", previous: "あいうえ", maxLength: max) == "あいうえお")
    }

    @Test("上限を超えて増えたら上限で切る（貼り付けなど）")
    func growsOverLimit() {
        #expect(PacklinMemoEditor.limited("あいうえおかき", previous: "あい", maxLength: max) == "あいうえお")
    }

    @Test("上限より長い既存の名前は、消して短くしても切らない")
    func longExistingShrinks() {
        #expect(PacklinMemoEditor.limited("あいうえおかき", previous: "あいうえおかきく", maxLength: max) == "あいうえおかき")
    }

    @Test("上限より長い既存の名前に足そうとしたら、足す前のまま")
    func longExistingGrows() {
        #expect(PacklinMemoEditor.limited("あいうえおかきく", previous: "あいうえおかき", maxLength: max) == "あいうえおかき")
    }

    @Test("上限なしなら切らない")
    func noLimit() {
        #expect(PacklinMemoEditor.limited("あいうえおかき", previous: "", maxLength: nil) == "あいうえおかき")
    }

    @Test("入力の上限は取り込みの上限より小さい（既存・取り込みの名前を切らないため）")
    func inputLimitBelowImportLimit() {
        #expect(APP_MAX_NAME_INPUT_LEN == 50)
        #expect(APP_MAX_NAME_INPUT_LEN <= APP_MAX_NAME_LEN)
    }
}
