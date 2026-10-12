#if DEBUG
import CoreLocation
import Foundation
import LedgerDomain
import UIKit

@MainActor
enum PromoRecap {
    private struct Shot {
        var file: String
        var day: Int
        var spot: Candidate
    }

    private static var shots: [Shot] { PromoWorld.current == .bangkok ? bangkokShots : kansaiShots }

    private static let bangkokShots = [
        Shot(file: "bangkok-1.jpg", day: 0, spot: PromoBangkokSpot.khaoSan),
        Shot(file: "bangkok-2.jpg", day: 1, spot: PromoBangkokSpot.palace),
        Shot(file: "bangkok-3.jpg", day: 1, spot: PromoBangkokSpot.watArun),
        Shot(file: "bangkok-4.jpg", day: 2, spot: PromoBangkokSpot.chatuchak),
        Shot(file: "bangkok-5.jpg", day: 2, spot: PromoBangkokSpot.yaowarat),
        Shot(file: "bangkok-6.jpg", day: 3, spot: PromoBangkokSpot.goldenMount),
        Shot(file: "bangkok-7.jpg", day: 3, spot: PromoBangkokSpot.iconsiam),
        Shot(file: "bangkok-8.jpg", day: 4, spot: PromoBangkokSpot.jimThompson),
    ]

    private static let kansaiShots = [
        Shot(file: "kyoto-2.jpg", day: 0, spot: PromoSpot.kyotoStation),
        Shot(file: "kyoto-3.jpg", day: 1, spot: PromoSpot.kiyomizu),
        Shot(file: "kyoto-7.jpg", day: 1, spot: PromoSpot.sannenzaka),
        Shot(file: "kyoto-8.jpg", day: 2, spot: PromoSpot.bamboo),
        Shot(file: "kyoto-4.jpg", day: 2, spot: PromoSpot.nishiki),
        Shot(file: "kyoto-1.jpg", day: 3, spot: PromoSpot.philosophers),
        Shot(file: "kyoto-6.jpg", day: 3, spot: PromoSpot.dotonbori),
        Shot(file: "kyoto-5.jpg", day: 4, spot: PromoSpot.kuromon),
    ]

    static var rendered: URL?
    static var opening: Task<UIViewController?, Never>?
    private(set) static var problems: [String] = []
    private(set) static weak var studio: RecapStudio?

    static var expectedPhotos: Int { shots.count }

    static func opened(_ studio: RecapStudio) {
        guard PromoScene.launched != nil else { return }
        self.studio = studio
    }

    static func photos(for trip: TrailTrip) -> [RecapPhoto]? {
        guard PromoScene.launched != nil else { return nil }
        let days = TrailRecap.days(trip.points, in: trip.timeZone)
        var used: Set<Int> = []
        var photos: [RecapPhoto] = []
        for shot in shots {
            guard let date = PromoSeed.tripDay(shot.day, stage: .finished), let day = days.first(where: { $0.date == date }) else {
                problems.append("no trail on trip day \(shot.day + 1) for \(shot.file)")
                continue
            }
            let target = CLLocation(latitude: shot.spot.latitude, longitude: shot.spot.longitude)
            let stays = TrailRecap.stays(trip.points, in: day.points).filter { !used.contains($0.points.lowerBound) }
            guard let stay = stays.min(by: { distance($0, target) < distance($1, target) }) else {
                problems.append("no free stop on trip day \(shot.day + 1) for \(shot.file)")
                continue
            }
            used.insert(stay.points.lowerBound)
            photos.append(RecapPhoto(id: shot.file, at: stay.start.addingTimeInterval(stay.end.timeIntervalSince(stay.start) / 2),
                                     latitude: stay.latitude, longitude: stay.longitude, favorite: true, score: 1))
        }
        return photos
    }

    static func images(_ ids: [String], side: CGFloat) -> [String: UIImage]? {
        guard PromoScene.launched != nil else { return nil }
        var images: [String: UIImage] = [:]
        for id in ids {
            guard let image = PromoMedia.image(id) else {
                problems.append("\(id) is missing from Documents/promo")
                continue
            }
            images[id] = scaled(image, side: side)
        }
        return images
    }

    static func render(_ director: PromoDirector) async {
        let trip = director.cast.trip
        guard let trail = director.require(TrailTripLoader.load(trip), "the finished trip has no trail") else { return }
        let studio = RecapStudio(trip: trail, summary: RecapVideo.summary(trip), options: RecapOptions(watermark: !BillingModel.shared.isPro))
        await studio.start()
        guard problems.isEmpty else { return director.fail(problems.joined(separator: "; ")) }
        guard studio.board.photoCount == expectedPhotos else {
            return director.fail("the recap placed \(studio.board.photoCount) of \(expectedPhotos) photos")
        }
        studio.generate()
        let done = await director.until(seconds: 300) {
            switch studio.phase {
            case .finished, .failed: true
            default: false
            }
        }
        switch studio.phase {
        case .finished(let url): rendered = url
        case .failed(let message): director.fail("the recap did not render: \(message)")
        default: director.fail(done ? "the recap stopped rendering" : "the recap took over 5 minutes to render")
        }
    }

    private static func distance(_ stay: TrailStay, _ target: CLLocation) -> CLLocationDistance {
        CLLocation(latitude: stay.latitude, longitude: stay.longitude).distance(from: target)
    }

    private static func scaled(_ image: UIImage, side: CGFloat) -> UIImage {
        let scale = side / min(image.size.width, image.size.height)
        guard scale < 1 else { return image }
        let size = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    }
}
#endif
