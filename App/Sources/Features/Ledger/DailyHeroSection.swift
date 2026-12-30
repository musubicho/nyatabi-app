import LedgerDomain
import SwiftUI

@Observable
final class MonthSwipe {
    var offset: CGFloat = 0
    var previous: DailyHero?
    var next: DailyHero?
    @ObservationIgnored var page: CGFloat = 1

    func reset() {
        offset = 0
        previous = nil
        next = nil
    }
}

struct DailyHeroPager: View {
    var hero: DailyHero
    var swipe: MonthSwipe
    var onPickMonth: () -> Void
    var onStats: () -> Void
    var onYearStats: () -> Void = {}
    var onAllStats: () -> Void = {}
    var onMonth: (Int) -> Void
    var onDay: (Int) -> Void

    private let cardPadding: CGFloat = 18

    var body: some View {
        let progress = min(1, abs(swipe.offset) / swipe.page)
        ZStack(alignment: .top) {
            if let previous = swipe.previous { neighbor(previous).offset(x: swipe.offset - swipe.page).opacity(progress) }
            DailyHeroSection(hero: hero, onPickMonth: onPickMonth, onStats: onStats, onYearStats: onYearStats, onAllStats: onAllStats, onMonth: onMonth, onDay: onDay)
                .offset(x: swipe.offset).opacity(1 - progress)
            if let next = swipe.next { neighbor(next).offset(x: swipe.offset + swipe.page).opacity(progress) }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { swipe.page = $0 + cardPadding * 2 }
        .padding(.horizontal, cardPadding)
        .clipped()
        .padding(.horizontal, -cardPadding)
    }

    private func neighbor(_ hero: DailyHero) -> some View {
        DailyHeroSection(hero: hero, onPickMonth: {}, onStats: {}, onMonth: { _ in }, onDay: { _ in })
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

struct DailyHeroSection: View {
    var hero: DailyHero
    var onPickMonth: () -> Void
    var onStats: () -> Void
    var onYearStats: () -> Void = {}
    var onAllStats: () -> Void = {}
    var onMonth: (Int) -> Void
    var onDay: (Int) -> Void

    private let chartHeight: CGFloat = 66

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button(action: onPickMonth) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(hero.title).font(.system(size: 30, weight: .bold, design: .rounded)).accessibilityIdentifier("ledger-month")
                    Text(hero.year).font(.system(.subheadline, design: .rounded, weight: .semibold)).foregroundStyle(Color(uiColor: .secondaryLabel))
                    Image(systemName: "chevron.down").font(.caption.weight(.bold)).foregroundStyle(Color(uiColor: .secondaryLabel))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text("Choose Month"))
            Button(action: onStats) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 3) {
                        Text(verbatim: hero.totalTitle)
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
            if hero.allTotal.minor > 0 { ranges }
            calendar
        }
    }

    // The year and everything ever spent stay in view, so an empty month never reads as nothing spent.
    private var ranges: some View {
        HStack(spacing: Spacing.l) {
            range(hero.rangeTitle, hero.rangeTotal, id: "ledger-year-total", action: onYearStats)
            range(String(localized: "All time"), hero.allTotal, id: "ledger-all-total", action: onAllStats)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Spacing.m).padding(.vertical, 10)
        .background(Color.pageBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func range(_ title: String, _ value: Money, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(verbatim: title).foregroundStyle(Color(uiColor: .secondaryLabel))
                Text(value.formatted).font(.system(.footnote, design: .rounded, weight: .semibold)).monospacedDigit()
                Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(Color(uiColor: .tertiaryLabel))
            }
            .font(.footnote).lineLimit(1).minimumScaleFactor(0.8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(id)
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
