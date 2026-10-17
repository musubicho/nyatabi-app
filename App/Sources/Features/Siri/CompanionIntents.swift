import AppDiagnostics
import AppIntents
import CoreLocation
import Foundation
import LedgerDomain
import LedgerPersistence
import LedgerSync
import MapKit

struct CompanionEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Companion"
    static let defaultQuery = CompanionQuery()

    var id: String
    var name: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct CompanionQuery: EntityStringQuery {
    @MainActor func entities(for identifiers: [String]) async throws -> [CompanionEntity] {
        Self.all().filter { identifiers.contains($0.id) }
    }

    @MainActor func entities(matching string: String) async throws -> [CompanionEntity] {
        Self.all().filter { $0.name.localizedStandardContains(string) || string.localizedStandardContains($0.name) }
    }

    @MainActor func suggestedEntities() async throws -> [CompanionEntity] { Self.all() }

    @MainActor static func all() -> [CompanionEntity] {
        guard case .trip(let trip) = try? SiriTrip.current() else { return [] }
        return CompanionLocations.shared.companions(in: trip.ledger.id).map { CompanionEntity(id: $0.id.description, name: $0.name) }
    }
}

struct WhereIsCompanionIntent: AppIntent {
    static let title: LocalizedStringResource = "Where Is a Companion"
    static let description = IntentDescription("Hear where a companion on your current trip is.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Companion", requestValueDialog: "Who?")
    var companion: CompanionEntity

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetIntent {
        let lookup = try SiriTrip.current()
        guard case .trip(let trip) = lookup, let deviceId = EntityID(companion.id) else {
            return .result(dialog: TripSpeech.unavailable(lookup), snippetIntent: CompanionSnippetIntent(problem: TripSpeech.unavailableText(lookup)))
        }
        await CompanionWatch.settle(trip.ledger.id)
        CompanionLocations.shared.locate(ledgerId: trip.ledger.id, deviceId: deviceId)
        CompanionWatch.follow(trip.ledger.id)
        let found = CompanionLocations.shared.companions(in: trip.ledger.id).first { $0.id == deviceId }
        let dialog = await CompanionWatch.speech(found, name: companion.name, ledgerId: trip.ledger.id)
        return .result(dialog: dialog, snippetIntent: CompanionSnippetIntent(ledgerId: trip.ledger.id, deviceId: deviceId))
    }
}

struct WhereIsEveryoneIntent: AppIntent {
    static let title: LocalizedStringResource = "Where Is Everyone"
    static let description = IntentDescription("See where everyone on your current trip was last seen.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetIntent {
        let lookup = try SiriTrip.current()
        guard case .trip(let trip) = lookup else {
            return .result(dialog: TripSpeech.unavailable(lookup), snippetIntent: CompanionSnippetIntent(problem: TripSpeech.unavailableText(lookup)))
        }
        await CompanionWatch.settle(trip.ledger.id)
        CompanionWatch.follow(trip.ledger.id)
        let companions = CompanionLocations.shared.companions(in: trip.ledger.id)
        let sharing = companions.filter { $0.fix != nil }.count
        let dialog: IntentDialog = companions.isEmpty ? "No companions on this trip yet."
            : IntentDialog("\(sharing) of \(companions.count) companions are sharing a location.")
        return .result(dialog: dialog, snippetIntent: CompanionSnippetIntent(ledgerId: trip.ledger.id, deviceId: nil))
    }
}

struct CompanionSnippetIntent: SnippetIntent {
    static let title: LocalizedStringResource = "Companion Card"
    static let isDiscoverable = false

    @Parameter var ledgerId: String?
    @Parameter var deviceId: String?
    @Parameter var problem: String?

    init() {}
    init(ledgerId: EntityID, deviceId: EntityID?) {
        self.ledgerId = ledgerId.description
        self.deviceId = deviceId?.description
    }
    init(problem: String) { self.problem = problem }

