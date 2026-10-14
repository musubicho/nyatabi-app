import AppIntents
import LedgerDomain
import SwiftUI
import WidgetKit

extension Color {
    // WidgetKit renders Color.accentColor with the system tint instead of the extension's AccentColor asset.
    static var widgetAccent: Color { Color("AccentColor") }
}

enum WidgetText {
    static func amount(_ money: Money, _ face: WidgetFace) -> String {
        guard face.showsAmounts else { return (AmountInput.symbol(for: money.currency) ?? money.currency) + "••••" }
        return (face.approximate ? "≈" : "") + money.formatted
    }

    static func header(_ header: WidgetFace.Header) -> Text? {
        switch header {
        case .none: nil
        case .day(let day, let count): Text("Day \(day)/\(count)")
        case .ended: Text("Ended")
        case .month(let month): Text(monthTitle(month))
        }
    }

    static func monthTitle(_ month: String) -> String {
        guard let date = LocalClock.instant(month + "-01", "12:00", "UTC") else { return month }
        return date.formatted(Date.FormatStyle(timeZone: .gmt).month(.wide))
    }

    static func spendLabel(_ label: WidgetFace.SpendLabel, short: Bool = false) -> Text {
        switch label {
        case .today(let count): short ? Text("Today") : Text("Today · \(count) expenses")
        case .recorded: Text("Recorded")
        case .month: Text("Spent this month")
        case .trip: Text("Trip total")
        }
    }

    static func when(_ plan: WidgetPlan, today: String) -> String {
        guard plan.localDate != today, let day = LocalClock.instant(plan.localDate, "12:00", "UTC") else { return plan.localTime }
        return day.formatted(Date.FormatStyle(timeZone: .gmt).month(.abbreviated).day())
    }

    static func time(_ plan: WidgetPlan, today: String) -> String {
        plan.localDate == today ? plan.localTime : when(plan, today: today) + " " + plan.localTime
    }

    static func planTitle(_ plan: WidgetPlan, today: String) -> AttributedString {
        var time = AttributedString(time(plan, today: today))
        time.foregroundColor = Color.widgetAccent
        return time + AttributedString(" " + plan.title)
    }

    static func relative(_ date: Date) -> Text {
        Text(.currentDate, format: .reference(to: date, allowedFields: [.day, .hour, .minute], maxFieldCount: 1))
    }
}

struct WidgetHeader: View {
    var face: WidgetFace

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(face.isTrip ? Color.widgetAccent : Color.kin).frame(width: 7, height: 7)
            if let switcher = face.switcher {
                Button(intent: CycleTripIntent(current: face.ledgerId)) {
                    HStack(spacing: 4) {
                        Text(face.name).lineLimit(1).layoutPriority(1)
                        Text(verbatim: "\(switcher.index)/\(switcher.count)").foregroundStyle(.secondary).monospacedDigit()
                        Image(systemName: "arrow.left.arrow.right").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Switch Trip"))
            } else {
                Text(face.name).lineLimit(1).layoutPriority(1)
            }
            if face.switcher == nil, let header = WidgetText.header(face.header) {
                header.foregroundStyle(.secondary).fontWeight(.medium).lineLimit(1)
            }
        }
        .font(.system(size: 13, weight: .semibold))
    }
}

struct WidgetPrimary: View {
    var face: WidgetFace
    var primary: WidgetFace.Primary

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            switch primary {
            case .spend(let label, let money):
                WidgetText.spendLabel(label).font(.caption).foregroundStyle(.secondary)
                amount(WidgetText.amount(money, face))
            case .balance(let net):
                Text(net.minor < 0 ? "You owe" : "You're owed").font(.caption).foregroundStyle(.secondary)
                amount(WidgetText.amount(Money(minor: abs(net.minor), currency: net.currency), face))
                    .foregroundStyle(net.minor < 0 ? Color.primary : Color.matcha)
            case .plan(let plan):
                HStack(spacing: 3) {
                    Text("Next stop")
                    Text(verbatim: "·")
                    WidgetText.relative(plan.start)
                }
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Text(WidgetText.planTitle(plan, today: face.today))
                    .font(.system(size: 19, weight: .semibold)).lineLimit(2).minimumScaleFactor(0.8)
                if let route = plan.route { Text(route).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            case .countdown(let days):
                Text("Leaving in").font(.caption).foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(days, format: .number).font(.system(size: 44, weight: .bold, design: .rounded)).foregroundStyle(Color.widgetAccent)
                    (days == 1 ? Text("day") : Text("days")).font(.subheadline.weight(.semibold))
                }
            }
        }
    }

    private func amount(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.system(size: 28, weight: .semibold, design: .rounded)).monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.55)
            .privacySensitive()
    }
}

struct WidgetSecondary: View {
    var face: WidgetFace
    var secondary: WidgetFace.Secondary

    var body: some View {
        HStack(spacing: 5) {
            switch secondary {
            case .plan(let plan):
                kindIcon(plan.kind)
                Text(WidgetText.when(plan, today: face.today)).fontWeight(.semibold).monospacedDigit()
                Text(plan.title).foregroundStyle(.secondary)
            case .spend(let label, let money):
                WidgetText.spendLabel(label, short: true).foregroundStyle(.secondary)
                Text(verbatim: WidgetText.amount(money, face)).fontWeight(.semibold).monospacedDigit().privacySensitive()
            case .countdown(let days):
                Text("Leaving in \(days) days").foregroundStyle(.secondary)
            case .counterpart(let name, let others):
                if let name {
                    Text(name).fontWeight(.semibold)
                    if others > 0 { Text(verbatim: "+\(others)").foregroundStyle(.secondary) }
                } else {
                    Text("Tap to settle").foregroundStyle(.secondary)
                }
            case .latest(let title, let money):
                Text("Latest").foregroundStyle(.secondary)
                Text(title).fontWeight(.semibold)
                Text(verbatim: WidgetText.amount(money, face)).foregroundStyle(.secondary).monospacedDigit().privacySensitive()
            case .settled:
                Text("Settled up").foregroundStyle(Color.matcha).fontWeight(.semibold)
            }
        }
        .font(.caption)
        .lineLimit(1)
        .minimumScaleFactor(0.85)
    }

    private func kindIcon(_ kind: PlanKind) -> some View {
        Group {
            if let name = MusubiIcon.assetName(for: PlanStyle.symbol(for: kind)) { Image(name).resizable().scaledToFit() }
            else { Image(systemName: PlanStyle.symbol(for: kind)).resizable().scaledToFit().foregroundStyle(Color.widgetAccent) }
        }
        .frame(width: 13, height: 13)
    }
}

struct WidgetBackdrop: View {
    enum Mascot { case peek, lock }

    var mascot: Mascot?
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        ZStack {
            Color.cardBackground
            if renderingMode == .fullColor, let mascot {
                switch mascot {
                case .peek:
                    Image("Mascot").resizable().scaledToFit().frame(width: 104, height: 104)
                        .mask(LinearGradient(stops: [.init(color: .black, location: 0.3), .init(color: .clear, location: 0.78)],
                                             startPoint: .topTrailing, endPoint: .bottomLeading))
                        .opacity(0.28)
                        .offset(x: 26, y: -18)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                case .lock:
                    Image("LockMascot").resizable().scaledToFit().frame(width: 128, height: 128)
                        .mask(LinearGradient(stops: [.init(color: .black, location: 0.45), .init(color: .clear, location: 0.85)],
                                             startPoint: .bottomTrailing, endPoint: .topLeading))
                        .opacity(0.9)
                        .offset(x: 22, y: 26)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                }
            }
        }
        .accessibilityHidden(true)
    }
}
