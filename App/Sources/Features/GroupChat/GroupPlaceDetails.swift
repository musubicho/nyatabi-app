import Foundation
import LedgerSync

@MainActor
final class GroupPlaceDetails {
    enum State: Hashable {
        case loading, loaded(GooglePlaceDetails), failed
    }

    static let shared = GroupPlaceDetails()
    static let changed = Notification.Name("GroupPlaceDetails.changed")

    private(set) var states: [String: State] = [:]
    var fetch: @Sendable (String, String) async throws -> GooglePlaceDetails = { id, language in
        try await AppServices.relay.googlePlace(id: id, language: language)
    }

    func states(for placeIds: [String]) -> [String: State] {
        Dictionary(uniqueKeysWithValues: placeIds.compactMap { id in states[id].map { (id, $0) } })
    }

    // Google Maps terms allow caching place IDs only; details live in memory for this launch and are never written anywhere.
    func load(_ placeIds: [String]) {
        let language = Locale.current.language.languageCode?.identifier ?? "en"
        for id in placeIds where states[id] == nil {
            states[id] = .loading
            Task { [fetch] in
                let state: State
                do { state = .loaded(try await fetch(id, language)) } catch { state = .failed }
                states[id] = state
                NotificationCenter.default.post(name: Self.changed, object: nil, userInfo: ["placeId": id])
            }
        }
    }

    func retry(_ placeId: String) {
        guard states[placeId] == .failed else { return }
        states[placeId] = nil
        load([placeId])
        // load announces only when the fetch ends; announce the loading state now so the option stops reading as failed on the tap.
        NotificationCenter.default.post(name: Self.changed, object: nil, userInfo: ["placeId": placeId])
    }
}
