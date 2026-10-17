import AppIntents
import Foundation
import LedgerDomain
import LedgerPersistence
import SwiftUI

struct TodaySpendingIntent: AppIntent {
    static let title: LocalizedStringResource = "Today's Spending"
    static let description = IntentDescription("Hear how much your current trip spent today.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        let lookup = try SiriTrip.current()
        guard case .trip(let trip) = lookup else {
            return .result(dialog: TripSpeech.unavailable(lookup), view: DailyCard(content: .problem(TripSpeech.unavailableText(lookup))))
        }
        let dialog: IntentDialog = trip.expensesToday == 0 ? "Nothing spent today."
            : IntentDialog("Spent \(trip.spentToday.formatted) today across \(trip.expensesToday) expenses.")
        return .result(dialog: dialog, view: DailyCard(content: .spending(trip)))
    }
}

struct TodayDistanceIntent: AppIntent {
    static let title: LocalizedStringResource = "Today's Distance"
    static let description = IntentDescription("Hear how far you've moved today, from your footprint.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        let day = Calendar.current.dateInterval(of: .day, for: Date()) ?? DateInterval(start: Date(), duration: 0)
        let points = try FootprintRecorder.shared.store.points(in: [day])
        guard let first = points.first else {
            return .result(dialog: "No footprint recorded today.", view: DailyCard(content: .problem(String(localized: "No footprint recorded today."))))
        }
        let distance = TrailTrip.distance(TrailRecap.movedMeters(points))
        let since = first.at.formatted(date: .omitted, time: .shortened)
        return .result(dialog: IntentDialog("You've moved \(distance) today."), view: DailyCard(content: .distance(distance, since: since)))
    }
}

struct DailyCard: View {
    enum Content {
        case problem(String)
        case spending(SiriTrip)
        case distance(String, since: String)
    }

    let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            switch content {
            case .problem(let text):
                Text(text).font(.subheadline)
            case .spending(let trip):
                Text(trip.ledger.name).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                amount(trip.spentToday.formatted)
                Text("\(trip.expensesToday) expenses today").font(.footnote).foregroundStyle(.secondary)
                ForEach(Array(trip.itemsToday.prefix(4).enumerated()), id: \.offset) { _, item in
                    HStack {
                        Text(item.merchant).font(.subheadline).lineLimit(1)
                        Spacer()
                        Text(item.amount.formatted).font(.subheadline).monospacedDigit()
                    }
                }
            case .distance(let distance, let since):
                Text("Moved today").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                amount(distance)
                Text("Recorded since \(since)").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(Spacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func amount(_ text: String) -> some View {
        Text(text).font(.system(.title, design: .rounded, weight: .semibold)).monospacedDigit()
    }
}
