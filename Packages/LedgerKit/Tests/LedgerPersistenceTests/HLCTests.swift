import Foundation
import LedgerDomain
import LedgerPersistence
import Testing

private let device = EntityID(rawValue: 10)
private func at(_ ms: Int64) -> Date { Date(timeIntervalSince1970: Double(ms) / 1000) }

@Test func hlcFormatSortsLexicographically() {
    var clock = HybridClock()
    let id = clock.tick(now: at(1_700_000_000_123), device: device)
    #expect(id.id == "1700000000123-0000-10")
    #expect(HLC(id.id) == id)
}

@Test func hlcTicksWithinSameMillisecondIncrementCounter() {
    var clock = HybridClock()
    let a = clock.tick(now: at(1000), device: device)
    let b = clock.tick(now: at(1000), device: device)
    #expect(b.physicalMs == 1000 && b.counter == 1)
    #expect(a.id < b.id)
}

@Test func hlcStaysMonotonicWhenWallClockGoesBackwards() {
    var clock = HybridClock()
    let a = clock.tick(now: at(5000), device: device)
    let b = clock.tick(now: at(1000), device: device)
    #expect(a.id < b.id)
    #expect(b.physicalMs == 5000)
}

@Test func hlcOrdersAfterObservedRemoteEvenWithSlowClock() {
    var clock = HybridClock()
    let remote = HLC(physicalMs: 600_000, counter: 7, deviceId: EntityID())
    clock.observe(remote, now: at(1000))
    let local = clock.tick(now: at(1000), device: device)
    #expect(local.id > remote.id)
}

@Test func hlcCounterOverflowCarriesIntoPhysical() {
    var clock = HybridClock(physicalMs: 1000, counter: 0xFFFF)
    let id = clock.tick(now: at(1000), device: device)
    #expect(id.physicalMs == 1001 && id.counter == 0)
}

@Test func hlcRejectsMalformedIds() {
    #expect(HLC("nonsense") == nil)
    #expect(HLC("1700000000123-zzzz-10") == nil)
    #expect(HLC("1700000000123-0000-8D6A3F5E-0B1C-4A7E-9D2F-1E2D3C4B5A69") == nil)
}
