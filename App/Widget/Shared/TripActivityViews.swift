import LedgerDomain
import SwiftUI

struct TripActivityDisplay: Hashable {
    var state: TripActivityAttributes.ContentState
    var outdated: Bool

    init(_ state: TripActivityAttributes.ContentState, isStale: Bool) {
        var state = state
        var outdated = isStale
        if isStale, state.phase == .upcoming, let later = state.later {
            state.plan = later
            state.later = nil
            outdated = false
        }
        self.state = state
        self.outdated = outdated
    }

    var symbol: String { state.plan.map { PlanStyle.symbol(for: $0.kind) } ?? "checkmark.circle" }

    var caption: String {
        let time = state.plan?.start.formatted(date: .omitted, time: .shortened) ?? ""
        switch state.phase {
        case .upcoming: return String(localized: "Up next · \(time)")
        case .onBoard: return String(localized: "On board · \(state.plan?.title ?? "")")
        case .missedDeparture: return String(localized: "Departure time passed · \(time)")
        case .departed: return String(localized: "Departed · \(time)")
        case .dayDone: return String(localized: "Day \(state.day) of \(state.dayCount)")
        }
    }

    var title: String {
        switch state.phase {
        case .dayDone: String(localized: "Today's done")
        default: state.plan?.title ?? ""
        }
    }
}

struct TripActivityIcon: View {
    var symbol: String
    var size: CGFloat = 32

    var body: some View {
        Group {
            if let name = MusubiIcon.assetName(for: symbol) { Image(name).resizable().scaledToFit() }
            else { Image(systemName: symbol).resizable().scaledToFit().foregroundStyle(Color.widgetAccent) }
        }
        .frame(width: size * 0.56, height: size * 0.56)
        .frame(width: size, height: size)
        .background(Color.widgetAccent.opacity(0.16), in: RoundedRectangle(cornerRadius: size / 4, style: .continuous))
    }
}

struct TripActivityTrailing: View {
    var display: TripActivityDisplay

    var body: some View {
        Group {
            switch display.state.phase {
            case .upcoming:
                if let start = display.state.plan?.start, start > .now { Text(timerInterval: Date.now...start, countsDown: true, showsHours: true) }
            case .onBoard:
                if let arrival = display.state.progress?.arrival, arrival > .now { Text(timerInterval: Date.now...arrival, countsDown: true, showsHours: true) }
            case .departed:
                if let start = display.state.plan?.start { Text(start, style: .timer) }
            case .missedDeparture, .dayDone:
                EmptyView()
            }
        }
        .font(.system(.title3, design: .rounded, weight: .semibold))
        .monospacedDigit()
        .multilineTextAlignment(.trailing)
    }
}

struct TripActivityHeader: View {
    var display: TripActivityDisplay

    var body: some View {
        HStack(spacing: 12) {
            TripActivityIcon(symbol: display.symbol)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: display.caption).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Text(verbatim: display.title).font(.body.weight(.semibold)).lineLimit(1)
            }
            Spacer(minLength: 8)
            TripActivityTrailing(display: display).frame(maxWidth: 110, alignment: .trailing)
        }
    }
}

struct TripActivityRide: View {
    var progress: TripActivityProgress
    var plan: TripActivityAttributes.Stop?

    var body: some View {
        VStack(spacing: 6) {
            ProgressView(timerInterval: progress.startedAt...max(progress.arrival, progress.startedAt.addingTimeInterval(60)), countsDown: false) {
                EmptyView()
            } currentValueLabel: {
                EmptyView()
            }
            .tint(Color.widgetAccent)
            HStack {
                Text(progress.startedAt, style: .time)
                Spacer()
                if let meters = progress.remainingMeters {
                    Text(Measurement(value: meters / 1_000, unit: UnitLength.kilometers), format: .measurement(width: .abbreviated, usage: .road))
                    Spacer()
                }
                Text(progress.arrival, style: .time)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .monospacedDigit()
        }
    }
}

struct TripActivityFooter: View {
    var display: TripActivityDisplay

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            switch display.state.spend {
            case .shown(let money, let count):
                spend(money.formatted, count: riding ? nil : count)
            case .masked(let currency, let count):
                spend((AmountInput.symbol(for: currency) ?? currency) + "••••", count: riding ? nil : count)
            case .hidden:
                EmptyView()
            }
            Spacer(minLength: 8)
            if display.outdated {
                Text("May be out of date").foregroundStyle(.orange)
            } else if riding, let later = display.state.later {
                Text("Later · \(later.start.formatted(date: .omitted, time: .shortened)) \(later.title)").lineLimit(1).truncationMode(.tail)
            } else if display.state.phase != .dayDone {
                Text("Day \(display.state.day) of \(display.state.dayCount)")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private var riding: Bool { display.state.phase == .onBoard }

    private func spend(_ amount: String, count: Int?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("Today")
            Text(verbatim: amount).font(.system(.callout, design: .rounded, weight: .semibold)).foregroundStyle(.primary).monospacedDigit()
                .privacySensitive()
            if let count { Text("\(count) expenses") }
        }
        .lineLimit(1)
        .fixedSize()
    }
}

struct TripActivityLockView: View {
    var display: TripActivityDisplay
    var ledgerId: EntityID

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TripActivityHeader(display: display)
            if display.state.phase == .onBoard, let progress = display.state.progress {
                TripActivityRide(progress: progress, plan: display.state.plan)
            }
            if let meters = display.state.outingMeters {
                Text("Recording This Outing · \(Measurement(value: meters, unit: UnitLength.meters), format: .measurement(width: .abbreviated, usage: .road))")
                    .font(.caption.weight(.medium)).foregroundStyle(Color.widgetAccent)
            }
            Rectangle().fill(.separator).frame(height: 1 / 3)
            Link(destination: WidgetLink(.stats, ledgerId: ledgerId).url) {
                TripActivityFooter(display: display)
            }
            .tint(.primary)
        }
        .padding(16)
        .widgetURL(display.state.plan.map { WidgetLink(.plan, ledgerId: ledgerId, planId: $0.id).url } ?? WidgetLink(.open, ledgerId: ledgerId).url)
    }
}
