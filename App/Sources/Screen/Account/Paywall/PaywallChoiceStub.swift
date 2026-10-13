import StoreKit
import SwiftUI

struct ChoiceStub: View {
    var tag: String
    var title: LocalizedStringKey
    var price: String
    var suffix: LocalizedStringKey
    var footnote: String
    var badge: LocalizedStringKey?
    var isSelected: Bool

    var body: some View {
        Ticket(stroke: isSelected ? Color.accentColor : Color.kin.opacity(0.2), radius: 18) {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(verbatim: tag).font(.system(size: 10, weight: .semibold, design: .monospaced)).tracking(1.5)
                    .foregroundStyle(Color.kin)
                Text(title).font(.headline)
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(price).font(.system(.title3, design: .rounded, weight: .heavy)).monospacedDigit()
                    Text(suffix).font(.footnote).foregroundStyle(.secondary)
                }
                .lineLimit(1).minimumScaleFactor(0.7)
                .padding(.top, Spacing.s)
            }
            .padding(Spacing.m + 2)
        } content: {
            Text(footnote)
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(Spacing.m + 2)
        }
        .foregroundStyle(Color.primary)
        .overlay(alignment: .topTrailing) {
            if isSelected {
                Text(verbatim: "选").font(.system(size: 16, weight: .black, design: .serif))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 34, height: 34)
                    .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: 2))
                    .rotationEffect(.degrees(-14))
                    .opacity(0.9)
                    .padding(Spacing.s + 2)
                    .transition(.scale(scale: 1.6).combined(with: .opacity))
                    .accessibilityHidden(true)
            }
        }
        .overlay(alignment: .topLeading) {
            if let badge {
                Text(badge).font(.system(.caption2, design: .rounded, weight: .bold))
                    .foregroundStyle(Color.cardBackground)
                    .padding(.horizontal, Spacing.s).padding(.vertical, Spacing.xs)
                    .background(Color.kin, in: Capsule())
                    .offset(x: Spacing.m + 2, y: -10)
            }
        }
        .shadow(color: Color.accentColor.opacity(isSelected ? 0.14 : 0), radius: 12, y: 6)
        .animation(.spring(duration: 0.35, bounce: 0.3), value: isSelected)
    }
}

extension ChoiceStub {
    init(plan: ProPlan, product: Product?, isSelected: Bool) {
        let price = product?.displayPrice ?? "¥000.00"
        switch plan {
        case .yearly:
            let perMonth = product.map { ($0.price / 12).formatted($0.priceFormatStyle) } ?? "¥00.00"
            self.init(tag: "YEARLY", title: "Yearly", price: price, suffix: "/year",
                      footnote: String(localized: "\(perMonth)/month · 600 points every month"), badge: "Best value", isSelected: isSelected)
        case .monthly:
            self.init(tag: "MONTHLY", title: "Monthly", price: price, suffix: "/month",
                      footnote: String(localized: "600 points every month · cancel anytime"), isSelected: isSelected)
        case .local:
            self.init(tag: "APP", title: "App Lifetime", price: price, suffix: "once",
                      footnote: String(localized: "Local Pro features forever. No AI points or extra online quotas."), isSelected: isSelected)
        case .lifetime:
            self.init(tag: "APP + AI", title: "App + AI Bundle", price: price, suffix: "once",
                      footnote: String(localized: "Same local Pro features, plus 10,000 AI points once. No extra online quotas."), isSelected: isSelected)
        }
    }

    init(pack: PointPack, product: Product?, isSelected: Bool) {
        self.init(tag: "POINTS", title: "\(pack.points) points", price: product?.displayPrice ?? "¥00.00", suffix: "once",
                  footnote: String(localized: "Never expire · used after monthly and gifted points"),
                  badge: pack == .large ? "Best value" : nil, isSelected: isSelected)
    }
}
