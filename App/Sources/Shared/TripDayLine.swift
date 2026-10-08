import LedgerDomain
import SwiftUI

struct TripDayLine: View {
    var caption: String
    var day: TripDay

    var body: some View {
        let title = Text(caption).font(.custom("Hiragino Mincho ProN", size: 13).weight(.heavy)).foregroundStyle(Color.accentColor)
        VStack(alignment: .leading, spacing: Spacing.xs) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .lastTextBaseline, spacing: Spacing.s) {
                    title
                    Spacer(minLength: 0)
                    Text(TripDayText.left(day)).font(.caption2).foregroundStyle(Color(uiColor: .secondaryLabel))
                }
                title
            }
            Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1)
                .overlay(alignment: .leading) {
                    Capsule().fill(Color.accentColor).frame(height: 2).scaleEffect(x: TripDayText.fraction(day), anchor: .leading)
                }
        }
        .accessibilityElement(children: .combine)
    }
}
