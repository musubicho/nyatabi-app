import AppIntents
import Foundation
import LedgerDomain
import MapKit
import UIKit

enum TripCard: String, AppEnum {
    case today, next

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Trip Card"
    static let caseDisplayRepresentations: [TripCard: DisplayRepresentation] = [.today: "Today", .next: "Next Up"]
}

struct TodayPlansIntent: AppIntent {
    static let title: LocalizedStringResource = "Today's Plans"
    static let description = IntentDescription("Hear today's plans for your current trip.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetIntent {
        let lookup = try SiriTrip.current()
        return .result(dialog: TripSpeech.today(lookup), snippetIntent: TripSnippetIntent(card: .today))
    }
}

struct NextPlanIntent: AppIntent {
    static let title: LocalizedStringResource = "Next Up"
    static let description = IntentDescription("Hear where your current trip goes next.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetIntent {
        let lookup = try SiriTrip.current()
        return .result(dialog: TripSpeech.next(lookup), snippetIntent: TripSnippetIntent(card: .next))
    }
}

struct TripSnippetIntent: SnippetIntent {
    static let title: LocalizedStringResource = "Trip Card"
    static let isDiscoverable = false

    @Parameter var card: TripCard

    init() {}
    init(card: TripCard) { self.card = card }

    func perform() async throws -> some IntentResult & ShowsSnippetView {
        .result(view: TripCardView(card: card, lookup: try SiriTrip.current(), now: Date()))
    }
}

struct OpenTripIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Trip"
    static let isDiscoverable = false
    static let supportedModes: IntentModes = .foreground(.immediate)

    @Parameter var ledgerId: String

    init() {}
    init(ledgerId: EntityID) { self.ledgerId = ledgerId.description }

    @MainActor
    func perform() async throws -> some IntentResult {
        await UIApplication.shared.open(WidgetLink(.open, ledgerId: EntityID(ledgerId)).url)
        return .result()
    }
}

struct NavigateToPlanIntent: AppIntent {
    static let title: LocalizedStringResource = "Navigate"
    static let isDiscoverable = false
    static let supportedModes: IntentModes = .foreground(.immediate)

    @Parameter var planId: String

    init() {}
    init(planId: EntityID) { self.planId = planId.description }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard case .trip(let trip) = try SiriTrip.current(),
              let plan = trip.plans.first(where: { $0.id.description == planId }), let place = trip.place(of: plan) else { return .result() }
        let item = MKMapItem(location: CLLocation(latitude: place.latitude, longitude: place.longitude), address: nil)
        item.name = place.name
        item.openInMaps()
        return .result()
    }
}

enum TripSpeech {
    static func today(_ lookup: SiriTrip.Lookup, now: Date = Date()) -> IntentDialog {
        guard case .trip(let trip) = lookup else { return unavailable(lookup) }
        let agenda = trip.agenda(now: now)
        let today = LocalClock.string(now, in: trip.zone)
        if let next = agenda.next, next.localDate == today {
            return IntentDialog("Today has \(agenda.today.count) plans. Next is \(when(next, trip: trip)): \(next.plan.title).")
        }
        if let next = agenda.next { return IntentDialog("Nothing more today. Next is \(when(next, trip: trip)): \(next.plan.title).") }
        return agenda.today.isEmpty ? IntentDialog("Nothing planned today.") : IntentDialog("Today has \(agenda.today.count) plans, all done.")
    }

    static func next(_ lookup: SiriTrip.Lookup, now: Date = Date()) -> IntentDialog {
        guard case .trip(let trip) = lookup else { return unavailable(lookup) }
        guard let next = trip.agenda(now: now).next else { return IntentDialog("No plans coming up.") }
        guard let place = trip.place(of: next.plan) else { return IntentDialog("Next is \(when(next, trip: trip)): \(next.plan.title).") }
        return IntentDialog("Next is \(when(next, trip: trip)): \(next.plan.title), at \(place.name).")
    }

    static func when(_ item: TripAgenda.Item, trip: SiriTrip, now: Date = Date()) -> String {
        let zone = TimeZone(identifier: item.plan.timeZone ?? "") ?? trip.zone
        let sameDay = item.localDate == LocalClock.string(now, in: trip.zone)
        var day = Date.FormatStyle.dateTime.month().day().weekday(.abbreviated)
        day.timeZone = zone
        var time = Date.FormatStyle.dateTime.hour().minute()
        time.timeZone = zone
        switch (sameDay, item.localTime) {
        case (true, nil): return String(localized: "today")
        case (true, _): return item.start.formatted(time)
        case (false, nil): return item.start.formatted(day)
        case (false, _): return "\(item.start.formatted(day)) \(item.start.formatted(time))"
        }
    }

    static func unavailable(_ lookup: SiriTrip.Lookup) -> IntentDialog { IntentDialog(stringLiteral: unavailableText(lookup)) }

    static func unavailableText(_ lookup: SiriTrip.Lookup) -> String {
        if case .locked(let ledger) = lookup { return String(localized: "\(ledger.name) is locked. Open Nyatabi to see it.") }
        return String(localized: "You don't have a trip going on.")
    }
}
