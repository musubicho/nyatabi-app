import AppIntents
import LedgerDomain
import SwiftUI

enum SiriTip {
    static let manualExpenseCountKey = "siri.manualExpenseCount"
    static let dismissedKey = "siri.logExpenseTipDismissed"
    static let manualExpensesBeforeTip = 3

    static func recordManualExpense() {
        let defaults = UserDefaults.standard
        defaults.set(defaults.integer(forKey: manualExpenseCountKey) + 1, forKey: manualExpenseCountKey)
    }
}

struct LogExpenseSiriTipSection: View {
    var source: ExpenseSource

    @AppStorage(SiriTip.manualExpenseCountKey) private var manualExpenseCount = 0
    @AppStorage(SiriTip.dismissedKey) private var dismissed = false

    var body: some View {
        if source == .manual, !dismissed, manualExpenseCount >= SiriTip.manualExpensesBeforeTip {
            Section {
                SiriTipView(intent: LogExpenseIntent(), isVisible: Binding(get: { !dismissed }, set: { dismissed = !$0 }))
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
        }
    }
}
