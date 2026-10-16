import LedgerDomain
import MapKit

final class FootprintTileOverlay: MKTileOverlay, @unchecked Sendable {
    private final class Reply: @unchecked Sendable {
        let send: (Data?, (any Error)?) -> Void
        init(_ send: @escaping (Data?, (any Error)?) -> Void) { self.send = send }
    }

    // NSCache is thread-safe; it just isn't annotated Sendable.
    nonisolated(unsafe) private static let cache: NSCache<NSString, NSData> = {
        let cache = NSCache<NSString, NSData>()
        cache.totalCostLimit = 48 * 1_024 * 1_024
        return cache
    }()

    private static let renderQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 2
        queue.qualityOfService = .utility
        return queue
    }()

    let style: FootprintMapStyle
    let dark: Bool

    init(style: FootprintMapStyle, dark: Bool) {
        self.style = style
        self.dark = dark
        super.init(urlTemplate: nil)
        tileSize = CGSize(width: FootprintTileRenderer.size, height: FootprintTileRenderer.size)
        canReplaceMapContent = false
        minimumZ = 0
        maximumZ = style.maximumZoom
    }

    static func needsTerrain(style: FootprintMapStyle, zoom: Int) -> Bool { style == .contours && (8...15).contains(zoom) }

    static func cacheable(style: FootprintMapStyle, zoom: Int, terrainLoaded: Bool) -> Bool { terrainLoaded || !needsTerrain(style: style, zoom: zoom) }

    override func loadTile(at path: MKTileOverlayPath, result: @escaping (Data?, (any Error)?) -> Void) {
        let key = "\(style.rawValue)|\(dark)|\(path.z)|\(path.x)|\(path.y)|\(path.contentScaleFactor)"
        if let cached = Self.cache.object(forKey: key as NSString) { return result(cached as Data, nil) }
        let reply = Reply(result), style = style, dark = dark
        let (zoom, x, y, scale) = (path.z, path.x, path.y, path.contentScaleFactor)
        let render = { @Sendable (terrain: [Double]?) in
            Self.renderQueue.addOperation {
                let data = FootprintTileRenderer.png(style: style, zoom: zoom, x: x, y: y, scale: scale, dark: dark, terrain: terrain)
                if let data, Self.cacheable(style: style, zoom: zoom, terrainLoaded: terrain != nil) {
                    Self.cache.setObject(data as NSData, forKey: key as NSString, cost: data.count)
                }
                reply.send(data, nil)
            }
        }
        guard Self.needsTerrain(style: style, zoom: zoom) else { return render(nil) }
        Task.detached(priority: .utility) {
            render(try? await TerrainTiles.elevations(Terrarium.Tile(zoom: zoom, x: x, y: y)))
        }
    }
}
