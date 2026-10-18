import CoreLocation
import Foundation
import LedgerDomain
import LedgerPersistence
import LedgerSync

struct GroupPollPresentation: Hashable {
    enum Phase: Hashable {
        case open, closed, tied, noVotes
    }

    struct Voter: Hashable {
        var id: String
        var name: String
        var avatar: String?
        var proxied: Bool
    }

    struct Option: Hashable, Identifiable {
        var id: String
        var title: String
        var detail: String?
        var placeId: String?
        var point: GroupPoint?
        var mapsURL: URL?
        var directionsURL: URL?
        var unavailable = false
        var voters: [Voter]
        var share: Double
        var mine: Bool
        var winner: Bool
        var pickable: Bool
        var removable: Bool

        var hasMap: Bool { point != nil || mapsURL != nil }
    }

    struct Proxy: Hashable {
        var id: String
        var name: String
        var choice: Set<String>
    }

    var messageId: EntityID
    var question: String
    var multi: Bool
    var closesAt: Date
    var phase: Phase
    var options: [Option]
    var progress: String
    var canVote: Bool
    var canAddOption: Bool
    var canAddPlaces: Bool
    var isOwner: Bool
    var proxyTargets: [Proxy]
    var showsGoogleAttribution: Bool
    var myChoice: Set<String>

    var winner: Option? { options.first(where: \.winner) }

    init?(message: GroupMessage, people: GroupPeople, now: Date, places: [String: GroupPlaceDetails.State] = [:], here: CLLocation? = nil, isPro: Bool = false) {
        guard let poll = message.poll, !message.isRecalled else { return nil }
        let me = people.me
        let open = poll.isOpen(at: now)
        isOwner = me != nil && poll.owner == me
        messageId = message.id
        question = poll.question
        multi = poll.multi
        closesAt = poll.closesAt
        myChoice = me.map(poll.choice(of:)) ?? []
        let total = max(people.voters.count, poll.voterCount, 1)
        let tied = !open && poll.isTied
        phase = open ? .open : tied ? .tied : poll.winner == nil ? .noVotes : .closed
        canVote = open && me != nil
        canAddOption = open && me != nil && poll.options.count < GroupPoll.maxOptions
        canAddPlaces = canVote && isOwner && isPro && !message.isAgent && poll.options.contains { $0.text != nil } && poll.options.count < GroupPoll.maxOptions
        showsGoogleAttribution = poll.options.contains { $0.place != nil }
        let owner = isOwner
        let fetches = Self.fetchesPlaces(poll, now: now)
        options = poll.options.map { option in
            let voters = poll.voters(of: option.id).map { id in
                Voter(id: id, name: people.name(ofParticipant: id) ?? "?", avatar: people.participants[id]?.avatar, proxied: poll.proxies[id] != nil)
            }
            let place = option.place.map { place in Self.place(place.placeId, places[place.placeId], fetches: fetches, here: here) }
            let title = option.text ?? place?.title ?? ""
            return Option(id: option.id, title: title, detail: place?.detail ?? option.point.flatMap { Self.pinned($0, title: title, here: here) },
                          placeId: option.place?.placeId, point: option.point, mapsURL: place?.mapsURL, directionsURL: place?.directionsURL,
                          unavailable: option.place.map { places[$0.placeId] == .failed } ?? false, voters: voters, share: Double(voters.count) / Double(total), mine: me.map { poll.voters(of: option.id).contains($0) } ?? false,
                          winner: poll.winner == option.id, pickable: tied && owner && (poll.result?.winners.contains(option.id) ?? false),
                          removable: open && owner)
        }
        proxyTargets = isOwner && open ? people.participants.values
            .filter { !people.claimed.contains($0.id.description) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            .map { Proxy(id: $0.id.description, name: $0.name, choice: poll.choice(of: $0.id.description)) } : []
        progress = Self.progress(poll, phase: phase, people: people, open: open, owner: owner)
    }

    private static func progress(_ poll: GroupPoll, phase: Phase, people: GroupPeople, open: Bool, owner: Bool) -> String {
        let voted = Set(poll.votes.values.flatMap(\.self))
        switch phase {
        case .open:
            let members = people.voters
            let count = voted.intersection(members).count
            let waiting = people.me.map { members.contains($0) && !voted.contains($0) } ?? false
            return waiting ? String(localized: "\(count)/\(members.count) voted · waiting for you") : String(localized: "\(count)/\(members.count) voted")
        case .tied:
            if owner { return String(localized: "It’s a tie. Pick one.") }
            return String(localized: "It’s a tie. Waiting for \(people.name(ofParticipant: poll.owner) ?? GroupPeople.agentName).")
        case .closed:
            return String(localized: "Closed · \(voted.count) voted")
        case .noVotes:
            return String(localized: "Closed · No one voted")
        }
    }

    static func fetchesPlaces(_ poll: GroupPoll, now: Date) -> Bool {
        poll.isOpen(at: now) || (poll.closedAt ?? poll.closesAt) > now.addingTimeInterval(-12 * 3600)
    }

    private typealias PlaceRow = (title: String, detail: String?, mapsURL: URL?, directionsURL: URL?)

    private static func place(_ placeId: String, _ state: GroupPlaceDetails.State?, fetches: Bool, here: CLLocation?) -> PlaceRow {
        switch state {
        case let .loaded(details)?:
            let distance = here.map { Self.distance($0.distance(from: CLLocation(latitude: details.latitude, longitude: details.longitude))) }
            let detail = [details.type, distance].compactMap { $0 }.joined(separator: " · ")
            let maps = details.mapsUrl.flatMap(URL.init(string:)) ?? googleMaps("search", ["query": details.name, "query_place_id": placeId])
            return (details.name, detail.isEmpty ? nil : detail, maps, googleMaps("dir", ["destination": details.name, "destination_place_id": placeId]))
        case .failed?:
            return (String(localized: "Place details unavailable"), nil, searchLink(placeId), directionsLink(placeId))
        case .loading?, nil:
            return (fetches ? String(localized: "Loading place…") : String(localized: "Place"), nil, searchLink(placeId), directionsLink(placeId))
        }
    }

    private static func pinned(_ point: GroupPoint, title: String, here: CLLocation?) -> String? {
        let name = point.name.flatMap { $0.isEmpty || $0 == title ? nil : $0 }
        let distance = here.map { Self.distance($0.distance(from: CLLocation(latitude: point.lat, longitude: point.lng))) }
        let detail = [name, distance].compactMap { $0 }.joined(separator: " · ")
        return detail.isEmpty ? nil : detail
    }

    private static func searchLink(_ placeId: String) -> URL? { googleMaps("search", ["query": placeId, "query_place_id": placeId]) }
    private static func directionsLink(_ placeId: String) -> URL? { googleMaps("dir", ["destination": placeId, "destination_place_id": placeId]) }

    private static func googleMaps(_ path: String, _ query: KeyValuePairs<String, String>) -> URL? {
        var components = URLComponents(string: "https://www.google.com/maps/\(path)/")
        components?.queryItems = [URLQueryItem(name: "api", value: "1")] + query.map { URLQueryItem(name: $0.key, value: $0.value) }
        return components?.url
    }

    private static func distance(_ meters: CLLocationDistance) -> String {
        Measurement(value: meters.rounded(), unit: UnitLength.meters).formatted(.measurement(width: .abbreviated, usage: .road))
    }
}
