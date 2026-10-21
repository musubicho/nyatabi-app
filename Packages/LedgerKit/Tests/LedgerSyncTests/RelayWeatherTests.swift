import Foundation
import LedgerDomain
@testable import LedgerSync
import Testing

@Test func theAccountCarriesWeatherRemindersAndThePutStoresThem() async throws {
    let relay = FakeRelay()
    let phone = try await SyncDevice(relay)
    let (_, account) = try await phone.signIn("alice")
    #expect(account.weatherReminders)
    #expect(try await phone.client.setWeatherReminders(false) == false)
    #expect(try await phone.client.account()?.weatherReminders == false)
}

@Test func anAccountFromAnOlderServerHasWeatherRemindersOn() throws {
    let account = try JSONDecoder().decode(RelayAccount.self, from: Data(#"{"userId":"u","deviceIds":[],"ledgerIds":[],"cloudSync":false,"groupSuggestions":null,"cloudAI":false}"#.utf8))
    #expect(account.weatherReminders)
}

@Test func pullsOpenNoticesAndSettlesThemOnce() async throws {
    let relay = FakeRelay()
    let phone = try await SyncDevice(relay)
    _ = try await phone.signIn("alice")
    let notice = WeatherNotice(id: "4f6c1d2e-0000-4000-8000-000000000001", ledgerId: EntityID(rawValue: 12), planId: EntityID(rawValue: 34), alternativeId: nil,
                               planTitle: "古宇利岛", alternativeTitle: nil, localDate: "2026-10-23",
                               windowStart: Date(timeIntervalSince1970: 1_792_731_600), windowEnd: Date(timeIntervalSince1970: 1_792_742_400), severity: 2)
    relay.notices = [notice]
    #expect(try await phone.client.proactiveNotices() == [notice])
    #expect(try await phone.client.resolveNotice(id: notice.id, resolution: "applied") == NoticeResolution(resolution: "applied", won: true))
    #expect(try await phone.client.resolveNotice(id: notice.id, resolution: "dismissed") == NoticeResolution(resolution: "applied", won: false))
    #expect(try await phone.client.proactiveNotices().first?.resolution == "applied")
    relay.extraNoticeRows = [["id": "broken", "ledgerId": "12"]]
    #expect(try await phone.client.proactiveNotices().map(\.id) == [notice.id])
}
