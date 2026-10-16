import SwiftUI

struct ProTicketView: View {
    var title: String
    var unit: String?
    var subtitle: String?
    enum Kind { case pro, points }
    var kind: Kind = .pro
    var compact = false
    var balance: Int?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .largeTitle) private var numberSize: CGFloat = 56

    var body: some View {
        Ticket(stubTint: Color.kin.opacity(0.13)) {
            VStack(alignment: .leading, spacing: Spacing.m) {
                if dynamicTypeSize.isAccessibilitySize {
                    illustration.frame(maxWidth: .infinity)
                    brand
                    heading
                } else {
                    HStack(alignment: .top, spacing: Spacing.xs) {
                        VStack(alignment: .leading, spacing: Spacing.m) {
                            brand
                            heading
                        }
                        illustration
                    }
                }
                details
            }
            .padding(.vertical, compact ? Spacing.l : Spacing.l + Spacing.xs)
            .padding(.leading, Spacing.l + Spacing.xs)
            .padding(.trailing, Spacing.m)
        } content: {
            Group {
                if compact && !dynamicTypeSize.isAccessibilitySize {
                    LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)],
                              alignment: .leading, spacing: Spacing.m) {
                        ForEach(benefits) { benefit in
                            HStack(spacing: Spacing.s + 2) {
                                IconTile(symbol: benefit.symbol, color: .kin)
                                Text(benefit.short ?? benefit.title).font(.subheadline.weight(.semibold))
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: Spacing.l) {
                        ForEach(benefits) { benefit in
                            HStack(spacing: Spacing.m) {
                                IconTile(symbol: benefit.symbol, color: .kin)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(benefit.title).font(.subheadline.weight(.semibold))
                                    Text(benefit.detail).font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                            .accessibilityElement(children: .combine)
                        }
                        if let note {
                            Text(note)
                                .font(.footnote).foregroundStyle(.secondary)
                                .padding(.top, Spacing.m)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .overlay(alignment: .top) { Rectangle().fill(Color.kin.opacity(0.12)).frame(height: 1) }
                        }
                    }
                }
            }
            .padding(.horizontal, Spacing.l + Spacing.xs)
            .padding(.top, Spacing.m + Spacing.xs)
            .padding(.bottom, Spacing.l + Spacing.xs)
        }
        .shadow(color: Color.kin.opacity(0.1), radius: 14, y: 8)
        .accessibilityIdentifier("pro-ticket")
    }

    private var brand: some View {
        HStack(spacing: Spacing.s) {
            BrandWordmark(height: 13)
            Text(kind == .pro ? "PRO" : "CREDIT").font(.system(size: 10, weight: .heavy, design: .rounded))
                .padding(.horizontal, 7).padding(.vertical, Spacing.xs)
                .background(Color.kin.opacity(0.14), in: Capsule())
        }
        .foregroundStyle(Color.kin)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(kind == .pro ? Brand.pro : String(localized: "\(Brand.name) AI points"))
    }

    private var heading: some View {
        Group {
            if let unit {
                let number = Text(title).font(.system(size: numberSize, weight: .heavy, design: .rounded)).monospacedDigit().fixedSize()
                let label = Text(unit).font(.system(.title3, design: .rounded, weight: .heavy))
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.xs + 2) { number; label.fixedSize() }
                    VStack(alignment: .leading, spacing: 0) { number; label.fixedSize(horizontal: false, vertical: true) }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(title + unit)
            } else {
                Text(title).font(.system(compact ? .title2 : .title, design: .rounded, weight: .heavy))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(title.replacingOccurrences(of: "\n", with: ""))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var details: some View {
        if (subtitle != nil && !compact) || balance != nil {
            VStack(alignment: .leading, spacing: Spacing.s) {
                if let subtitle, !compact {
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if let balance {
                    Label {
                        Text("\(balance) AI points left").monospacedDigit()
                    } icon: {
                        MusubiIcon(symbol: "sparkles", size: 14, monochrome: true).foregroundStyle(Color.kin)
                    }
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, Spacing.m).padding(.vertical, Spacing.xs + 2)
                    .background(Color.cardBackground, in: Capsule())
                }
            }
            .padding(.trailing, Spacing.s)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var note: LocalizedStringKey? {
        switch kind {
        case .pro: nil
        case .points: "No Pro subscription needed. This only adds AI points, without member benefits."
        }
    }

    private var illustration: some View {
        Image("pro-cat").resizable().scaledToFit().frame(width: compact ? 116 : 156).rotationEffect(.degrees(-3))
            .accessibilityHidden(true)
    }

    private var benefits: [ProBenefit] { Self.benefits(for: kind) }

    static func benefits(for kind: Kind) -> [ProBenefit] {
        switch kind {
        case .points: [
            ProBenefit(symbol: "sparkles", title: String(localized: "One balance for chat, photos and nearby search"),
                    detail: String(localized: "Points are used when Musubi helps with a chat or photo")),
            ProBenefit(symbol: "clock", title: String(localized: "One-time purchase, no auto-renewal"), detail: String(localized: "Purchased points never expire")),
            ProBenefit(symbol: "gift", title: String(localized: "Subscription and gifted points are used first"), detail: String(localized: "Purchased points are used after that")),
        ]
        case .pro: [
            ProBenefit(symbol: "book.closed", title: String(localized: "Unlimited ledgers"), detail: String(localized: "Room for everyday and every trip")),
            ProBenefit(symbol: "sparkles", title: String(localized: "AI when you need it"), short: String(localized: "Flexible AI"),
                    detail: String(localized: "Subscribe for recurring AI points, choose the AI bundle, or buy points as needed")),
            ProBenefit(symbol: "point.bottomleft.forward.to.point.topright.scurvepath", title: String(localized: "Everyday footprint"),
                    detail: String(localized: "Everyday places, Fine routes and Apple Watch recording; more replay styles and GPX export")),
            ProBenefit(symbol: "icloud.and.arrow.up", title: String(localized: "iCloud Backup"), detail: String(localized: "Back up this iPhone and restore on a new one")),
            ProBenefit(symbol: "tablecells", title: String(localized: "Excel export"), short: String(localized: "Excel export"), detail: String(localized: "Keep every trip safe when it ends")),
        ]
        }
    }
}

struct ProBenefit: Identifiable {
    var symbol: String
    var title: String
    var short: String?
    var detail: String
    var id: String { title }
}

struct Ticket<Stub: View, Content: View>: View {
    var stubTint: Color = .clear
    var stroke: Color?
    var radius: CGFloat = 22
    @ViewBuilder var stub: Stub
    @ViewBuilder var content: Content
    @State private var cut: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            stub
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(stubTint)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { cut = $0 }
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .top) {
                    DashedLine()
                        .stroke(Color.kin.opacity(0.25), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                        .frame(height: 1.5)
                        .padding(.horizontal, TicketShape.notch + Spacing.s)
                }
        }
        .background(Color.cardBackground)
        .clipShape(TicketShape(cut: cut, radius: radius))
        .overlay {
            if let stroke { TicketShape(cut: cut, radius: radius).stroke(stroke, lineWidth: 2) }
        }
    }
}

struct TicketShape: Shape {
    static let notch: CGFloat = 10
    var cut: CGFloat
    var radius: CGFloat

    func path(in rect: CGRect) -> Path {
        let r = min(radius, rect.height / 2)
        let n = Self.notch
        let y = min(max(cut, r + n), rect.maxY - r - n)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + r))
        path.addArc(center: CGPoint(x: rect.minX + r, y: rect.minY + r), radius: r, startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        path.addArc(center: CGPoint(x: rect.maxX - r, y: rect.minY + r), radius: r, startAngle: .degrees(270), endAngle: .degrees(360), clockwise: false)
        path.addArc(center: CGPoint(x: rect.maxX, y: y), radius: n, startAngle: .degrees(270), endAngle: .degrees(90), clockwise: true)
        path.addArc(center: CGPoint(x: rect.maxX - r, y: rect.maxY - r), radius: r, startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        path.addArc(center: CGPoint(x: rect.minX + r, y: rect.maxY - r), radius: r, startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        path.addArc(center: CGPoint(x: rect.minX, y: y), radius: n, startAngle: .degrees(90), endAngle: .degrees(-90), clockwise: true)
        path.closeSubpath()
        return path
    }
}

private struct DashedLine: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        }
    }
}
