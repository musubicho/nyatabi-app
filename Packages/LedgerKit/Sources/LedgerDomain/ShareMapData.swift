import Foundation

public struct ShareMapShape: Sendable {
    public enum Layer: UInt8, Sendable { case land, lake, river }

    public var layer: Layer
    public var minLongitude: Float
    public var minLatitude: Float
    public var maxLongitude: Float
    public var maxLatitude: Float
    public var points: [SIMD2<Float>]

    public func overlaps(minLatitude south: Double, minLongitude west: Double, maxLatitude north: Double, maxLongitude east: Double) -> Bool {
        Double(maxLongitude) >= west && Double(minLongitude) <= east && Double(maxLatitude) >= south && Double(minLatitude) <= north
    }
}

public enum ShareMapData {
    public static func shapes(_ data: Data) -> [ShareMapShape] {
        var reader = Reader(data)
        guard reader.magic("NEB2") else { return [] }
        var shapes: [ShareMapShape] = []
        while !reader.atEnd {
            guard let raw = reader.u8(), let layer = ShareMapShape.Layer(rawValue: raw), let count = reader.u32(),
                  let box = reader.floats(4), let flat = reader.floats(Int(count) * 2) else { break }
            let points = stride(from: 0, to: flat.count, by: 2).map { SIMD2(flat[$0], flat[$0 + 1]) }
            shapes.append(ShareMapShape(layer: layer, minLongitude: box[0], minLatitude: box[1], maxLongitude: box[2], maxLatitude: box[3], points: points))
        }
        return shapes
    }

    public static func regions(_ data: Data) -> [ShareRegion] {
        var reader = Reader(data)
        guard reader.magic("NER1"), let count = reader.u32() else { return [] }
        var regions: [ShareRegion] = []
        for _ in 0..<count {
            guard let id = reader.text(), let nameCount = reader.u8() else { break }
            var names: [String: String] = [:]
            for _ in 0..<nameCount {
                guard let language = reader.text(), let name = reader.text() else { return regions }
                names[language] = name
            }
            guard let ringCount = reader.u32() else { break }
            var rings: [[GeoPoint]] = []
            for _ in 0..<ringCount {
                guard let pointCount = reader.u32(), let flat = reader.floats(Int(pointCount) * 2) else { return regions }
                rings.append(stride(from: 0, to: flat.count, by: 2).map { GeoPoint(latitude: Double(flat[$0 + 1]), longitude: Double(flat[$0])) })
            }
            regions.append(ShareRegion(id: id, names: names, rings: rings))
        }
        return regions
    }

    private struct Reader {
        let data: Data
        var offset: Int

        init(_ data: Data) {
            self.data = data
            offset = data.startIndex
        }

        var atEnd: Bool { offset >= data.endIndex }

        mutating func take(_ length: Int) -> Data? {
            guard length >= 0, offset + length <= data.endIndex else { return nil }
            defer { offset += length }
            return data[offset..<offset + length]
        }

        mutating func magic(_ tag: String) -> Bool { take(4) == Data(tag.utf8) }

        mutating func u8() -> UInt8? { take(1)?.first }

        mutating func u16() -> UInt16? {
            take(2).map { $0.withUnsafeBytes { UInt16(littleEndian: $0.loadUnaligned(as: UInt16.self)) } }
        }

        mutating func u32() -> UInt32? {
            take(4).map { $0.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self)) } }
        }

        mutating func floats(_ count: Int) -> [Float]? {
            take(count * 4).map { bytes in
                bytes.withUnsafeBytes { raw in
                    (0..<count).map { Float(bitPattern: UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: $0 * 4, as: UInt32.self))) }
                }
            }
        }

        mutating func text() -> String? {
            guard let length = u16(), let bytes = take(Int(length)) else { return nil }
            return String(data: bytes, encoding: .utf8)
        }
    }
}
