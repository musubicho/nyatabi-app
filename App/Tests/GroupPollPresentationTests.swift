import CoreLocation
import LedgerDomain
import LedgerPersistence
import LedgerSync
import XCTest
@testable import Nyatabi

@MainActor
final class GroupPollPresentationTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_792_400_000)
    private let ledgerId = EntityID(rawValue: 7)
    private var people = GroupPeople()

    override func setUp() {
        let make = { (id: Int64, name: String) in
            Participant(id: EntityID(rawValue: id), ledgerId: EntityID(rawValue: 7), name: name, createdAt: Date(timeIntervalSince1970: 0), updatedAt: Date(timeIntervalSince1970: 0),
                        version: 1, createdBy: EntityID(rawValue: 1), updatedBy: EntityID(rawValue: 1))
        }
        let participants = [make(1, "Aki"), make(2, "Ben"), make(3, "Chie")]
        people = GroupPeople(participants: Dictionary(uniqueKeysWithValues: participants.map { ($0.id.description, $0) }), me: "1", claimed: ["1", "2"])
    }

    private func message(_ poll: GroupPoll?, sender: String = "1") -> GroupMessage {
        GroupMessage(id: EntityID(rawValue: 50), ledgerId: ledgerId, ordinal: 1, seq: 1, senderUserId: nil, senderDeviceId: EntityID(rawValue: 9),
                     senderParticipantId: sender, senderName: "Aki", kind: .poll, body: poll?.question ?? "", mentions: [], replyTo: nil, images: [],
                     reactions: [:], createdAt: now, editedAt: nil, deletedAt: nil, poll: poll)
    }

    private func poll(votes: [String: [String]] = [:], status: GroupPoll.Status = .open, result: GroupPoll.Result? = nil, owner: String = "1",
                      options: [GroupPoll.Option]? = nil, proxies: [String: String] = [:]) -> GroupPoll {
        GroupPoll(question: "Dinner?", multi: true, closesAt: now.addingTimeInterval(1800), owner: owner,
                  options: options ?? [.init(id: "o1", text: "Ramen", addedBy: owner), .init(id: "o2", text: "Sushi", addedBy: owner)],
                  votes: votes, proxies: proxies, status: status, result: result)
    }

    func testAnOpenPollShowsVotersMyChoiceAndWhoIsStillMissing() throws {
        let shown = try XCTUnwrap(GroupPollPresentation(message: message(poll(votes: ["o1": ["2"]])), people: people, now: now))
        XCTAssertEqual(shown.options.map(\.title), ["Ramen", "Sushi"])
        XCTAssertEqual(shown.options[0].voters.map(\.name), ["Ben"])
        XCTAssertEqual(shown.options[0].share, 0.5)
        XCTAssertFalse(shown.options[0].mine)
        XCTAssertEqual(shown.phase, .open)
        XCTAssertEqual(shown.progress, String(localized: "1/2 voted · waiting for you"))
        XCTAssertTrue(shown.canVote)

        let voted = try XCTUnwrap(GroupPollPresentation(message: message(poll(votes: ["o1": ["2", "1"]])), people: people, now: now))
        XCTAssertTrue(voted.options[0].mine)
        XCTAssertEqual(voted.progress, String(localized: "2/2 voted"))
    }

    func testAPastDeadlineOrClosedPollCannotBeVotedOn() throws {
        let late = try XCTUnwrap(GroupPollPresentation(message: message(poll()), people: people, now: now.addingTimeInterval(3600)))
        XCTAssertFalse(late.canVote)
        let closed = try XCTUnwrap(GroupPollPresentation(message: message(poll(votes: ["o2": ["1", "2"]], status: .closed,
                                                                                result: .init(winners: ["o2"], picked: nil, pickedBy: nil, random: false))),
                                                         people: people, now: now))
        XCTAssertEqual(closed.phase, .closed)
        XCTAssertEqual(closed.options.map(\.winner), [false, true])
        XCTAssertFalse(closed.canVote)
    }

    func testOnlyTheOwnerPicksBetweenTiedOptions() throws {
        let tied = poll(votes: ["o1": ["1"], "o2": ["2"]], status: .closed, result: .init(winners: ["o1", "o2"], picked: nil, pickedBy: nil, random: false))
        let mine = try XCTUnwrap(GroupPollPresentation(message: message(tied), people: people, now: now))
        XCTAssertEqual(mine.phase, .tied)
        XCTAssertEqual(mine.options.map(\.pickable), [true, true])
        XCTAssertEqual(mine.progress, String(localized: "It’s a tie. Pick one."))
        let theirs = try XCTUnwrap(GroupPollPresentation(message: message(poll(votes: tied.votes, status: .closed, result: tied.result, owner: "2"), sender: "2"),
                                                         people: people, now: now))
        XCTAssertEqual(theirs.options.map(\.pickable), [false, false])
        XCTAssertEqual(theirs.progress, String(localized: "It’s a tie. Waiting for Ben."))
    }

    func testPlaceOptionsUseLiveDetailsOrSayTheyAreUnavailable() throws {
        let options: [GroupPoll.Option] = [.init(id: "o1", place: .init(provider: "google", placeId: "G1"), addedBy: "agent"),
                                           .init(id: "o2", place: .init(provider: "google", placeId: "G2"), addedBy: "agent")]
        let details = GooglePlaceDetails(placeId: "G1", name: "Menya Hinata", type: "Ramen restaurant", latitude: 35, longitude: 135.7, mapsUrl: nil)
        let shown = try XCTUnwrap(GroupPollPresentation(message: message(poll(options: options), sender: GroupMessage.agentParticipantId), people: people, now: now,
                                                        places: ["G1": .loaded(details), "G2": .failed]))
        XCTAssertEqual(shown.options.map(\.title), ["Menya Hinata", String(localized: "Place details unavailable")])
        XCTAssertEqual(shown.options[0].detail, "Ramen restaurant")
        XCTAssertTrue(shown.showsGoogleAttribution)
        XCTAssertEqual(shown.options[0].directionsURL?.absoluteString, "https://www.google.com/maps/dir/?api=1&destination=Menya%20Hinata&destination_place_id=G1")
    }

    func testOnlyAProOwnerOfAMemberTextPollCanAskForPlaces() throws {
        XCTAssertTrue(try XCTUnwrap(GroupPollPresentation(message: message(poll()), people: people, now: now, isPro: true)).canAddPlaces)
        XCTAssertFalse(try XCTUnwrap(GroupPollPresentation(message: message(poll()), people: people, now: now, isPro: false)).canAddPlaces)
        XCTAssertFalse(try XCTUnwrap(GroupPollPresentation(message: message(poll(owner: "2"), sender: "2"), people: people, now: now, isPro: true)).canAddPlaces)
    }

    func testTheOwnerCanVoteForMembersWithoutTheApp() throws {
        let shown = try XCTUnwrap(GroupPollPresentation(message: message(poll(votes: ["o1": ["3"]], proxies: ["3": "1"])), people: people, now: now))
        XCTAssertEqual(shown.proxyTargets.map(\.name), ["Chie"])
        XCTAssertEqual(shown.options[0].voters.map(\.proxied), [true])
        let theirs = try XCTUnwrap(GroupPollPresentation(message: message(poll(owner: "2"), sender: "2"), people: people, now: now))
        XCTAssertTrue(theirs.proxyTargets.isEmpty)
    }

    func testPlaceOptionsOpenInGoogleMapsEvenWhenDetailsFail() throws {
        let options: [GroupPoll.Option] = [.init(id: "o1", place: .init(provider: "google", placeId: "G1"), addedBy: "agent"),
                                           .init(id: "o2", place: .init(provider: "google", placeId: "G2"), addedBy: "agent")]
        let details = GooglePlaceDetails(placeId: "G1", name: "Menya Hinata", type: nil, latitude: 35, longitude: 135.7, mapsUrl: "https://maps.google.com/?cid=1")
        let shown = try XCTUnwrap(GroupPollPresentation(message: message(poll(options: options), sender: GroupMessage.agentParticipantId), people: people, now: now,
                                                        places: ["G1": .loaded(details), "G2": .failed]))
        XCTAssertEqual(shown.options[0].mapsURL?.absoluteString, "https://maps.google.com/?cid=1")
        XCTAssertEqual(shown.options[1].mapsURL?.absoluteString, "https://www.google.com/maps/search/?api=1&query=G2&query_place_id=G2")
        XCTAssertEqual(shown.options[1].directionsURL?.absoluteString, "https://www.google.com/maps/dir/?api=1&destination=G2&destination_place_id=G2")
    }

    func testPlaceDetailsAreFetchedOnlyForOpenPollsAndPollsClosedWithinTwelveHours() throws {
        let options: [GroupPoll.Option] = [.init(id: "o1", place: .init(provider: "google", placeId: "G1"), addedBy: "agent"),
                                           .init(id: "o2", text: "Ramen", addedBy: "1")]
        var old = poll(status: .closed, options: options)
        old.closedAt = now.addingTimeInterval(-13 * 3600)
        var recent = old
        recent.closedAt = now.addingTimeInterval(-11 * 3600)
        XCTAssertTrue(GroupPollPresentation.fetchesPlaces(poll(options: options), now: now))
        XCTAssertTrue(GroupPollPresentation.fetchesPlaces(recent, now: now))
        XCTAssertFalse(GroupPollPresentation.fetchesPlaces(old, now: now))
        let shown = try XCTUnwrap(GroupPollPresentation(message: message(old), people: people, now: now))
        XCTAssertEqual(shown.options[0].title, String(localized: "Place"))
        XCTAssertNotNil(shown.options[0].mapsURL)
    }

    func testARecalledPollHasNoPresentation() {
        XCTAssertNil(GroupPollPresentation(message: message(nil), people: people, now: now))
    }

    func testAPinnedApplePlaceShowsItsNameAndDistanceAndOpensInAppleMaps() throws {
        let ichiran = GroupPoint(lat: 35.6595, lng: 139.7005, name: "Ichiran Shibuya", providerId: "I1", provider: "apple")
        let options: [GroupPoll.Option] = [.init(id: "o1", text: "Ramen", point: ichiran, addedBy: "1"), .init(id: "o2", text: "Sushi", addedBy: "1")]
        let here = CLLocation(latitude: 35.6580, longitude: 139.7016)
        let shown = try XCTUnwrap(GroupPollPresentation(message: message(poll(options: options)), people: people, now: now, here: here))
        XCTAssertEqual(shown.options[0].title, "Ramen")
        XCTAssertTrue(shown.options[0].detail?.hasPrefix("Ichiran Shibuya · ") ?? false, shown.options[0].detail ?? "nil")
        XCTAssertEqual(shown.options[0].point, ichiran)
        XCTAssertTrue(shown.options[0].hasMap)
        XCTAssertNil(shown.options[0].mapsURL)
        XCTAssertFalse(shown.options[1].hasMap)
        XCTAssertFalse(shown.showsGoogleAttribution)

        let named = [GroupPoll.Option(id: "o1", text: "Ichiran Shibuya", point: ichiran, addedBy: "1"), options[1]]
        let same = try XCTUnwrap(GroupPollPresentation(message: message(poll(options: named)), people: people, now: now))
        XCTAssertNil(same.options[0].detail)
    }
}
