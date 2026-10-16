import Foundation

#if DEBUG
struct PaywallPreview {
    var signedIn = true
    var pro = false
    var offline = false
    var stamped: PaywallPage?
    var notice: PaywallNotice?
}
#endif

@MainActor
enum PaywallCatalog {
    static let entries: [(id: String, title: String, context: PaywallContext)] = [
        ("open-pro", "Pro (Settings)", .settings(.pro)),
        ("open-points", "AI Points (Settings)", .settings(.points)),
        ("open-paywall:points-quota", "Not Enough Points", .pointsQuota(subscribed: false, resetsAt: nil)),
        ("open-paywall:monthly-points", "Monthly Points Used Up", .pointsQuota(subscribed: true, resetsAt: .now.addingTimeInterval(12 * 86_400))),
        ("open-ledger-limit", "Ledger Limit", .ledgerLimit),
        ("open-paywall:export", "Excel Export", .export),
        ("open-paywall:track-export", "Track Export", .trackExport),
        ("open-paywall:trail-style", "Replay Styles", .trailStyle),
        ("open-paywall:recap-watermark", "Recap Watermark", .recapWatermark),
        ("open-paywall:place-search", "Place Search", .placeSearch),
        ("open-paywall:backup", "iCloud Backup", .backup),
        ("open-paywall:widgets", "Widgets", .widgets),
        ("open-paywall:share-card", "Share Card", .shareCard),
        ("open-paywall:map-style", "Map Style", .mapStyle),
    ]

    #if DEBUG
    static let states: [(id: String, title: String, page: PaywallPage, preview: PaywallPreview)] = [
        ("open-paywall-state:signed-in", "Signed In", .pro, PaywallPreview()),
        ("open-paywall-state:offline", "App Store Unreachable", .pro, PaywallPreview(offline: true)),
        ("open-paywall-state:pending", "Waiting for Approval", .points,
         PaywallPreview(notice: PaywallNotice(text: String(localized: "Waiting for approval. It arrives once approved."), isError: false))),
        ("open-paywall-state:paid-not-recorded", "Paid, Not Recorded", .points,
         PaywallPreview(notice: PaywallNotice(text: String(localized: "Payment received. It will be added once Nyatabi is reachable."), isError: false, blocksBuying: true))),
        ("open-paywall-state:stamped", "Stamped", .pro, PaywallPreview(stamped: .pro)),
        ("open-paywall-state:active-pro", "Already Pro", .pro, PaywallPreview(pro: true)),
    ]
    #endif

    static func sheet(_ id: String) -> PaywallSheet? {
        if let entry = entries.first(where: { $0.id == id }) { return PaywallSheet(context: entry.context) }
        #if DEBUG
        if let state = states.first(where: { $0.id == id }) { return PaywallSheet(context: .settings(state.page), preview: state.preview) }
        #endif
        return nil
    }

    static func controller(_ id: String) -> PaywallViewController? {
        guard let sheet = sheet(id) else { return nil }
        let controller = PaywallViewController(context: sheet.context)
        #if DEBUG
        controller.preview = sheet.preview
        #endif
        return controller
    }
}
