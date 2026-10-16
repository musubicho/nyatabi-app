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
