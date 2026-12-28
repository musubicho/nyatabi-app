import LedgerDomain
import UIKit

enum CategoryStyle {
    private static let topUpWords = ["充值", "储值", "チャージ", "top up", "top-up", "topup", "recharge"] // verbatim: merchant matching terms, never shown as UI copy.

    static func symbol(for category: String?, merchant: String? = nil) -> String {
        let preset = CategoryPresets.preset(for: category)
        if preset?.id == "transit", let merchant, topUpWords.contains(where: { merchant.localizedCaseInsensitiveContains($0) }) {
            return "creditcard.fill"
        }
        return preset?.symbol ?? "tag.fill"
    }

    static func illustration(for category: String?) -> String {
        MusubiIcon.assetName(for: symbol(for: category)) ?? "musubi-other"
    }

    static func color(for category: String?) -> UIColor {
        switch CategoryPresets.preset(for: category)?.id {
        case "food", "alcohol", "desserts", "takeout": .accent
        case "drinks", "convenience", "groceries", "tickets", "activities", "medical": .iconGreen
        case "transit", "flights", "taxi", "driving", "visa_insurance": .iconInk
        case "lodging", "telecom", "subscriptions", "rent", "utilities": .kin
        case "household", "shopping", "souvenirs", "entertainment": .iconClay
        default: .secondaryLabel
        }
    }
}
