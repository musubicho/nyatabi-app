import SwiftUI

struct ProTicketView: View {
    var title: String
    var unit: String?
    var subtitle: String?
    enum Kind { case pro, images, chat }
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
        .accessibilityLabel(kind == .pro ? Brand.pro : kind == .images ? String(localized: "\(Brand.name) recognitions") : String(localized: "\(Brand.name) chat AI"))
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
                        Group {
                            if kind == .chat { Text("Chat pack balance: \(balance.formatted(.percent))") }
                            else { Text("\(balance) purchased recognitions left") }
                        }
                        .monospacedDigit()
                    } icon: {
                        MusubiIcon(symbol: kind == .chat ? "bubble.left.and.text.bubble.right" : "viewfinder", size: 14, monochrome: true).foregroundStyle(Color.kin)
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
        case .images: "No Pro subscription needed. This only adds photo recognitions, without member benefits."
        case .chat: "No Pro subscription needed. This only adds chat AI, without member benefits."
        }
    }

    private var illustration: some View {
        Image("pro-cat").resizable().scaledToFit().frame(width: compact ? 116 : 156).rotationEffect(.degrees(-3))
            .accessibilityHidden(true)
    }

    private var benefits: [Benefit] {
        switch kind {
        case .images: [
            Benefit(symbol: "viewfinder", title: String(localized: "Receipts, payments, and booking screenshots"), detail: String(localized: "Each photo counts as one recognition")),
            Benefit(symbol: "clock", title: String(localized: "One-time purchase, no auto-renewal"), detail: String(localized: "The purchased balance never expires")),
            Benefit(symbol: "gift", title: String(localized: "Free or subscription quota is used first"), detail: String(localized: "Purchased balance is used after that")),
        ]
        case .chat: [
            Benefit(symbol: "bubble.left.and.text.bubble.right", title: String(localized: "Keep chatting when the quota runs out"), detail: String(localized: "Each pack adds about half a month of Pro chat AI")),
            Benefit(symbol: "clock", title: String(localized: "One-time purchase, no auto-renewal"), detail: String(localized: "The purchased balance never expires")),
            Benefit(symbol: "gift", title: String(localized: "Free or subscription quota is used first"), detail: String(localized: "Purchased balance is used after that")),
        ]
        case .pro: [
            Benefit(symbol: "book.closed", title: String(localized: "Unlimited ledgers"), detail: String(localized: "Room for everyday and every trip")),
            Benefit(symbol: "viewfinder", title: String(localized: "300 cloud recognitions every 30 days"), short: String(localized: "300 recognitions every 30 days"), detail: String(localized: "Receipts, payments, and booking screenshots")),
            Benefit(symbol: "sparkles", title: String(localized: "50× cloud AI quota"), short: String(localized: "50× AI quota"), detail: String(localized: "Musubi can help you a bit more")),
            Benefit(symbol: "point.bottomleft.forward.to.point.topright.scurvepath", title: String(localized: "Trip footprint"),
                    detail: String(localized: "Routes, cities and spending on one map; replay it or export GPX")),
            Benefit(symbol: "icloud.and.arrow.up", title: String(localized: "iCloud Backup"), detail: String(localized: "Back up this iPhone and restore on a new one")),
            Benefit(symbol: "tablecells", title: String(localized: "Excel export"), short: String(localized: "Excel export"), detail: String(localized: "Keep every trip safe when it ends")),
        ]
        }
    }
}

private struct Benefit: Identifiable {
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
