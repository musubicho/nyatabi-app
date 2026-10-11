import LedgerDomain
import UIKit

@MainActor
final class GroupImageCache {
    static let shared = GroupImageCache()

    private let memory: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 96 * 1024 * 1024
        return cache
    }()
    private var loading: [String: Task<UIImage?, Never>] = [:]

    static func file(ledgerId: EntityID, sha256: String) -> URL {
        AppServices.groupImages.appending(path: "\(ledgerId.description)/\(sha256).jpg")
    }

    func memoryCached(sha256: String) -> UIImage? {
        memory.object(forKey: sha256 as NSString)
    }

    func cached(ledgerId: EntityID, sha256: String) -> UIImage? {
        let key = sha256 as NSString
        if let image = memory.object(forKey: key) { return image }
        guard let image = UIImage(contentsOfFile: Self.file(ledgerId: ledgerId, sha256: sha256).path) else { return nil }
        memory.setObject(image, forKey: key, cost: Self.cost(image))
        return image
    }

    func image(ledgerId: EntityID, sha256: String) async -> UIImage? {
        if let image = cached(ledgerId: ledgerId, sha256: sha256) { return image }
        if let task = loading[sha256] { return await task.value }
        let file = Self.file(ledgerId: ledgerId, sha256: sha256)
        let task = Task.detached { () -> UIImage? in
            guard let data = try? await AppServices.relay.groupImage(ledgerId: ledgerId, sha256: sha256) else { return nil }
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: file)
            return UIImage(data: data)?.preparingForDisplay()
        }
        loading[sha256] = task
        let image = await task.value
        loading[sha256] = nil
        if let image { memory.setObject(image, forKey: sha256 as NSString, cost: Self.cost(image)) }
        return image
    }

    func store(_ data: Data, ledgerId: EntityID, sha256: String) {
        let file = Self.file(ledgerId: ledgerId, sha256: sha256)
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file)
    }

    private static func cost(_ image: UIImage) -> Int {
        Int(image.size.width * image.scale * image.size.height * image.scale) * 4
    }

    func clear() {
        memory.removeAllObjects()
        try? FileManager.default.removeItem(at: AppServices.groupImages)
    }
}
