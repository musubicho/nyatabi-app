import AppDiagnostics
import MapKit
import UIKit

@MainActor
final class GroupMapSnapshot {
    struct Key: Hashable {
        var latitude: Double
        var longitude: Double
        var width: Int
        var height: Int
        var scale: Int
        var dark: Bool
        var persist: Bool

        init(latitude: Double, longitude: Double, size: CGSize, scale: CGFloat, dark: Bool, persist: Bool) {
            let precision = persist ? 100_000.0 : 10_000.0
            self.latitude = (latitude * precision).rounded() / precision
            self.longitude = (longitude * precision).rounded() / precision
            width = Int(size.width.rounded())
            height = Int(size.height.rounded())
            self.scale = Int(scale.rounded())
            self.dark = dark
            self.persist = persist
        }

        var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }

        var name: String {
            String(format: "%.5f_%.5f_%dx%d@%d%@", latitude, longitude, width, height, scale, dark ? "_dark" : "")
        }
    }

    static let shared = GroupMapSnapshot()
    static let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appending(path: "GroupMaps")

    private let memory: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 120
        cache.totalCostLimit = 32 * 1024 * 1024
        return cache
    }()
    private var loading: [Key: Task<UIImage?, Never>] = [:]

    func memoryCached(_ key: Key) -> UIImage? {
        memory.object(forKey: key.name as NSString)
    }

    private func cached(_ key: Key) -> UIImage? {
        if let image = memoryCached(key) { return image }
        guard key.persist, let image = UIImage(contentsOfFile: Self.file(for: key).path) else { return nil }
        remember(image, for: key)
        return image
    }

    func image(for key: Key) async -> UIImage? {
        if let image = cached(key) { return image }
        if let task = loading[key] { return await task.value }
        let task = Task { await Self.render(key) }
        loading[key] = task
        let image = await task.value
        loading[key] = nil
        guard let image else { return nil }
        remember(image, for: key)
        if key.persist, let data = image.pngData() {
            let file = Self.file(for: key)
            try? FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
            try? data.write(to: file)
        }
        return image
    }

    private func remember(_ image: UIImage, for key: Key) {
        let pixels = image.size.width * image.scale * image.size.height * image.scale
        memory.setObject(image, forKey: key.name as NSString, cost: Int(pixels) * 4)
    }

    private static func file(for key: Key) -> URL {
        directory.appending(path: key.name + ".png")
    }

    private static func render(_ key: Key) async -> UIImage? {
        let options = MKMapSnapshotter.Options()
        options.region = MKCoordinateRegion(center: key.coordinate, latitudinalMeters: 360, longitudinalMeters: 360 * Double(key.width) / Double(max(1, key.height)))
        options.size = CGSize(width: key.width, height: key.height)
        options.traitCollection = UITraitCollection(traitsFrom: [UITraitCollection(userInterfaceStyle: key.dark ? .dark : .light),
                                                                 UITraitCollection(displayScale: CGFloat(key.scale))])
        options.pointOfInterestFilter = .excludingAll
        return try? await NetworkDiagnostics.measure("maps.snapshot") { try await MKMapSnapshotter(options: options).start() }.image
    }
}
