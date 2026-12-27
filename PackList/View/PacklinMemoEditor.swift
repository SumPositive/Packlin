import SwiftUI

struct PacklinMemoEditor: View {
    let placeholder: LocalizedStringKey?
    @Binding var text: String
    @Binding var isFocused: Bool
    var minHeight: CGFloat = 36
    var maxLength: Int?
    var backgroundColor: Color?
    var cornerRadius: CGFloat = EditStyle.cornerRadius
    /// 改行を入れずに、この処理を呼ぶ（名前の欄で「改行で次のアイテムへ」に使う）。nil なら普通に改行する
    var onReturn: (() -> Void)? = nil
    /// 値を増やすと、入力中に戻す（候補のボタンを押してもキーボードを閉じずに入力を続けるため）
    var refocusRequest: Int = 0

    @FocusState private var editorIsFocused: Bool
    /// 入力欄に出している文字。nil のあいだは text をそのまま出す
    /// 入力欄はこの下書きにつなぎ、打った文字だけを直して text へ渡す
    /// （text が外から替わったとき＝「前へ／次へ」で編集するアイテムが替わったときは、入力とみなさない）
    /// 上限で弾いたときも下書きを直すので、入力欄に弾いた文字が残らない
    @State private var draft: String?

    var body: some View {
        ZStack(alignment: .topLeading) {
            Text(text.isEmpty ? " " : text)
                .font(FONT_EDIT)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 8)
                .padding(.horizontal, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .opacity(0)
                .allowsHitTesting(false)

            if text.isEmpty, let placeholder {
                Text(placeholder)
                    .font(FONT_EDIT)
                    .foregroundStyle(Color(.placeholderText))
                    .padding(.top, 8)
                    .padding(.leading, 5)
                    .allowsHitTesting(false)
            }

            // 入力は下書きを通す（打った文字だけに改行の扱いと文字数の上限をかける）
            TextEditor(text: editorText)
                .font(FONT_EDIT)
                .focused($editorIsFocused)
                .scrollDisabled(true)
                .frame(minHeight: minHeight)
                .scrollContentBackground(.hidden)
                .background(Color.clear)
                .autocorrectionDisabled()
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 8)
        .background(editorBackground)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        // 入力中の欄だけ青い枠で囲み、どこを入力しているかを分かるようにする
        // 背景を持たないとき（外側のカードに載せるとき）は、外側のカードが枠を描く
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Color.accentColor,
                              lineWidth: editorIsFocused && backgroundColor != nil ? EditStyle.focusBorderWidth : 0)
                .allowsHitTesting(false)
        )
        .animation(.easeOut(duration: 0.15), value: editorIsFocused)
        .onAppear {
            editorIsFocused = isFocused
            refocusEditorIfNeeded()
        }
        .onChange(of: editorIsFocused) { _, newValue in
            isFocused = newValue
            if !newValue {
                normalizeText()
            }
        }
        .onChange(of: refocusRequest) { _, _ in
            isFocused = true
            editorIsFocused = true
            refocusEditorIfNeeded()
        }
        .onChange(of: isFocused) { _, newValue in
            editorIsFocused = newValue
            if newValue {
                refocusEditorIfNeeded()
            }
            if !newValue {
                normalizeText()
            }
        }
        .onChange(of: text) { _, newValue in
            // 外から text が替わった（編集するアイテムの切り替え・候補の適用・空白の整理など）ら、下書きを捨てて text を出す
            if let draft, draft != newValue {
                self.draft = nil
            }
        }
    }

    /// 入力欄につなぐ文字。読むときは下書き（なければ text）、書くとき（＝ユーザーが打った・貼り付けた・消した）だけ手を入れる
    /// onChange(of: text) で直すと、詳細の「前へ／次へ」で編集するアイテムが替わったときの名前まで
    /// 入力とみなして切ってしまうため、入力欄から来た変更だけをここで扱う
    private var editorText: Binding<String> {
        Binding(get: { draft ?? text }, set: { applyInput($0) })
    }

    private func applyInput(_ newValue: String) {
        let oldValue = text
        var result = newValue
        var typedReturn = false
        // 改行の代わりに onReturn を呼ぶ。貼り付けた改行は空白にする
        if onReturn != nil, newValue.contains(where: \.isNewline) {
            // 改行キーを押した（改行1文字だけ増えた）ときだけ呼ぶ。貼り付けでは呼ばない
            typedReturn = Self.isTypedReturn(newValue, previous: oldValue)
            result = newValue.joinedIntoSingleLine
        }
        result = limitedText(result, previous: oldValue)
        // いったん入力欄の文字を受け取り、直した結果が違えば入れ直す
        // （直した結果が元の text と同じでも、下書きが変わるので入力欄の表示が直る）
        draft = newValue
        if result != newValue {
            DispatchQueue.main.async { draft = result }
        }
        if result != text {
            text = result
        }
        // 文字の更新が済んでから呼ぶ（呼んだ先で編集するアイテムが替わるため）
        if typedReturn, let onReturn {
            DispatchQueue.main.async { onReturn() }
        }
    }

    @ViewBuilder
    private var editorBackground: some View {
        if let backgroundColor {
            backgroundColor
        } else {
            Color.clear
        }
    }

    private func refocusEditorIfNeeded() {
        guard isFocused else { return }

        // シート表示や画面遷移ではTextEditorの準備が遅れるため、短時間で数回フォーカスを当て直す
        for delay in [0.05, 0.18, 0.35] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                if isFocused {
                    editorIsFocused = true
                }
            }
        }
    }

    /// 改行キーを押した（増えた1文字が改行）か。もともと名前に入っていた改行は数えない
    static func isTypedReturn(_ newValue: String, previous oldValue: String) -> Bool {
        newValue.count == oldValue.count + 1
            && newValue.filter(\.isNewline).count == oldValue.filter(\.isNewline).count + 1
    }

    /// 上限を超える分を切る。ただし文字が増えたときだけ切る
    /// 切るのは新しく入った文字の側だけ。途中に貼り付けても、元の文字の後ろは消さない
    /// 上限より長い既存の文字（上限を下げる前に入れたもの・取り込んだもの）は、開いたり消したりしただけでは切らない
    /// そこへさらに文字を足そうとしたときは、足す前の文字のままにする
    static func limited(_ newValue: String, previous oldValue: String, maxLength: Int?) -> String {
        guard let maxLength, maxLength < newValue.count, oldValue.count < newValue.count else {
            return newValue
        }
        if maxLength < oldValue.count { return oldValue }
        // 前後で一致する部分を除いた残りが、新しく入った文字（選んで置き換えた分は old 側に残る）
        let old = Array(oldValue), new = Array(newValue)
        var head = 0
        while head < old.count, head < new.count, old[head] == new[head] { head += 1 }
        var tail = 0
        while tail < old.count - head, tail < new.count - head,
              old[old.count - 1 - tail] == new[new.count - 1 - tail] { tail += 1 }
        let inserted = new[head..<(new.count - tail)]
        let room = max(0, maxLength - head - tail)
        return String(new[..<head]) + String(inserted.prefix(room)) + String(new[(new.count - tail)...])
    }

    private func limitedText(_ newValue: String, previous oldValue: String) -> String {
        Self.limited(newValue, previous: oldValue, maxLength: maxLength)
    }

    private func normalizeText() {
        // フォーカスが外れたタイミングで、入力前後の余分な空白と改行を揃える
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if normalized != text {
            text = normalized
        }
    }
}
