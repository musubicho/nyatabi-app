import Foundation

public enum AmountInput {
    public static func display(_ raw: String) -> String {
        let parts = raw.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        let integer = Array(parts.first ?? "")
        var grouped = ""
        for (index, digit) in integer.enumerated() {
            if index > 0, (integer.count - index) % 3 == 0 { grouped.append(",") }
            grouped.append(digit)
        }
        return parts.count > 1 ? grouped + "." + parts[1] : grouped
    }

    public static func raw(_ display: String) -> String {
        display.filter { $0.isASCII && ($0.isNumber || $0 == ".") }
    }

    public static func symbol(for currency: String, locale: Locale = .current) -> String? {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.locale = locale
        formatter.currencyCode = currency
        let symbol = formatter.currencySymbol ?? ""
        if !symbol.isEmpty, symbol != currency { return symbol }
        let narrow = Decimal(0)
            .formatted(.currency(code: currency).presentation(.narrow).locale(locale).precision(.fractionLength(0)))
            .filter { !$0.isNumber && !$0.isWhitespace }
        return narrow.isEmpty || narrow == currency ? nil : narrow
    }
}
