import Foundation

public enum Terrarium {
    public static let maxZoom = 13

    public struct Tile: Hashable, Sendable {
        public var zoom: Int
        public var x: Int
        public var y: Int

        public init(zoom: Int, x: Int, y: Int) {
            self.zoom = zoom
            self.x = x
            self.y = y
        }

        public var url: URL {
            guard let url = URL(string: "https://s3.amazonaws.com/elevation-tiles-prod/terrarium/\(zoom)/\(x)/\(y).png") else {
                preconditionFailure("invalid terrarium tile \(zoom)/\(x)/\(y)")
            }
            return url
        }
    }

    public static func elevation(red: UInt8, green: UInt8, blue: UInt8) -> Double {
        Double(red) * 256 + Double(green) + Double(blue) / 256 - 32_768
    }

    public static func tile(_ point: GeoPoint, zoom: Int) -> Tile {
        let unit = ShareProjection.unit(point)
        let scale = Double(1 << zoom)
        return Tile(zoom: zoom, x: Int(Double(unit.x) * scale), y: Int(Double(unit.y) * scale))
    }

    public static func tiles(minLatitude: Double, minLongitude: Double, maxLatitude: Double, maxLongitude: Double, zoom: Int) -> [Tile] {
        let span = range(minLatitude: minLatitude, minLongitude: minLongitude, maxLatitude: maxLatitude, maxLongitude: maxLongitude, zoom: zoom)
        return span.y.flatMap { y in span.x.map { Tile(zoom: zoom, x: $0, y: y) } }
    }

    public static func tileCount(minLatitude: Double, minLongitude: Double, maxLatitude: Double, maxLongitude: Double, zoom: Int) -> Int {
        let span = range(minLatitude: minLatitude, minLongitude: minLongitude, maxLatitude: maxLatitude, maxLongitude: maxLongitude, zoom: zoom)
        return span.x.count * span.y.count
    }

    public static func zoom(minLatitude: Double, minLongitude: Double, maxLatitude: Double, maxLongitude: Double, maxTiles: Int) -> Int {
        for zoom in stride(from: maxZoom, through: 1, by: -1)
        where tileCount(minLatitude: minLatitude, minLongitude: minLongitude, maxLatitude: maxLatitude, maxLongitude: maxLongitude, zoom: zoom) <= maxTiles {
            return zoom
        }
        return 1
    }

    private static func range(minLatitude: Double, minLongitude: Double, maxLatitude: Double, maxLongitude: Double,
                              zoom: Int) -> (x: ClosedRange<Int>, y: ClosedRange<Int>) {
        let last = (1 << zoom) - 1
        let northWest = tile(GeoPoint(latitude: maxLatitude, longitude: minLongitude), zoom: zoom)
        let southEast = tile(GeoPoint(latitude: minLatitude, longitude: maxLongitude), zoom: zoom)
        let clamp = { (value: Int) in min(max(value, 0), last) }
        let x0 = clamp(min(northWest.x, southEast.x)), x1 = clamp(max(northWest.x, southEast.x))
        let y0 = clamp(min(northWest.y, southEast.y)), y1 = clamp(max(northWest.y, southEast.y))
        return (x0...x1, y0...y1)
    }
}
