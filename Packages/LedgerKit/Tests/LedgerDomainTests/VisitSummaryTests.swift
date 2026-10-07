import Foundation
import LedgerDomain
import Testing

private let me = EntityID(), lin = EntityID()

private func visit(_ city: String, _ country: String, at seconds: TimeInterval, by actor: EntityID) -> Visit {
    let draft = VisitDraft(ledgerId: EntityID(rawValue: 1), countryCode: country, region: nil, city: city, latitude: 0, longitude: 0,
                           arrivedAt: Date(timeIntervalSince1970: seconds), timeZone: nil)
    return Visit(id: EntityID(), draft: draft, createdAt: Date(), version: 1, createdBy: actor)
}

@Test func citiesAreOrderedByTheEarliestArrivalAcrossCompanions() {
    let summary = VisitSummary([
        visit("京都市", "JP", at: 300, by: me),
        visit("京都市", "JP", at: 100, by: lin),
        visit("奈良市", "JP", at: 200, by: me),
        visit("Busan", "KR", at: 400, by: lin),
    ])
    #expect(summary.cities.map(\.city) == ["京都市", "奈良市", "Busan"])
    #expect(summary.cities[0].arrivedAt == Date(timeIntervalSince1970: 100))
    #expect(summary.cities[0].firstBy == lin)
    #expect(summary.cities[0].visitors == [me, lin])
    #expect(summary.countryCount == 2)
}

@Test func deletedVisitsAreLeftOut() {
    var gone = visit("京都市", "JP", at: 100, by: me)
    gone.deletedAt = Date()
    #expect(VisitSummary([gone]).cities.isEmpty)
}
