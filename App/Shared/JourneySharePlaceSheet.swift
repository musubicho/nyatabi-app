import SwiftUI

struct JourneySharePlaceSheet: View {
    struct Route {
        var title: String
        var duration: String
        var symbol: String
    }

    var title: String
    var subtitle: String
    var symbol: String
    var stop: (number: Int, color: Color)?
    var placeName: String
    var address: String?
    var route: Route?
    var onOpen: () -> Void
    var onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.l) {
            HStack(spacing: Spacing.m) {
                MusubiIcon(symbol: symbol, size: 30)
                    .frame(width: 44, height: 44)
                    .background(MusubiIcon.tileBackground, in: RoundedRectangle(cornerRadius: Spacing.m, style: .continuous))
                    .overlay(alignment: .topLeading) {
                        if let stop {
                            Text(String(stop.number))
                                .font(.system(size: 11, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                                .frame(width: 18, height: 18)
                                .background(stop.color, in: Circle())
                                .overlay(Circle().stroke(Color.pageBackground, lineWidth: 2))
                                .offset(x: -6, y: -6)
                        }
                    }
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(.title3, design: .rounded, weight: .bold))
                    Text(subtitle).font(.footnote).foregroundStyle(Color(uiColor: .secondaryLabel))
                }
                Spacer(minLength: Spacing.s)
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.footnote.weight(.bold))
                }
                .buttonStyle(.capsule(.neutral, circle: true))
                .controlSize(.small)
                .accessibilityLabel(Text("Close"))
            }
            VStack(spacing: 0) {
                TileRow(placeName, subtitle: address, symbol: "mappin", color: .accentColor)
                    .padding(.horizontal, Spacing.m)
                    .padding(.vertical, 10)
                if let route {
                    Divider().padding(.leading, 56)
                    TileRow(route.title, subtitle: String(localized: "Suggested route"), symbol: route.symbol, color: .accentColor) {
                        Text(route.duration).font(.system(.subheadline, design: .rounded, weight: .semibold)).monospacedDigit()
                    }
                    .padding(.horizontal, Spacing.m)
                    .padding(.vertical, 10)
                }
            }
            .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
            Button(action: onOpen) {
                Text("Open in Maps").font(.body.weight(.semibold)).frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
        }
        .padding(.horizontal, Spacing.l)
        .padding(.top, 28)
        .padding(.bottom, Spacing.l)
        .background(Color.pageBackground)
    }
}