    @MainActor
    func perform() async throws -> some IntentResult & ShowsSnippetView {
        guard let ledgerId = ledgerId.flatMap(EntityID.init) else { return .result(view: CompanionCardView(rows: [], problem: problem)) }
        let focus = deviceId.flatMap(EntityID.init)
        var rows: [CompanionCardView.Row] = []
        for companion in CompanionLocations.shared.companions(in: ledgerId) where focus == nil || companion.id == focus {
            let state = CompanionLocations.shared.locating[companion.id]
            rows.append(.init(companion: companion, status: companion.detail(state), place: await CompanionWatch.placeName(companion.fix, ledgerId: ledgerId),
                              distance: companion.fix.flatMap { SiriTrip.distance(latitude: $0.latitude, longitude: $0.longitude) },
                              waiting: state == .waiting))
        }
        return .result(view: CompanionCardView(rows: rows, problem: problem))
    }
}

@MainActor enum CompanionWatch {
    private static var places: [String: String?] = [:]
    private static let nearbyRadius: CLLocationDistance = 2_000

    static func settle(_ ledgerId: EntityID, timeout: Duration = .seconds(3)) async {
        AppServices.startSyncIfNeeded()
        let clock = ContinuousClock()
        let end = clock.now + timeout
        while clock.now < end, (CompanionLocations.shared.fixes[ledgerId] ?? [:]).isEmpty {
            try? await Task.sleep(for: .milliseconds(250))
        }
    }

    static func follow(_ ledgerId: EntityID, for duration: Duration = CompanionLocations.locateTimeout + .seconds(5)) {
        Task {
            let clock = ContinuousClock()
            let end = clock.now + duration
            var last = snapshot(ledgerId)
            while clock.now < end {
                try? await Task.sleep(for: .seconds(1))
                let now = snapshot(ledgerId)
                guard now != last else { continue }
                last = now
                CompanionSnippetIntent.reload()
            }
        }
    }

    static func speech(_ companion: CompanionLocations.Companion?, name: String, ledgerId: EntityID) async -> IntentDialog {
        guard let fix = companion?.fix else { return IntentDialog("No location from \(name) yet. Asking their phone now.") }
        let ago = CompanionTime.ago(fix)
        guard let place = await placeName(fix, ledgerId: ledgerId) else { return IntentDialog("\(name) was last seen \(ago). Asking for a fresh location.") }
        return IntentDialog("\(name) was near \(place) \(ago). Asking for a fresh location.")
    }

    static func placeName(_ fix: CompanionFix?, ledgerId: EntityID) async -> String? {
        guard let fix else { return nil }
        let key = String(format: "%.3f,%.3f", fix.latitude, fix.longitude)
        if let cached = places[key] { return cached }
        let location = CLLocation(latitude: fix.latitude, longitude: fix.longitude)
        var name: String?
        if let request = MKReverseGeocodingRequest(location: location),
           let item = try? await NetworkDiagnostics.measure("maps.reverseGeocode", { try await request.mapItems.first }) {
            name = item.name ?? item.addressRepresentations?.cityName
        }
        // Apple Maps on a mainland-China device can't reverse geocode abroad, so fall back to the trip's own saved places.
        if name == nil { name = nearestSavedPlace(to: location, ledgerId: ledgerId) }
        places[key] = name
        return name
    }

    private static func nearestSavedPlace(to location: CLLocation, ledgerId: EntityID) -> String? {
        let saved = (try? AppServices.store.writer.read { try LedgerStore.fetchPlaces($0, ledgerId: ledgerId) }) ?? []
        let nearest = saved.map { ($0, location.distance(from: CLLocation(latitude: $0.latitude, longitude: $0.longitude))) }
            .filter { $0.1 <= nearbyRadius }
            .min { $0.1 < $1.1 }
        return nearest?.0.name
    }

    private static func snapshot(_ ledgerId: EntityID) -> [String] {
        CompanionLocations.shared.companions(in: ledgerId).map { companion in
            "\(companion.id)|\(companion.fix?.at.timeIntervalSince1970 ?? 0)|\(String(describing: CompanionLocations.shared.locating[companion.id]))"
        }
    }
}
