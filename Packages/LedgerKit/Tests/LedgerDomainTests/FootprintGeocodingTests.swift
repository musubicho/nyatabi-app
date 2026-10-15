import Foundation
import LedgerDomain
import Testing

private final class GeocodingClock: @unchecked Sendable {
    private let lock = NSLock()
    private var time: TimeInterval = 0
    func now() -> TimeInterval { lock.withLock { time } }
    func advance(_ interval: TimeInterval) { lock.withLock { time += interval } }
}

private actor GeocodingProbe {
    var calls: [String] = []
    var starts: [TimeInterval] = []
    var active = 0
    var peak = 0
    func call(_ name: String) { calls.append(name) }
    func begin(_ time: TimeInterval) { active += 1; peak = max(peak, active); starts.append(time) }
    func end() { active -= 1 }
}

@Suite struct FootprintGeocodingTests {
    private func makeQueue(_ clock: GeocodingClock) -> FootprintGeocodingQueue<String> {
        FootprintGeocodingQueue(now: { clock.now() }, sleep: { clock.advance($0) })
    }

    @Test func localSuccessDoesNotContactTheServer() async {
        let clock = GeocodingClock(), probe = GeocodingProbe(), queue = makeQueue(clock)
        let result = await queue.resolve(key: "a", local: { await probe.call("local"); return "Kyoto" },
                                         fallback: { await probe.call("server"); return "Osaka" })
        #expect(result == "Kyoto")
        #expect(await probe.calls == ["local"])
    }

    @Test func missingLocalCityUsesTheServer() async {
        let clock = GeocodingClock(), probe = GeocodingProbe(), queue = makeQueue(clock)
        let result = await queue.resolve(key: "a", local: { await probe.call("local"); return nil },
                                         fallback: { await probe.call("server"); return "Kyoto" })
        #expect(result == "Kyoto")
        #expect(await probe.calls == ["local", "server"])
    }

    @Test func throttlingPausesOtherCoordinatesAndThenRecovers() async {
        let clock = GeocodingClock(), probe = GeocodingProbe(), queue = makeQueue(clock)
        _ = await queue.resolve(key: "a", local: { await probe.call("throttled"); throw FootprintGeocodingError.throttled }, fallback: { "fallback" })
        let duringPause = await queue.resolve(key: "b", local: { await probe.call("should-not-run"); return "local" }, fallback: { "fallback" })
        #expect(duringPause == "fallback")
        clock.advance(60)
        let recovered = await queue.resolve(key: "c", local: { await probe.call("recovered"); return "local" }, fallback: { nil })
        #expect(recovered == "local")
        #expect(await probe.calls == ["throttled", "recovered"])
    }

    @Test func repeatedThrottlingExtendsThePause() async {
        let clock = GeocodingClock(), probe = GeocodingProbe(), queue = makeQueue(clock)
        let throttled: FootprintGeocodingQueue<String>.Lookup = { await probe.call("throttled"); throw FootprintGeocodingError.throttled }
        _ = await queue.resolve(key: "a", local: throttled, fallback: { nil })
        clock.advance(60)
        _ = await queue.resolve(key: "b", local: throttled, fallback: { nil })
        clock.advance(60)
        _ = await queue.resolve(key: "c", local: { await probe.call("too-early"); return "local" }, fallback: { nil })
        clock.advance(60)
        _ = await queue.resolve(key: "d", local: { await probe.call("recovered"); return "local" }, fallback: { nil })
        #expect(await probe.calls == ["throttled", "throttled", "recovered"])
    }

    @Test func concurrentRequestsForOneCoordinateShareTheResult() async {
        let clock = GeocodingClock(), probe = GeocodingProbe(), queue = makeQueue(clock)
        let values = await withTaskGroup(of: String?.self) { group in
            for _ in 0..<10 {
                group.addTask {
                    await queue.resolve(key: "a", local: {
                        await probe.call("local")
                        try await Task.sleep(for: .milliseconds(10))
                        return "Kyoto"
                    }, fallback: { nil })
                }
            }
            var values: [String?] = []
            for await value in group { values.append(value) }
            return values
        }
        #expect(values.count == 10)
        #expect(values.allSatisfy { $0 == "Kyoto" })
        #expect(await probe.calls == ["local"])
    }

    @Test func differentCoordinatesAreSerializedAndSpaced() async {
        let clock = GeocodingClock(), probe = GeocodingProbe(), queue = makeQueue(clock)
        await withTaskGroup(of: Void.self) { group in
            for index in 0..<4 {
                group.addTask {
                    _ = await queue.resolve(key: "\(index)", local: {
                        await probe.begin(clock.now())
                        try await Task.sleep(for: .milliseconds(5))
                        await probe.end()
                        return "city"
                    }, fallback: { nil })
                }
            }
        }
        let starts = await probe.starts
        #expect(await probe.peak == 1)
        #expect(starts.count == 4)
        #expect(zip(starts, starts.dropFirst()).allSatisfy { $1 - $0 >= 2 })
    }

    @Test func unsuccessfulLookupsAreCachedBrieflyAndCanBeRetried() async {
        let clock = GeocodingClock(), probe = GeocodingProbe(), queue = makeQueue(clock)
        _ = await queue.resolve(key: "a", local: { await probe.call("local"); return nil }, fallback: { await probe.call("server"); return nil })
        _ = await queue.resolve(key: "a", local: { await probe.call("too-early"); return "city" }, fallback: { nil })
        #expect(await probe.calls == ["local", "server"])
        clock.advance(601)
        let result = await queue.resolve(key: "a", local: { await probe.call("retry"); return "city" }, fallback: { nil })
        #expect(result == "city")
        #expect(await probe.calls == ["local", "server", "retry"])
    }

    @Test func unavailableMapKitTemporarilyUsesTheServer() async {
        let clock = GeocodingClock(), probe = GeocodingProbe(), queue = makeQueue(clock)
        _ = await queue.resolve(key: "a", local: { throw FootprintGeocodingError.unavailable }, fallback: { "fallback" })
        _ = await queue.resolve(key: "b", local: { await probe.call("too-early"); return "city" }, fallback: { nil })
        clock.advance(31)
        _ = await queue.resolve(key: "c", local: { await probe.call("recovered"); return "city" }, fallback: { nil })
        #expect(await probe.calls == ["recovered"])
    }

    @Test func explicitRetryPreservesTheProvidersCooldown() async {
        let clock = GeocodingClock(), probe = GeocodingProbe(), queue = makeQueue(clock)
        _ = await queue.resolve(key: "a", local: { await probe.call("throttled"); throw FootprintGeocodingError.throttled }, fallback: { nil })
        await queue.retryFailures()
        let result = await queue.resolve(key: "a", local: { await probe.call("too-early"); return "local" }, fallback: { "server" })
        #expect(result == "server")
        #expect(await probe.calls == ["throttled"])
    }
}
