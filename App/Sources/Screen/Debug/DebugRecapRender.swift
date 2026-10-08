import AVKit
import LedgerDomain
import SwiftUI

struct DebugRecapRender: View {
    @State private var studio: RecapStudio

    init(trip: TrailTrip, aspect: RecapAspect) {
        _studio = State(initialValue: RecapStudio(trip: trip, summary: .kyotoSample, options: RecapOptions(aspect: aspect)))
    }

    var body: some View {
        VStack(spacing: Spacing.l) {
            switch studio.phase {
            case .finished(let url):
                VideoPlayer(player: AVPlayer(url: url))
                    .aspectRatio(studio.options.aspect.canvas.width / studio.options.aspect.canvas.height, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
                Text(verbatim: "\(url.lastPathComponent) · \(studio.board.photoCount) photos").font(.footnote).foregroundStyle(.secondary)
            case .failed(let message):
                Text(verbatim: message).foregroundStyle(.red)
            case .rendering(let progress):
                ProgressView(value: progress)
                Text(verbatim: "Rendering \(Int(progress * 100))%").font(.footnote).foregroundStyle(.secondary).monospacedDigit()
            case .editing:
                ProgressView()
            }
        }
        .padding(Spacing.l)
        .frame(maxHeight: .infinity)
        .background(Color.pageBackground)
        .task {
            await studio.start()
            studio.generate()
        }
    }
}

extension RecapSummary {
    static let kyotoSample = RecapSummary(total: Money(minor: 43_600, currency: "JPY"), perPerson: Money(minor: 21_800, currency: "JPY"),
                                          topCategory: .init(id: "food", share: 0.63),
                                          priciest: .init(title: "Pontocho kaiseki", amount: Money(minor: 12_400, currency: "JPY")))
}
