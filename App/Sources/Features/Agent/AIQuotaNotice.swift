import Foundation

enum AIQuotaNotice {
    static func text(refillsAt: Date?) -> String {
        guard let refillsAt else { return String(localized: "Not enough AI points · Buy points or subscribe") }
        return String(localized: "Your subscription AI points are used up. They refill on \(refillsAt.formatted(.dateTime.month().day())) · Buy points")
    }

    static func pooled(refillsAt: Date?) -> String {
        text(refillsAt: refillsAt) + " · " + String(localized: "A member can share AI points in Ledger Settings › Shared AI Points")
    }

    static func paywall(refillsAt: Date?) -> PaywallContext {
        .pointsQuota(subscribed: refillsAt != nil, resetsAt: refillsAt)
    }

    @MainActor static var refillsAt: Date? {
        BillingModel.shared.status.flatMap { $0.subscribed ? $0.resetsAt : nil }
    }
}
