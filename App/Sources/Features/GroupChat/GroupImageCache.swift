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

    private func key(ledgerId: EntityID, sha256: String) -> String { "\(AppServices.photoOwner)/\(ledgerId)/\(sha256)" }

    func memoryCached(ledgerId: EntityID, sha256: String) -> UIImage? {
        guard (try? AppServices.store.canReceiveGroupPhoto(owner: AppServices.photoOwner, ledgerId: ledgerId, sha256: sha256)) == true else { return nil }
        return memory.object(forKey: key(ledgerId: ledgerId, sha256: sha256) as NSString)
    }

    func cached(ledgerId: EntityID, sha256: String) -> UIImage? {
        let key = key(ledgerId: ledgerId, sha256: sha256) as NSString
        guard (try? AppServices.store.canReceiveGroupPhoto(owner: AppServices.photoOwner, ledgerId: ledgerId, sha256: sha256)) == true else { return nil }
        if let image = memory.object(forKey: key) { return image }
        let store = AppServices.store, owner = AppServices.photoOwner
        var data = try? store.groupPhotoFile(owner: owner, ledgerId: ledgerId, sha256: sha256)
        let legacyFile = Self.file(ledgerId: ledgerId, sha256: sha256)
        if data == nil, let legacy = try? Data(contentsOf: legacyFile),
           (try? store.saveGroupPhotoFile(owner: owner, ledgerId: ledgerId, sha256: sha256, data: legacy)) == true {
            data = legacy
            try? FileManager.default.removeItem(at: legacyFile)
        }
        guard let data, let image = UIImage(data: data) else { return nil }
        memory.setObject(image, forKey: key, cost: Self.cost(image))
        return image
    }

    func image(ledgerId: EntityID, sha256: String) async -> UIImage? {
        if let image = cached(ledgerId: ledgerId, sha256: sha256) { return image }
        let key = key(ledgerId: ledgerId, sha256: sha256)
        if let task = loading[key] { return await task.value }
        let store = AppServices.store, owner = AppServices.photoOwner
        guard (try? store.canReceiveGroupPhoto(owner: owner, ledgerId: ledgerId, sha256: sha256)) == true else { return nil }
        let task = Task.detached { () -> UIImage? in
            guard let data = try? await AppServices.relay.groupImage(ledgerId: ledgerId, sha256: sha256) else { return nil }
            guard !Task.isCancelled, (try? store.saveGroupPhotoFile(owner: owner, ledgerId: ledgerId, sha256: sha256, data: data)) == true else { return nil }
            return UIImage(data: data)?.preparingForDisplay()
        }
        loading[key] = task
        let image = await task.value
        loading[key] = nil
        guard owner == AppServices.photoOwner else { return nil }
        if let image { memory.setObject(image, forKey: key as NSString, cost: Self.cost(image)) }
        return image
    }

    private static func cost(_ image: UIImage) -> Int {
        Int(image.size.width * image.scale * image.size.height * image.scale) * 4
    }

    func clear() {
        loading.values.forEach { $0.cancel() }
        loading = [:]
        memory.removeAllObjects()
    }
}
