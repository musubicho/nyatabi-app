import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import Testing

private struct Trip {
    let store: LedgerStore
    let ledger: Ledger
    let island: Plan
    let aquarium: PlanAlternative
}

private func trip() throws -> Trip {
    let store = try LedgerStore.inMemory()
    let (ledger, _) = try store.createLedger(name: "冲绳", currency: "JPY", startsOn: "2026-10-22", endsOn: "2026-10-25", myName: "innei")
    let island = try store.createPlan(PlanDraft(ledgerId: ledger.id, kind: .sight, title: "古宇利岛", startDate: "2026-10-23", startTime: "14:00", endDate: "2026-10-23", endTime: "17:00"))
    var draft = island.draft
    draft.title = "美丽海水族馆"
    let aquarium = try store.addPlanAlternative(planId: island.id, draft, place: nil, endPlace: nil)
    return Trip(store: store, ledger: ledger, island: island, aquarium: aquarium)
}

private func notice(_ trip: Trip, id: String = "4f6c1d2e-0000-4000-8000-000000000001", alternative: Bool = true, resolution: String? = nil) -> WeatherNotice {
    WeatherNotice(id: id, ledgerId: trip.ledger.id, planId: trip.island.id, alternativeId: alternative ? trip.aquarium.id : nil, planTitle: "古宇利岛",
                  alternativeTitle: alternative ? "美丽海水族馆" : nil, localDate: "2026-10-23",
                  windowStart: Date(timeIntervalSince1970: 1_792_731_600), windowEnd: Date(timeIntervalSince1970: 1_792_742_400), severity: 1, resolution: resolution)
}

private func cards(_ trip: Trip) throws -> [Message] {
    let conversation = try trip.store.openConversation(ledgerId: trip.ledger.id)
    return try trip.store.writer.read { try Message.filter(Column("conversationId") == conversation.id.description && Column("kind") == "weatherNotice").fetchAll($0) }
}

@Test func aNoticeBecomesOnePendingCardInTheTripChat() throws {
    let trip = try trip()
    let added = try trip.store.adoptWeatherNotices([notice(trip)])
    #expect(try trip.store.adoptWeatherNotices([notice(trip)]).isEmpty)
    let card = try #require(try cards(trip).first)
    #expect(added == [card.id])
    #expect(try cards(trip).count == 1)
    #expect(card.proposalState == .pending)
    #expect(try WeatherNotice.decode(#require(card.payload)) == notice(trip))
}

@Test func noticesForTripsThisPhoneDoesNotHaveAreSkipped() throws {
    let trip = try trip()
    var stranger = notice(trip)
    stranger.ledgerId = EntityID()
    #expect(try trip.store.adoptWeatherNotices([stranger]).isEmpty)
    #expect(try trip.store.adoptWeatherNotices([notice(trip, resolution: "applied")]).isEmpty)
    #expect(try cards(trip).isEmpty)
}

@Test func aNoticeSettledOnAnotherPhoneClosesTheCard() throws {
    let trip = try trip()
    try trip.store.adoptWeatherNotices([notice(trip)])
    try trip.store.adoptWeatherNotices([notice(trip, resolution: "dismissed")])
    #expect(try cards(trip).first?.proposalState == .dismissed)
}

@Test func acceptingSwitchesToTheBackupForRain() throws {
    let trip = try trip()
    try trip.store.adoptWeatherNotices([notice(trip)])
    let card = try #require(try cards(trip).first)
    try trip.store.acceptWeatherNotice(messageId: card.id)
    #expect(try trip.store.writer.read { try Plan.fetchOne($0, key: trip.island.id.description)?.title } == "美丽海水族馆")
    let swapped = try #require(try trip.store.writer.read { try LedgerStore.fetchPlanAlternatives($0, ledgerId: trip.ledger.id) }.first)
    #expect(swapped.title == "古宇利岛" && swapped.swapReason == .rain)
    #expect(try cards(trip).first?.proposalState == .accepted)
    #expect(throws: ProposalError.notPending(.weatherCard)) { try trip.store.acceptWeatherNotice(messageId: card.id) }
}

@Test func aNoticeWhoseBackupIsGoneCannotSwitch() throws {
    let trip = try trip()
    try trip.store.adoptWeatherNotices([notice(trip)])
    try trip.store.deletePlanAlternative(id: trip.aquarium.id)
    let card = try #require(try cards(trip).first)
    #expect(throws: PlanError.notFound(.alternative)) { try trip.store.acceptWeatherNotice(messageId: card.id) }
    #expect(try cards(trip).first?.proposalState == .pending)
}

