import LedgerDomain
import UIKit

enum CategoryStyle {
    static func symbol(for category: String?) -> String {
        CategoryPresets.preset(for: category)?.symbol ?? "tag.fill"
    }

    static func illustration(for category: String?) -> String {
        MusubiIcon.assetName(for: symbol(for: category)) ?? "musubi-other"
    }

    static func color(for category: String?) -> UIColor {
        switch CategoryPresets.preset(for: category)?.id {
        case "food", "alcohol", "desserts", "takeout": .accent
        case "drinks", "convenience", "groceries", "tickets", "medical": .iconGreen
        case "transit", "flights", "taxi", "driving", "visa_insurance": .iconInk
        case "lodging", "telecom", "subscriptions", "rent", "utilities": .kin
        case "household", "shopping", "souvenirs", "entertainment": .iconClay
        default: .secondaryLabel
        }
    }
}
