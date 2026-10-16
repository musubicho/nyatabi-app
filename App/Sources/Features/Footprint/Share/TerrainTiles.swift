import AppDiagnostics
import CoreGraphics
import Foundation
import ImageIO
import LedgerDomain

struct TerrainGrid: Sendable {
    var zoom: Int
    var originX: Int
    var originY: Int
    var width: Int
    var height: Int
    var values: [Double]

    func unit(column: Double, row: Double) -> CGPoint {
        let scale = Double(1 << zoom) * 256
        return CGPoint(x: (Double(originX) * 256 + column + 0.5) / scale, y: (Double(originY) * 256 + row + 0.5) / scale)
    }
}

enum TerrainTiles {
    enum Failure: Error { case unavailable }

    private static let maxTiles = 16
    private static let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appending(path: "terrain", directoryHint: .isDirectory)

    static func grid(minLatitude: Double, minLongitude: Double, maxLatitude: Double, maxLongitude: Double) async throws -> TerrainGrid {
        let zoom = Terrarium.zoom(minLatitude: minLatitude, minLongitude: minLongitude, maxLatitude: maxLatitude, maxLongitude: maxLongitude, maxTiles: maxTiles)
        let tiles = Terrarium.tiles(minLatitude: minLatitude, minLongitude: minLongitude, maxLatitude: maxLatitude, maxLongitude: maxLongitude, zoom: zoom)
        guard let first = tiles.first, let last = tiles.last else { throw Failure.unavailable }
        let columns = last.x - first.x + 1, rows = last.y - first.y + 1
        let images = try await withThrowingTaskGroup(of: (Terrarium.Tile, [Double]).self) { group in
            for tile in tiles { group.addTask { (tile, try await elevations(tile)) } }
            return try await group.reduce(into: [Terrarium.Tile: [Double]]()) { $0[$1.0] = $1.1 }
        }
        var values = [Double](repeating: 0, count: columns * 256 * rows * 256)
        let width = columns * 256
        for (tile, tileValues) in images {
            let left = (tile.x - first.x) * 256, top = (tile.y - first.y) * 256
            for row in 0..<256 {
                let start = (top + row) * width + left
                values.replaceSubrange(start..<start + 256, with: tileValues[row * 256..<row * 256 + 256])
            }
        }
        return TerrainGrid(zoom: zoom, originX: first.x, originY: first.y, width: width, height: rows * 256, values: values)
    }

    private static func elevations(_ tile: Terrarium.Tile) async throws -> [Double] {
        let file = cache.appending(path: "\(tile.zoom)-\(tile.x)-\(tile.y).png")
        let data: Data
        if let cached = try? Data(contentsOf: file) {
            data = cached
        } else {
            let (fetched, response) = try await NetworkDiagnostics.measure("terrain.tile") { try await URLSession.shared.data(from: tile.url) }
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure.unavailable }
            try? FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
            try? fetched.write(to: file, options: .atomic)
            data = fetched
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              image.width == 256, image.height == 256 else { throw Failure.unavailable }
        var pixels = [UInt8](repeating: 0, count: 256 * 256 * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: 256, height: 256, bitsPerComponent: 8, bytesPerRow: 256 * 4,
                                          space: image.colorSpace ?? CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: 256, height: 256))
            return true
        }
        guard drawn else { throw Failure.unavailable }
        return (0..<256 * 256).map { Terrarium.elevation(red: pixels[$0 * 4], green: pixels[$0 * 4 + 1], blue: pixels[$0 * 4 + 2]) }
    }
}
