import LedgerDomain
import SwiftUI

struct DailyHeroSection: View {
    var hero: DailyHero
    var onStats: () -> Void
    var onMonth: (Int) -> Void
    var onDay: (Int) -> Void

    private let chartHeight: CGFloat = 66

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(hero.title).font(.system(size: 30, weight: .bold, design: .rounded)).accessibilityIdentifier("ledger-month")
                Text(hero.year).font(.system(.subheadline, design: .rounded, weight: .semibold)).foregroundStyle(Color(uiColor: .secondaryLabel))
            }
            Button(action: onStats) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 3) {
                        Text("Total spent")
                        Text(verbatim: "·")
                        Text("Stats")
                        Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
                    }
                    .font(.caption).foregroundStyle(Color(uiColor: .secondaryLabel))
                    Text(hero.total.formatted).font(.system(size: 38, weight: .semibold, design: .rounded)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.6)
                    Text(verbatim: meta).font(.footnote).foregroundStyle(Color(uiColor: .secondaryLabel))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("ledger-month-total")
            calendar
        }
    }

    private var meta: String {
        [String(localized: "\(hero.count) expenses"), hero.average.map { String(localized: "\($0) daily average") }].compactMap { $0 }.joined(separator: " · ")
    }

    private var calendar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if let selected = hero.selected {
                    Text(verbatim: selected.name).font(.footnote.weight(.semibold))
                    Text(hero.selectedTotal.formatted).font(.system(.footnote, design: .rounded, weight: .semibold)).monospacedDigit().foregroundStyle(Color.accentColor)
                    if selected.isToday { Text("Today").font(.caption).foregroundStyle(Color(uiColor: .secondaryLabel)) }
                }
            }
            .frame(height: 20)
            .accessibilityElement(children: .combine)
            HStack(alignment: .bottom, spacing: 0) {
                if let previous = hero.previous { peek(previous, leading: true) }
                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(hero.bars) { bar($0) }
                }
                if let next = hero.next { peek(next, leading: false) }
            }
            .frame(height: chartHeight + 15)
            .contentShape(Rectangle())
            .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { value in
                let dx = value.translation.width
                guard abs(dx) > max(48, abs(value.translation.height) * 1.5) else { return }
                if dx > 0, hero.previous != nil { onMonth(-1) } else if dx < 0, hero.next != nil { onMonth(1) }
            })
        }
    }

    private func height(_ minor: Int64) -> CGFloat {
        minor > 0 ? max(4, (Double(minor) / Double(hero.scale)).squareRoot() * chartHeight) : 3
    }

    private func bar(_ bar: DailyHero.Bar) -> some View {
        let selected = hero.selected?.day == bar.day
        let fill: Color = bar.isFuture || bar.minor == 0 ? Color.primary.opacity(0.08) : selected ? .accentColor : Color.accentColor.opacity(0.35)
        return Button { onDay(bar.day) } label: {
            VStack(spacing: 3) {
                ZStack(alignment: .bottom) {
                    RoundedRectangle(cornerRadius: 3, style: .continuous).fill(bar.isWeekend ? Color.primary.opacity(0.018) : .clear)
                    RoundedRectangle(cornerRadius: 3, style: .continuous).fill(fill).frame(height: height(bar.minor))
                }
                .frame(height: chartHeight)
                ZStack {
                    if bar.startsWeek || bar.day == 1 {
                        Text(verbatim: "\(bar.day)").font(.system(size: 9, weight: selected ? .bold : .regular)).fixedSize()
                            .foregroundStyle(selected ? Color.accentColor : Color(uiColor: .secondaryLabel))
                    } else if bar.isToday {
                        Circle().fill(Color.accentColor).frame(width: 4, height: 4)
                    }
                }
                .frame(height: 12)
            }
            .padding(.horizontal, 1)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(bar.isFuture)
        .padding(.leading, bar.startsWeek ? 5 : 0)
        .accessibilityLabel(bar.isFuture ? bar.name : "\(bar.name), \(Money(minor: bar.minor, currency: hero.total.currency).formatted)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func peek(_ peek: DailyHero.Peek, leading: Bool) -> some View {
        Button { onMonth(leading ? -1 : 1) } label: {
            VStack(alignment: leading ? .leading : .trailing, spacing: 3) {
                HStack(alignment: .bottom, spacing: 2) {
                    ForEach(Array(peek.minors.enumerated()), id: \.offset) { _, minor in
                        RoundedRectangle(cornerRadius: 2, style: .continuous).fill(minor > 0 ? Color.accentColor : Color.primary.opacity(0.2)).frame(height: height(minor))
                    }
                }
                .opacity(0.35)
                .frame(height: chartHeight, alignment: .bottom)
                Text(verbatim: leading ? "‹ \(peek.label)" : "\(peek.label) ›").font(.system(size: 9)).foregroundStyle(Color(uiColor: .secondaryLabel))
                    .lineLimit(1).fixedSize().frame(height: 12)
            }
            .frame(width: 34)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(leading ? .trailing : .leading, 6)
        .overlay(alignment: leading ? .topTrailing : .topLeading) {
            Path { path in
                path.move(to: .zero)
                path.addLine(to: CGPoint(x: 0, y: chartHeight))
            }
            .stroke(Color.primary.opacity(0.12), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            .frame(width: 1, height: chartHeight)
        }
        .padding(leading ? .trailing : .leading, 6)
        .accessibilityLabel(leading ? String(localized: "Previous Month") : String(localized: "Next Month"))
        .accessibilityValue(peek.label)
        .accessibilityIdentifier(leading ? "month-previous" : "month-next")
    }
}
