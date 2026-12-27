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

    @Test("途中に貼り付けたら、貼った文字の側を切り、元の名前の後ろは残す")
    func pasteInMiddleKeepsTail() {
        // 「あい|うえ」の間に XYZ を貼る → 入るのは1文字分だけ
        #expect(PacklinMemoEditor.limited("あいXYZうえ", previous: "あいうえ", maxLength: max) == "あいXうえ")
    }

    @Test("上限ちょうどの名前に打ち足しても、元のまま")
    func typeAtLimitIsRejected() {
        #expect(PacklinMemoEditor.limited("あいうえおか", previous: "あいうえお", maxLength: max) == "あいうえお")
        #expect(PacklinMemoEditor.limited("あいかうえお", previous: "あいうえお", maxLength: max) == "あいうえお")
    }

    @Test("選んで置き換えたときは、置き換えた分だけ入る")
    func replaceSelection() {
        // 「うえ」を選んで XYZ に置き換え → 残り3文字＋2文字分まで
        #expect(PacklinMemoEditor.limited("あいXYZお", previous: "あいうえお", maxLength: max) == "あいXYお")
    }

    @Test("同じ文字が続くところへ足しても、元の文字は消えない")
    func repeatedCharacters() {
        #expect(PacklinMemoEditor.limited("ああああああ", previous: "あああああ", maxLength: max) == "あああああ")
    }

    @Test("候補などから入れる名前は、1行にして50文字まで")
    func asNameInput() {
        let long = String(repeating: "あ", count: 80)
        #expect(long.asNameInput.count == APP_MAX_NAME_INPUT_LEN)
        #expect("充電器\n 予備 \n\nケーブル".asNameInput == "充電器 予備 ケーブル")
        #expect("テント ".asNameInput == "テント ")
    }

    @Test("上限より長い既存の名前は、消して短くしても切らない")
    func longExistingShrinks() {
        #expect(PacklinMemoEditor.limited("あいうえおかき", previous: "あいうえおかきく", maxLength: max) == "あいうえおかき")
    }

    @Test("上限より長い既存の名前に足そうとしたら、足す前のまま")
    func longExistingGrows() {
        #expect(PacklinMemoEditor.limited("あいうえおかきく", previous: "あいうえおかき", maxLength: max) == "あいうえおかき")
    }

    @Test("もともと改行のある名前に文字を足しても、改行キーとはみなさない")
    func typedReturn() {
        #expect(PacklinMemoEditor.isTypedReturn("歯ブラシ\n", previous: "歯ブラシ"))
        #expect(PacklinMemoEditor.isTypedReturn("歯ブラシ\n予備\n", previous: "歯ブラシ\n予備"))
        #expect(!PacklinMemoEditor.isTypedReturn("歯ブラシ\n予備a", previous: "歯ブラシ\n予備"))
        #expect(!PacklinMemoEditor.isTypedReturn("歯ブラシ\n予備", previous: "歯ブラシ"))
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
