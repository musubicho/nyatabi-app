import Foundation

enum CurrencyPresets {
    static let common = ["CNY", "USD", "JPY", "HKD", "EUR", "SGD", "TWD", "KRW", "GBP", "AUD", "THB", "MYR", "VND", "PHP", "IDR", "MOP", "NZD", "CAD", "CHF"]
    static let all = Locale.commonISOCurrencyCodes.sorted()
    static var local: String { Locale.current.currency?.identifier ?? "CNY" }

    static func name(_ code: String) -> String? {
        Locale.current.localizedString(forCurrencyCode: code)
    }

    static func label(_ code: String) -> String {
        name(code).map { "\(code) \($0)" } ?? code
    }

    static func missingRatesNotice(_ codes: [String]) -> String {
        String(localized: "Missing \(codes.formatted(.list(type: .and))) exchange rates; not included")
    }
}
