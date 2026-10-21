import LedgerDomain
import LedgerPersistence
import UIKit

@MainActor enum DebugWeatherCards {
    static func make() throws -> ChatViewController {
        let store = try LedgerStore.inMemory()
        var (ledger, _) = try store.createLedger(name: "Okinawa", currency: "JPY", startsOn: "2026-10-22", endsOn: "2026-10-25", myName: "Tester")
        ledger.timeZone = "Asia/Tokyo"
        let island = try store.createPlan(PlanDraft(ledgerId: ledger.id, kind: .sight, title: "Kouri Island", startDate: "2026-10-23", startTime: "14:00",
                                                    endDate: "2026-10-23", endTime: "17:00"))
        var backup = island.draft
        backup.title = "Churaumi Aquarium"
        let aquarium = try store.addPlanAlternative(planId: island.id, backup, place: nil, endPlace: nil)
        let market = try store.createPlan(PlanDraft(ledgerId: ledger.id, kind: .sight, title: "Makishi Market", startDate: "2026-10-24", startTime: "10:00",
                                                    endDate: "2026-10-24", endTime: "12:00"))
        let start = Date(timeIntervalSince1970: 1_792_731_600)
        try store.adoptWeatherNotices([
            WeatherNotice(id: UUID().uuidString.lowercased(), ledgerId: ledger.id, planId: island.id, alternativeId: aquarium.id, planTitle: island.title,
                          alternativeTitle: aquarium.title, localDate: "2026-10-23", windowStart: start, windowEnd: start.addingTimeInterval(10_800), severity: 1,
                          timeZone: "Asia/Tokyo", planStart: start, hours: hours(from: start.addingTimeInterval(-7200), [0.1, 0.3, 0.7, 0.8, 0.8, 0.4, 0.2])),
            WeatherNotice(id: UUID().uuidString.lowercased(), ledgerId: ledger.id, planId: market.id, alternativeId: nil, planTitle: market.title,
                          alternativeTitle: nil, localDate: "2026-10-24", windowStart: start.addingTimeInterval(72_000), windowEnd: start.addingTimeInterval(79_200),
                          severity: 2, source: .qweather, timeZone: "Asia/Tokyo", planStart: start.addingTimeInterval(72_000),
                          hours: hours(from: start.addingTimeInterval(64_800), [0.2, 0.5, 0.9, 0.85, 0.6, 0.3])),
        ])
        let session = ChatSession(fakeConversation: try store.openConversation(ledgerId: ledger.id), scope: .ledger(ledger), reply: "", store: store)
        return ChatViewController(session: session)
    }

    private static func hours(from start: Date, _ chances: [Double]) -> [WeatherHour] {
        chances.enumerated().map { WeatherHour(start: start.addingTimeInterval(Double($0.offset) * 3600), chance: $0.element) }
    }
}
