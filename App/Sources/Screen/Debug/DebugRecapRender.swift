import AVKit
import LedgerDomain
import SwiftUI

struct DebugRecapRender: View {
    let trip: TrailTrip
    var aspect: RecapAspect
    @State private var progress = 0.0
    @State private var url: URL?
    @State private var failure: String?

    var body: some View {
        VStack(spacing: Spacing.l) {
            if let url {
                VideoPlayer(player: AVPlayer(url: url))
                    .aspectRatio(aspect.canvas.width / aspect.canvas.height, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
                Text(verbatim: url.lastPathComponent).font(.footnote).foregroundStyle(.secondary)
            } else if let failure {
                Text(verbatim: failure).foregroundStyle(.red)
            } else {
                ProgressView(value: progress)
                Text(verbatim: "Rendering \(Int(progress * 100))%").font(.footnote).foregroundStyle(.secondary).monospacedDigit()
            }
        }
        .padding(Spacing.l)
        .frame(maxHeight: .infinity)
        .background(Color.pageBackground)
        .task { await render() }
    }

    private func render() async {
        let trip = RecapVideo.shareable(trip)
        let photos = Self.samplePhotos(trip)
        let board = RecapVideo.storyboard(trip, photos: photos.map(\.0))
        let names = await RecapVideo.names(board, trip: trip)
        let summary = RecapSummary(total: Money(minor: 43_600, currency: "JPY"), perPerson: Money(minor: 21_800, currency: "JPY"),
                                   topCategory: .init(id: "food", share: 0.63), priciest: .init(title: "Pontocho kaiseki", amount: Money(minor: 12_400, currency: "JPY")))
        let materials = RecapMaterials(trip: trip, board: board, summary: summary, options: RecapOptions(aspect: aspect),
                                       names: names, photos: Dictionary(uniqueKeysWithValues: photos.map { ($0.0.id, $0.1) }))
        let target = URL.documentsDirectory.appending(path: "recap-\(aspect.rawValue).mp4")
        do {
            try await RecapWriter.write(materials, to: target) { value in Task { @MainActor in progress = value } }
            url = target
        } catch {
            failure = error.localizedDescription
        }
    }

    private static func samplePhotos(_ trip: TrailTrip) -> [(RecapPhoto, UIImage)] {
        let tints: [(UIColor, UIColor)] = [(.systemGreen, .systemTeal), (.systemOrange, .systemRed), (.systemIndigo, .systemPink)]
        return TrailRecap.days(trip.points, in: trip.timeZone).prefix(3).enumerated().compactMap { index, day in
            guard let stay = TrailRecap.stays(trip.points, in: day.points).max(by: { $0.duration < $1.duration }) else { return nil }
            let image = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 800)).image { context in
                let colors = [tints[index].0.cgColor, tints[index].1.cgColor] as CFArray
                let gradient = CGGradient(colorsSpace: nil, colors: colors, locations: nil)!
                context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 600, y: 800), options: [])
            }
            return (RecapPhoto(id: "sample-\(index)", at: stay.start.addingTimeInterval(300), score: 0.8), image)
        }
    }
}
