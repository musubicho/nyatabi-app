import LedgerDomain
import XCTest
@testable import Nyatabi

@MainActor
final class FootprintShareModelTests: XCTestCase {
    @MainActor private final class Gate {
        private var waiting: [Bool: CheckedContinuation<Void, Never>] = [:]

        func wait(_ key: Bool) async {
            await withCheckedContinuation { waiting[key] = $0 }
        }

        func reached(_ key: Bool) async {
            while waiting[key] == nil { await Task.yield() }
        }

        func open(_ key: Bool) {
            waiting.removeValue(forKey: key)?.resume()
        }
    }

    private func scene(_ detail: String) -> FootprintShareScene {
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        let points = (0..<20).map { TrackPoint(at: start.addingTimeInterval(Double($0) * 60), latitude: 35 + Double($0) * 0.002, longitude: 135.76,
                                               accuracy: 10, source: .fine) }
        return FootprintShareScene(kind: .range, title: "T", detail: detail, points: points, stamps: [], zones: [], visited: [],
                                   timeZone: .current, regionCountry: nil)
    }

    private func model(_ gate: Gate) -> FootprintShareModel {
        FootprintShareModel(source: .range(DateInterval(start: .distantPast, end: .distantFuture), title: "T")) { [unowned self] _, _, everyday in
            await gate.wait(everyday)
            return scene(everyday ? "everyday" : "trips")
        }
    }

    func testAnOlderSceneLoadFinishingLastDoesNotWin() async {
        let gate = Gate(), model = model(gate)
        model.includeEveryday = true
        let on = Task { await model.loadScene() }
        await gate.reached(true)
        model.includeEveryday = false
        let off = Task { await model.loadScene() }
        await gate.reached(false)
        gate.open(false)
        await off.value
        gate.open(true)
        await on.value
        XCTAssertEqual(model.scene?.detail, "trips")
    }

    func testSharingWaitsForARenderOfTheCurrentSettings() async {
        let gate = Gate(), model = model(gate)
        let first = Task { await model.loadScene() }
        await gate.reached(false)
        gate.open(false)
        await first.value
        await model.render()
        XCTAssertTrue(model.canShare)

        model.options.hidePrivate = false
        XCTAssertFalse(model.canShare)
        await model.render()
        XCTAssertTrue(model.canShare)

        model.includeEveryday = true
        let reload = Task { await model.loadScene() }
        await gate.reached(true)
        XCTAssertFalse(model.canShare)
        gate.open(true)
        await reload.value
        XCTAssertFalse(model.canShare)
        await model.render()
        XCTAssertTrue(model.canShare)
    }
}