@Test func noticesDecodeFromTheServer() throws {
    let json = #"{"id":"4f6c1d2e-0000-4000-8000-000000000001","ledgerId":"12","planId":"34","alternativeId":null,"kind":"weather","slot":"night","localDate":"2026-10-23","severity":2,"planTitle":"古宇利岛","alternativeTitle":null,"resolution":null,"source":"another","windowStart":1792731600000,"windowEnd":1792742400000,"sentAt":1792700000000}"#
    let decoded = try JSONDecoder().decode(WeatherNotice.self, from: Data(json.utf8))
    #expect(decoded.ledgerId == EntityID(rawValue: 12) && decoded.planId == EntityID(rawValue: 34) && decoded.alternativeId == nil)
    #expect(decoded.windowStart == Date(timeIntervalSince1970: 1_792_731_600) && decoded.severity == 2 && decoded.source == WeatherNotice.Source(rawValue: "another"))
    let older = json.replacingOccurrences(of: #","source":"another""#, with: "")
    #expect(try JSONDecoder().decode(WeatherNotice.self, from: Data(older.utf8)).source == .weatherkit)
}

@Test func acceptingAfterAManualSwitchKeepsTheBackupInPlace() throws {
    let trip = try trip()
    try trip.store.adoptWeatherNotices([notice(trip)])
    try trip.store.swapPlanAlternative(id: trip.aquarium.id, reason: nil)
    let card = try #require(try cards(trip).first)
    try trip.store.acceptWeatherNotice(messageId: card.id)
    #expect(try trip.store.writer.read { try Plan.fetchOne($0, key: trip.island.id.description)?.title } == "美丽海水族馆")
    #expect(try cards(trip).first?.proposalState == .accepted)
}

@Test func aSecondCardForTheSameRainDoesNotSwapBack() throws {
    let trip = try trip()
    #expect(try trip.store.switchForWeather(notice(trip)))
    #expect(try trip.store.switchForWeather(notice(trip)) == false)
    #expect(try trip.store.writer.read { try Plan.fetchOne($0, key: trip.island.id.description)?.title } == "美丽海水族馆")
}

@Test func aBackupThatChangedSinceTheNoticeIsNotSwapped() throws {
    let trip = try trip()
    var renamed = trip.aquarium.draft
    renamed.title = "国际通"
    try trip.store.updatePlanAlternative(id: trip.aquarium.id, renamed, place: nil, endPlace: nil)
    #expect(throws: PlanError.notFound(.alternative)) { try trip.store.switchForWeather(notice(trip)) }
    #expect(try trip.store.writer.read { try Plan.fetchOne($0, key: trip.island.id.description)?.title } == "古宇利岛")
}

@Test func noticesCarryTheirClockAndTheHourlyRainChance() throws {
    let json = #"{"id":"n1","ledgerId":"12","planId":"34","alternativeId":"35","planTitle":"古宇利岛","alternativeTitle":"美丽海水族馆","localDate":"2026-10-23","severity":1,"source":"weatherkit","timeZone":"Asia/Tokyo","planStart":1792731600000,"hours":[{"start":1792724400000,"chance":0.3},{"start":1792728000000,"chance":0.8}],"windowStart":1792731600000,"windowEnd":1792742400000}"#
    let decoded = try JSONDecoder().decode(WeatherNotice.self, from: Data(json.utf8))
    #expect(decoded.timeZone == "Asia/Tokyo" && decoded.planStart == Date(timeIntervalSince1970: 1_792_731_600))
    #expect(decoded.hours == [WeatherHour(start: Date(timeIntervalSince1970: 1_792_724_400), chance: 0.3), WeatherHour(start: Date(timeIntervalSince1970: 1_792_728_000), chance: 0.8)])
    #expect(try WeatherNotice.decode(decoded.payload) == decoded)
}

@Test func noticesFromOtherServersDecodeLeniently() throws {
    let json = #"{"id":"n1","ledgerId":"12","planId":"34","planTitle":"古宇利岛","localDate":"2026-10-23","severity":1,"source":"metno","hours":[{"start":"soon"},{"start":1792728000000,"chance":0.8}],"windowStart":1792731600000,"windowEnd":1792742400000}"#
    let decoded = try JSONDecoder().decode(WeatherNotice.self, from: Data(json.utf8))
    #expect(decoded.source.rawValue == "metno" && decoded.timeZone == nil && decoded.planStart == nil)
    #expect(decoded.hours == [WeatherHour(start: Date(timeIntervalSince1970: 1_792_728_000), chance: 0.8)])
}
