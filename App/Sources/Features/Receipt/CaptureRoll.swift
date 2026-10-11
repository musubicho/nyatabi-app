import CoreLocation
import UIKit

struct CapturedPhoto {
    let image: UIImage
    let original: Data?
    let capturedAt: Date?
    var location: CLLocation?
}

struct CaptureRoll {
    let limit: Int
    private(set) var shots: [CapturedPhoto] = []

    init(limit: Int) {
        self.limit = max(1, limit)
    }

    var remaining: Int { limit - shots.count }
    var isFull: Bool { remaining == 0 }

    @discardableResult
    mutating func add(_ photos: [CapturedPhoto]) -> Int {
        let kept = photos.prefix(remaining)
        shots.append(contentsOf: kept)
        return photos.count - kept.count
    }
}
