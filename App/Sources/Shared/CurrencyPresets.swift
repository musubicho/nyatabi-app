import Foundation

enum CurrencyPresets {
    static let common = ["CNY", "USD", "JPY", "HKD", "EUR", "SGD", "TWD", "KRW", "GBP", "AUD", "THB"]
    static var local: String { Locale.current.currency?.identifier ?? "CNY" }

    static func label(_ code: String) -> String {
        Locale(identifier: "zh-Hans").localizedString(forCurrencyCode: code).map { "\(code) \($0)" } ?? code
    }

    static func missingRatesNotice(_ codes: [String]) -> String {
        "缺少 \(codes.joined(separator: "、")) 汇率，未计入"
    }
}
