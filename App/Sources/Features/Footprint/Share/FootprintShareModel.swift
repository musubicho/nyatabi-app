import LedgerDomain
import Observation
import UIKit

@MainActor @Observable
final class FootprintShareModel {
    enum Source {
        case trip(TrailTrip)
        case range(DateInterval, title: String)
    }

    typealias RangeScene = @MainActor (DateInterval, String, Bool) async -> FootprintShareScene

    private struct RenderKey: Equatable {
        var options: FootprintShareOptions
        var scene: Int
    }

    let source: Source
    private(set) var scene: FootprintShareScene?
    private(set) var sceneRevision = 0
    private(set) var image: UIImage?
    private(set) var terrainUnavailable = false
    private(set) var isLoadingScene = false
    private var renderedKey: RenderKey?
    var options = FootprintShareOptions()
    var includeEveryday = false
    @ObservationIgnored private let rangeScene: RangeScene
    @ObservationIgnored private var terrain: TerrainGrid?
    @ObservationIgnored private var terrainKey: String?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var sceneGeneration = 0

    init(source: Source, rangeScene: @escaping RangeScene = { await FootprintShareScene.range($0, title: $1, includeEveryday: $2) }) {
        self.source = source
        self.rangeScene = rangeScene
    }

    var isRange: Bool { if case .range = source { true } else { false } }
    var canShare: Bool { image != nil && !isLoadingScene && renderedKey == RenderKey(options: options, scene: sceneRevision) }

    func loadScene() async {
        sceneGeneration += 1
        let token = sceneGeneration
        isLoadingScene = true
        let loaded: FootprintShareScene
        switch source {
        case .trip(let trip): loaded = .trip(trip)
        case .range(let interval, let title): loaded = await rangeScene(interval, title, includeEveryday)
        }
        guard token == sceneGeneration else { return }
        scene = loaded
        sceneRevision += 1
        isLoadingScene = false
        if !loaded.bases.contains(options.base) { options.base = .coastline }
    }

    func render() async {
        guard let scene else { return }
        generation += 1
        let token = generation
        let key = RenderKey(options: options, scene: sceneRevision)
        guard !scene.isEmpty else {
            image = nil
            renderedKey = key
            return
        }
        var options = self.options
        var terrain: TerrainGrid?
        if options.base == .contours {
            let base = options
            let projection = await Task.detached(priority: .userInitiated) { FootprintShareCard(scene: scene, options: base).mapProjection() }.value
            terrain = await terrainGrid(for: projection)
            if terrain == nil { options.base = .coastline }
        }
        let card = (scene: scene, options: options, terrain: terrain)
        let rendered = await Task.detached(priority: .userInitiated) {
            FootprintShareCard(scene: card.scene, options: card.options, terrain: card.terrain).render()
        }.value
        guard token == generation else { return }
        image = rendered
        renderedKey = key
    }

    private func terrainGrid(for projection: ShareProjection) async -> TerrainGrid? {
        let bounds = projection.bounds
        let key = [bounds.minLatitude, bounds.minLongitude, bounds.maxLatitude, bounds.maxLongitude].map { String(format: "%.3f", $0) }.joined(separator: ",")
        if key == terrainKey, let terrain { return terrain }
        do {
            terrain = try await TerrainTiles.grid(minLatitude: bounds.minLatitude, minLongitude: bounds.minLongitude,
                                                  maxLatitude: bounds.maxLatitude, maxLongitude: bounds.maxLongitude)
            terrainKey = key
            terrainUnavailable = false
            return terrain
        } catch {
            terrainUnavailable = true
            return nil
        }
    }
}
