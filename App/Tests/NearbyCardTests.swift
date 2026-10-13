import Foundation
import LedgerDomain
import LedgerPersistence
@testable import Nyatabi
import Testing

private func card(_ json: String) throws -> NearbyCard { try #require(NearbyCard.decode(json)) }
private let places = #"""
[{"ref":1,"placeId":"A","name":"A","distanceM":300,"rating":4.2,"reviewCount":40,"openNow":true,"url":"https://maps.google.com/?cid=1"},
 {"ref":2,"placeId":"B","name":"B","distanceM":600,"rating":4.7,"reviewCount":12,"openNow":false,"url":"https://maps.google.com/?cid=2"},
 {"ref":3,"placeId":"C","name":"C","distanceM":1400,"rating":4.9,"reviewCount":900,"openNow":true},
 {"ref":4,"placeId":"D","name":"D","distanceM":200},
 {"ref":5,"placeId":"E","name":"E","distanceM":500,"rating":4.8,"reviewCount":300}]
"""#

@Test func liteListsEverySourceOfTheGroundedSummaryInRefOrderWhateverTheReplyCites() throws {
    let lite = try card(#"{"status":"ok","backend":"lite","query":"cafe","summary":"Quiet at [2].","eligible":[1,2,4,5],"cited":[2],"places":\#(places)}"#)
    #expect(lite.shown.map(\.ref) == [1, 2, 3, 4, 5])
    #expect(lite.summary == "Quiet at [2].")
}

@Test func structuredResultsShowAtMostThreeEligiblePlacesWhenTheReplyCitesNone() throws {
    let result = try card(#"{"status":"ok","backend":"places","query":"ramen","eligible":[5,2,1,4],"cited":[],"places":\#(places)}"#)
    #expect(result.shown.map(\.ref) == [5, 2, 1])
}

@Test func anEmptyStrictResultCountsEachConditionWithinTheRadius() throws {
    let result = try card(#"{"status":"ok","backend":"places","query":"ramen","eligible":[],"conditions":{"minRating":4.5,"minReviews":100,"openNow":true},"places":\#(places)}"#)
    #expect(result.isEmpty)
    #expect(result.conditionCounts.map(\.count) == [4, 2, 1, 1])
}

@Test func theDraftCostFollowsTheToolArguments() {
    #expect(NearbyCard.draftCost(#"{"query":"cafe","need":"recommend"}"#) == 7)
    #expect(NearbyCard.draftCost(#"{"query":"cafe","need":"recommend","openNow":true}"#) == 35)
    #expect(NearbyCard.draftCost(#"{"query":"7-Eleven","need":"lookup"}"#) == 0)
    #expect(NearbyCard.draftCost(#"{"query":"caf"#) == nil)
}

@Test func aCardWaitsForTheReplyOnlyWhileItsRunStreamsAndBeforeCitationsAreSettled() {
    let fresh = Message.draft(conversationId: EntityID(), kind: .nearbyResult, payload: #"{"status":"ok","backend":"lite","eligible":[1]}"#, targetLedgerId: nil)
    let settled = Message.draft(conversationId: EntityID(), kind: .nearbyResult, payload: #"{"status":"ok","backend":"lite","eligible":[1],"cited":[]}"#,
                                targetLedgerId: nil)
    #expect(NearbyCard.waitsForReply(fresh, streaming: true))
    #expect(!NearbyCard.waitsForReply(fresh, streaming: false))
    #expect(!NearbyCard.waitsForReply(settled, streaming: true))
}
