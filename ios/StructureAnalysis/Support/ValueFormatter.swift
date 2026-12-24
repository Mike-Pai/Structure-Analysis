import Foundation

/// 全 App 共用的數值格式：4 位有效數字、去尾零，太大或太小時改用科學記號。
enum ValueFormatter {
    private static let superscripts: [Character: Character] = [
        "0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴", "5": "⁵", "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹", "-": "⁻",
    ]

    static func string(_ value: Double, digits: Int = 4) -> String {
        guard value.isFinite else { return "–" }
        guard abs(value) >= 1e-12 else { return "0" }
        if abs(value) < 1e-3 || abs(value) >= 1e5 {
            // 先以 %e 進位，避免出現「10×10⁻⁴」。
            let parts = String(format: "%.\(digits - 1)e", value).split(separator: "e")
            if parts.count == 2, let mantissa = Double(parts[0]), let exponent = Int(parts[1]) {
                let power = String(String(exponent).map { superscripts[$0] ?? $0 })
                return "\(plain(mantissa, digits: digits))×10\(power)"
            }
        }
        return plain(value, digits: digits)
    }

    static func string(_ value: Double, unit: String) -> String {
        unit == "°" ? "\(string(value))°" : "\(string(value)) \(unit)"
    }

    /// 輸入欄位用：最多 6 位有效數字，不用科學記號，負號用鍵盤打得出來的「-」。
    static func editable(_ value: Double) -> String {
        guard abs(value) >= 1e-12 else { return "0" }
        return value.formatted(.number.precision(.significantDigits(1...6)).grouping(.never))
    }

    /// 解析使用者輸入；接受目前地區的小數點，也接受「.」與「−」。
    static func parse(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "−", with: "-")
        guard !trimmed.isEmpty else { return nil }
        let separator = Locale.current.decimalSeparator ?? "."
        let number = Double(trimmed) ?? Double(trimmed.replacingOccurrences(of: separator, with: "."))
        return number.flatMap { $0.isFinite ? $0 : nil }
    }

    private static func plain(_ value: Double, digits: Int) -> String {
        value.formatted(.number.precision(.significantDigits(1...digits)).grouping(.never))
            .replacingOccurrences(of: "-", with: "−")
    }
}
