import SwiftUI

/// 帶單位的數值欄位：輸入中即時檢查，錯誤寫在欄位下方；離開或按完成時才提交。
struct NumberField: View {
    let title: LocalizedStringKey
    let unit: String
    let value: Double
    let identifier: String
    /// 回傳錯誤訊息；`nil` 表示可接受。
    var validate: (Double) -> String? = { _ in nil }
    /// 開始或結束輸入時呼叫；結束時已經提交過了。畫面上有「用目前的數值去做事」的按鈕時，用它確認數值都提交了。
    var editingChanged: (Bool) -> Void = { _ in }
    let commit: (Double) -> Void

    @State private var text = ""
    @FocusState private var isFocused: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
            layout {
                Text(title)
                if !typeSize.isAccessibilitySize { Spacer(minLength: 12) }
                HStack {
                    TextField(title, text: $text)
                        .multilineTextAlignment(typeSize.isAccessibilitySize ? .leading : .trailing)
                        .monospacedDigit()
                        .keyboardType(.numbersAndPunctuation)
                        .submitLabel(.done)
                        .autocorrectionDisabled()
                        .focused($isFocused)
                        .onSubmit(finish)
                        .accessibilityIdentifier(identifier)
                    Text(verbatim: unit).foregroundStyle(.secondary).accessibilityHidden(true)
                }
            }
            if isFocused, let error {
                Label(error, systemImage: "exclamationmark.circle")
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("field-error")
            }
        }
        .frame(minHeight: 32)
        .contentShape(.rect)
        .onTapGesture { isFocused = true }
        .onAppear { text = ValueFormatter.editable(value) }
        .onChange(of: value) { text = ValueFormatter.editable(value) }
        .onChange(of: isFocused) { _, focused in
            if !focused { finish() }
            editingChanged(focused)
        }
        .onChange(of: error) { _, message in
            if isFocused, let message { AccessibilityNotification.Announcement(message).post() }
        }
        .onDisappear(perform: finish)
    }

    private var error: String? {
        guard let number = ValueFormatter.parse(text) else { return String(localized: "請輸入數字，例如 2.5") }
        return validate(number)
    }

    private func finish() {
        // 沒有改動，或無效時，一律回到目前的值，模型不變。
        if text != ValueFormatter.editable(value), error == nil, let number = ValueFormatter.parse(text) { commit(number) }
        text = ValueFormatter.editable(value)
    }
}

enum FieldRule {
    static func coordinate(_ value: Double) -> String? {
        abs(value) > 1e4 ? String(localized: "數值超出範圍") : nil
    }

    static func general(_ value: Double) -> String? {
        abs(value) > 1e9 ? String(localized: "數值超出範圍") : nil
    }

    static func magnitude(_ value: Double) -> String? {
        value < 0 ? String(localized: "大小不能是負數，方向請用下面的按鈕選") : general(value)
    }

    static func positive(_ symbol: String) -> (Double) -> String? {
        { $0 <= 0 ? String(localized: "\(symbol) 必須大於 0") : general($0) }
    }
}
