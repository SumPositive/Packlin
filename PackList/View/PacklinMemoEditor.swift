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

            // 入力は inputText を通す（打った文字だけに改行の扱いと文字数の上限をかける）
            TextEditor(text: inputText)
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
    }

    /// 入力欄に渡す文字。読むときはそのまま、書くとき（＝ユーザーが打った・貼り付けた・消した）だけ手を入れる
    /// onChange(of: text) で直すと、詳細の「前へ／次へ」で編集するアイテムが替わったときの名前まで
    /// 入力とみなして切ってしまうため、入力欄から来た変更だけをここで扱う
    private var inputText: Binding<String> {
        Binding(get: { text }, set: { applyInput($0) })
    }

    private func applyInput(_ newValue: String) {
        let oldValue = text
        // 改行の代わりに onReturn を呼ぶ。貼り付けた改行は空白にする
        if let onReturn, newValue.contains(where: \.isNewline) {
            // 改行キーを押した（改行1文字だけ増えた）ときだけ呼ぶ。貼り付けでは呼ばない
            let typedReturn = newValue.count == oldValue.count + 1
                && newValue.filter(\.isNewline).count == 1
            let joined = newValue
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            text = limitedText(joined, previous: oldValue)
            // 文字の更新が済んでから呼ぶ（呼んだ先で編集するアイテムが替わるため）
            if typedReturn {
                DispatchQueue.main.async { onReturn() }
            }
            return
        }
        text = limitedText(newValue, previous: oldValue)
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

    /// 上限を超える分を切る。ただし文字が増えたときだけ切る
    /// 上限より長い既存の文字（上限を下げる前に入れたもの・取り込んだもの）は、開いたり消したりしただけでは切らない
    /// そこへさらに文字を足そうとしたときは、足す前の文字のままにする
    static func limited(_ newValue: String, previous oldValue: String, maxLength: Int?) -> String {
        guard let maxLength, maxLength < newValue.count, oldValue.count < newValue.count else {
            return newValue
        }
        return maxLength < oldValue.count ? oldValue : String(newValue.prefix(maxLength))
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
