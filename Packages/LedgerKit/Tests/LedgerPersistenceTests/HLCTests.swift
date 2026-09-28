import Foundation
import LedgerPersistence
import Testing

private let device = UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!
private func at(_ ms: Int64) -> Date { Date(timeIntervalSince1970: Double(ms) / 1000) }

@Test func hlcFormatSortsLexicographically() {
    var clock = HybridClock()
    let id = clock.tick(now: at(1_700_000_000_123), device: device)
    #expect(id.id == "1700000000123-0000-00000000-0000-0000-0000-00000000000A")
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
    let remote = HLC(physicalMs: 600_000, counter: 7, deviceId: UUID())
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
    #expect(HLC("1700000000123-zzzz-00000000-0000-0000-0000-00000000000A") == nil)
}
