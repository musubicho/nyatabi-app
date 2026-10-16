import Foundation
import LedgerDomain
import Testing

private struct Writer {
    var data = Data()

    mutating func bytes(_ string: String) { data.append(contentsOf: Array(string.utf8)) }
    mutating func u8(_ value: UInt8) { data.append(value) }
    mutating func u16(_ value: UInt16) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
    mutating func u32(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
    mutating func f32(_ value: Float) { withUnsafeBytes(of: value.bitPattern.littleEndian) { data.append(contentsOf: $0) } }
    mutating func text(_ value: String) {
        u16(UInt16(value.utf8.count))
        bytes(value)
    }
}

@Test func mapShapesRoundTrip() {
    var writer = Writer()
    writer.bytes("NEB2")
    writer.u8(1)
    writer.u32(2)
    [135, 34, 136, 35, 135, 34, 136, 35].forEach { writer.f32(Float($0)) }
    let shapes = ShareMapData.shapes(writer.data)
    #expect(shapes.count == 1)
    #expect(shapes.first?.layer == .lake)
    #expect(shapes.first?.points == [SIMD2(135, 34), SIMD2(136, 35)])
    #expect(shapes.first?.maxLatitude == 35)
}

@Test func regionsRoundTrip() {
    var writer = Writer()
    writer.bytes("NER1")
    writer.u32(1)
    writer.text("JP-26")
    writer.u8(2)
    writer.text("en")
    writer.text("Kyoto")
    writer.text("ja")
    writer.text("京都府")
    writer.u32(1)
    writer.u32(3)
    [135, 35, 136, 35, 136, 36].forEach { writer.f32(Float($0)) }
    let regions = ShareMapData.regions(writer.data)
    #expect(regions.map(\.id) == ["JP-26"])
    #expect(regions.first?.name(for: "ja") == "京都府")
    #expect(regions.first?.rings.first?.count == 3)
    #expect(regions.first?.rings.first?.last == GeoPoint(latitude: 36, longitude: 136))
}

@Test func unknownFilesParseToNothing() {
    #expect(ShareMapData.shapes(Data("nope".utf8)).isEmpty)
    #expect(ShareMapData.regions(Data()).isEmpty)
}
