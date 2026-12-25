import Foundation
import LedgerDomain
import Testing

@Suite struct FootprintRecallTests {
    private func stay(_ minute: Double, latitude: Double, minutes: Double) -> FootprintAssessment {
        let point = TrackPoint(at: Date(timeIntervalSince1970: minute * 60), latitude: latitude, longitude: 121, accuracy: 10, source: .coarse)
        return FootprintAssessment(fix: FootprintFix(point), center: GeoPoint(latitude: latitude, longitude: 121), scene: .everyday, role: .routine,
                                   evidence: .stopped, staySeconds: minutes * 60)
    }

    private func window(_ from: Double, _ to: Double) -> DateInterval {
        DateInterval(start: Date(timeIntervalSince1970: from * 60), end: Date(timeIntervalSince1970: to * 60))
    }

    @Test func staysInTheWindowComeNewestFirstWithoutMoves() {
        let assessments = [stay(0, latitude: 31, minutes: 30), stay(40, latitude: 31.01, minutes: 0), stay(50, latitude: 31.02, minutes: 20),
                           stay(80, latitude: 31.03, minutes: 0), stay(90, latitude: 31.04, minutes: 45), stay(300, latitude: 31.05, minutes: 30)]
        let recall = FootprintTimeline.recall(assessments, in: window(20, 200))
        #expect(recall.stays.map(\.center.latitude) == [31.04, 31.02, 31])
        #expect(recall.stays.allSatisfy { $0.kind == .stay })
        #expect(!recall.more)
    }

    @Test func aLongWindowKeepsTheNewestStaysAndSaysMoreExist() {
        let assessments = (0..<25).flatMap { index in
            [stay(Double(index) * 100, latitude: 31 + Double(index) / 100, minutes: 30), stay(Double(index) * 100 + 40, latitude: 30, minutes: 0)]
        }
        let recall = FootprintTimeline.recall(assessments, in: window(0, 5_000), limit: 20)
        #expect(recall.stays.count == 20)
        #expect(recall.more)
        #expect(abs((recall.stays.first?.center.latitude ?? 0) - 31.24) < 1e-9)
    }
}
