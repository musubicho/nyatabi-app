import Darwin
import Foundation
import LedgerDomain
import Testing

private struct ClassificationCase {
    var name: String
    var input: FootprintAnalysisInput
    var scene: FootprintScene
    var ask: Bool
}

private func calibrationStop(_ day: Int, latitude: Double = 31, step: Int = 30) -> [TrackPoint] {
    stride(from: 0, through: 480, by: step).map {
        TrackPoint(at: Date(timeIntervalSince1970: Double(day * 86_400 + $0 * 60)), latitude: latitude, longitude: 121,
                   accuracy: 10, source: .imported, segmentID: "\(day)-\(latitude)")
    }
}

private func calibrationCases() -> [ClassificationCase] {
    let daily = stride(from: 0, through: 39, by: 3).flatMap { calibrationStop($0) }
    let hotel = (0..<7).flatMap { calibrationStop($0, latitude: 35) }
    let declared = Dictionary(uniqueKeysWithValues: hotel.map { (FootprintFix($0), FootprintContext.trip) })
    let commute = (daily + stride(from: 1, through: 40, by: 3).flatMap { calibrationStop($0, latitude: 32) }).sorted { $0.at < $1.at }
    let sparse = [calibrationStop(0).first, calibrationStop(0).last].compactMap(\.self)
    let noisy = daily.enumerated().map { index, sample in
        var point = sample
        point.longitude += index.isMultiple(of: 2) ? -0.001 : 0.001
        point.accuracy = 150
        return point
    }
    return [
        ClassificationCase(name: "daily", input: FootprintAnalysisInput(points: daily), scene: .everyday, ask: false),
        ClassificationCase(name: "daily-with-position-noise", input: FootprintAnalysisInput(points: noisy), scene: .everyday, ask: false),
        ClassificationCase(name: "distant-trip", input: FootprintAnalysisInput(points: daily + calibrationStop(40, latitude: 35)), scene: .trip, ask: false),
        ClassificationCase(name: "regional-trip-67km", input: FootprintAnalysisInput(points: daily + calibrationStop(40, latitude: 31.6)), scene: .trip, ask: false),
        ClassificationCase(name: "commute", input: FootprintAnalysisInput(points: commute), scene: .everyday, ask: false),
        ClassificationCase(name: "hotel-only", input: FootprintAnalysisInput(points: hotel), scene: .uncertain, ask: true),
        ClassificationCase(name: "declared-trip", input: FootprintAnalysisInput(points: hotel, contexts: declared), scene: .trip, ask: false),
        ClassificationCase(name: "sparse", input: FootprintAnalysisInput(points: sparse), scene: .uncertain, ask: false),
    ]
}

@Test func compareFootprintThresholdsOnLabeledSyntheticScenarios() throws {
    var rows: [[String: Any]] = []
    for radius in [150.0, 200, 300] {
        for window in [30.0, 60, 90] {
            for travel in [30_000.0, 50_000, 80_000] {
                for sample in calibrationCases() {
                    let result = try FootprintClassifier.analyze(sample.input, parameters: .init(radius: radius, windowDays: window, travelMeters: travel))
                    let last = try #require(result.last)
                    let ask = last.scene == .uncertain && [.temporary, .visit].contains(last.role)
                    let residenceError = sample.name == "hotel-only" && result.contains { $0.role == .residence }
                    #expect(!residenceError)
                    if radius == 200, window == 60, travel == 50_000 {
                        #expect(last.scene == sample.scene)
                        #expect(ask == sample.ask)
                    }
                    rows.append(["radius": radius, "windowDays": window, "travelMeters": travel, "case": sample.name,
                                 "expected": sample.scene.rawValue, "actual": last.scene.rawValue, "role": last.role.rawValue,
                                 "correct": sample.scene == last.scene, "ask": ask, "expectedAsk": sample.ask,
                                 "residenceError": residenceError])
                }
            }
        }
    }
    let data = try JSONSerialization.data(withJSONObject: rows, options: [.sortedKeys])
    print("FOOTPRINT_CALIBRATION " + String(decoding: data, as: UTF8.self))
}

@Test func classifyALongHistoryWithoutMainThreadWork() throws {
    let points = (0..<220).flatMap { calibrationStop($0, step: 1) }
    let start = Date()
    let result = try FootprintClassifier.analyze(FootprintAnalysisInput(points: points))
    let seconds = Date().timeIntervalSince(start)
    #expect(result.count == points.count)
    #expect(result.last?.scene == .everyday)
    var usage = rusage()
    let status = getrusage(RUSAGE_SELF, &usage)
    let row: [String: Any] = ["points": points.count, "seconds": seconds, "testProcessPeakBytes": status == 0 ? usage.ru_maxrss : 0,
                              "algorithmVersion": FootprintClassifier.version]
    print("FOOTPRINT_PERFORMANCE " + String(decoding: try JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]), as: UTF8.self))
}

@Test func missingImportedAccuracyIsNotAnOvernightObservation() throws {
    let xml = """
    <gpx><trk><trkseg>
    <trkpt lat="31" lon="121"><time>2025-01-01T00:00:00Z</time></trkpt>
    <trkpt lat="31" lon="121"><time>2025-01-01T00:20:00Z</time></trkpt>
    <trkpt lat="31" lon="121"><time>2025-01-01T00:40:00Z</time></trkpt>
    </trkseg></trk></gpx>
    """
    let points = try FootprintImport.parse(Data(xml.utf8), fileName: "stop.gpx")
    #expect(points.allSatisfy { $0.accuracy < 0 })
    let result = try FootprintClassifier.analyze(FootprintAnalysisInput(points: points, timeZones: ["31.00,121.00": "GMT"]))
    #expect(result.first?.role == .visit)
    #expect(result.reduce(0) { $0 + $1.staySeconds } == 40 * 60)
}
