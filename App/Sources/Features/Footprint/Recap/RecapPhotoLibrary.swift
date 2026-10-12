import LedgerDomain
import Photos
import UIKit
import Vision

@MainActor
enum RecapPhotoLibrary {
    static let renderSide: CGFloat = 1_200
    private static let scoredLimit = 240

    static var isAuthorized: Bool {
        [.authorized, .limited].contains(PHPhotoLibrary.authorizationStatus(for: .readWrite))
    }

    static func authorize() async -> Bool {
        switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
        case .authorized, .limited: true
        case .notDetermined: [.authorized, .limited].contains(await PHPhotoLibrary.requestAuthorization(for: .readWrite))
        default: false
        }
    }

    static func photos(for trip: TrailTrip) async -> [RecapPhoto] {
        #if DEBUG
        if let photos = PromoRecap.photos(for: trip) { return photos }
        #endif
        guard isAuthorized, let first = trip.points.first?.at, let last = trip.points.last?.at else { return [] }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = trip.timeZone
        let start = calendar.startOfDay(for: first)
        let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: last)) ?? last
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "creationDate >= %@ AND creationDate < %@", start as NSDate, end as NSDate)
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        var assets: [String: PHAsset] = [:]
        var photos: [RecapPhoto] = []
        PHAsset.fetchAssets(with: .image, options: options).enumerateObjects { asset, _, _ in
            guard !asset.mediaSubtypes.contains(.photoScreenshot), let date = asset.creationDate else { return }
            assets[asset.localIdentifier] = asset
            photos.append(RecapPhoto(id: asset.localIdentifier, at: date, latitude: asset.location?.coordinate.latitude,
                                     longitude: asset.location?.coordinate.longitude, favorite: asset.isFavorite))
        }
        var placed = RecapStoryboard.placed(photos, points: trip.points, zone: trip.timeZone)
        let scored = Set(placed.sorted { $0.favorite && !$1.favorite }.prefix(scoredLimit).map(\.id))
        for index in placed.indices where scored.contains(placed[index].id) {
            guard !Task.isCancelled else { break }
            guard let asset = assets[placed[index].id], let image = await image(asset, side: 512)?.cgImage,
                  let aesthetics = try? await CalculateImageAestheticsScoresRequest().perform(on: image, orientation: nil) else { continue }
            placed[index].score = Double(aesthetics.overallScore)
            placed[index].utility = aesthetics.isUtility
        }
        return placed
    }

    static func images(_ ids: [String], side: CGFloat = renderSide) async -> [String: UIImage] {
        #if DEBUG
        if let images = PromoRecap.images(ids, side: side) { return images }
        #endif
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        var list: [PHAsset] = []
        assets.enumerateObjects { asset, _, _ in list.append(asset) }
        var images: [String: UIImage] = [:]
        for asset in list {
            if let image = await image(asset, side: side) { images[asset.localIdentifier] = image }
        }
        return images
    }

    static func save(video url: URL) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard [.authorized, .limited].contains(status) else { throw CocoaError(.userCancelled) }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: url, options: nil)
        }
    }

    private static func image(_ asset: PHAsset, side: CGFloat) async -> UIImage? {
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        return await withCheckedContinuation { continuation in
            PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: side, height: side), contentMode: .aspectFill,
                                                  options: options) { image, _ in
                continuation.resume(returning: image)
            }
        }
    }
}
