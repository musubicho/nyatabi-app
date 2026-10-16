import CoreGraphics
import LedgerDomain
import Testing

private func peak(_ size: Int, height: Double) -> [Double] {
    (0..<size * size).map { $0 == (size / 2) * size + size / 2 ? height : 0 }
}

@Test func aSinglePeakGivesOneClosedRing() {
    let lines = ContourTracer.lines(peak(5, height: 10), width: 5, height: 5, level: 5)
    #expect(lines.count == 1)
    let ring = try! #require(lines.first)
    #expect(ring.count == 5)
    #expect(ring.first == ring.last)
    #expect(ring.allSatisfy { abs($0.x - 2) <= 0.5 && abs($0.y - 2) <= 0.5 })
}

@Test func flatGroundHasNoContours() {
    #expect(ContourTracer.lines(Array(repeating: 3, count: 16), width: 4, height: 4, level: 5).isEmpty)
}

@Test func aLevelAboveThePeakHasNoContours() {
    #expect(ContourTracer.lines(peak(5, height: 10), width: 5, height: 5, level: 20).isEmpty)
}

@Test func aSlopeGivesOneOpenLineAcrossTheGrid() {
    let grid = (0..<16).map { Double($0 % 4) * 10 }
    let lines = ContourTracer.lines(grid, width: 4, height: 4, level: 15)
    #expect(lines.count == 1)
    #expect(lines.first?.count == 4)
    #expect(lines.first?.allSatisfy { abs($0.x - 1.5) < 0.001 } == true)
}

@Test func aMismatchedGridIsIgnored() {
    #expect(ContourTracer.lines([1, 2, 3], width: 2, height: 2, level: 1.5).isEmpty)
}

@Test func tracingManyLevelsAtOnceMatchesTracingEachLevel() {
    let size = 24
    let grid = (0..<size * size).map { index -> Double in
        let x = Double(index % size) - 11.5, y = Double(index / size) - 11.5
        return 400 - (x * x + y * y) + Double(index % 7)
    }
    let levels: [Double] = [50, 150, 250, 350]
    let together = ContourTracer.lines(grid, width: size, height: size, levels: levels)
    #expect(together.count == levels.count)
    for (level, lines) in zip(levels, together) {
        let alone = ContourTracer.lines(grid, width: size, height: size, level: level)
        let points = { (lines: [[CGPoint]]) -> Set<String> in Set(lines.flatMap { $0 }.map { "\($0.x),\($0.y)" }) }
        #expect(lines.map(\.count).sorted() == alone.map(\.count).sorted())
        #expect(points(lines) == points(alone))
    }
}
