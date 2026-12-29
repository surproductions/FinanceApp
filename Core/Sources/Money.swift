import Foundation

enum Money {
    static func text(_ cents: Cents, whole: Bool = false, signed: Bool = false) -> String {
        let magnitude = whole ? (abs(cents) + 50) / 100 * 100 : abs(cents)
        let digits = String(magnitude / 100)
        var grouped = ""
        for (i, c) in digits.enumerated() {
            if i > 0, (digits.count - i) % 3 == 0 { grouped.append(",") }
            grouped.append(c)
        }
        let fraction = whole ? "" : String(format: ".%02d", magnitude % 100)
        let sign = magnitude == 0 ? "" : cents < 0 ? "\u{2212}" : signed ? "+" : ""
        return sign + "$" + grouped + fraction
    }

    /// Reads what a person types: "1,234.5", "$80", "-20.00". Nil when it is not an amount.
    static func parse(_ text: String) -> Cents? {
        var s = text.filter { !$0.isWhitespace && $0 != "$" && $0 != "," }.replacingOccurrences(of: "\u{2212}", with: "-")
        let negative = s.hasPrefix("-")
        if negative { s.removeFirst() }
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), !(parts[0].isEmpty && (parts.count == 1 || parts[1].isEmpty)),
              parts.allSatisfy({ $0.allSatisfy { ("0"..."9").contains($0) } }), parts[0].count <= 11,
              parts.count == 1 || parts[1].count <= 2 else { return nil }
        let whole = Int(parts[0]) ?? 0
        let fraction = parts.count == 2 ? Int(parts[1].padding(toLength: 2, withPad: "0", startingAt: 0)) ?? 0 : 0
        return (negative ? -1 : 1) * (whole * 100 + fraction)
    }
}
