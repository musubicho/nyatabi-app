import ActivityKit
import SwiftUI
import WidgetKit

struct TripLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TripActivityAttributes.self) { context in
            TripActivityLockView(display: TripActivityDisplay(context.state, isStale: context.isStale), ledgerId: context.attributes.ledgerId)
                .activityBackgroundTint(Color.cardBackground)
                .activitySystemActionForegroundColor(Color.widgetAccent)
        } dynamicIsland: { context in
            let display = TripActivityDisplay(context.state, isStale: context.isStale)
            let link = display.state.plan.map { WidgetLink(.plan, ledgerId: context.attributes.ledgerId, planId: $0.id).url }
                ?? WidgetLink(.open, ledgerId: context.attributes.ledgerId).url
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    TripActivityIcon(symbol: display.symbol).padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: display.caption).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        Text(verbatim: display.title).font(.body.weight(.semibold)).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    TripActivityTrailing(display: display).frame(maxWidth: 90, alignment: .trailing).padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 10) {
                        if display.state.phase == .onBoard, let progress = display.state.progress {
                            TripActivityRide(progress: progress, plan: display.state.plan)
                        }
                        Link(destination: WidgetLink(.stats, ledgerId: context.attributes.ledgerId).url) {
                            TripActivityFooter(display: display)
                        }
                        .tint(.primary)
                    }
                    .padding(.horizontal, 4)
                }
            } compactLeading: {
                TripActivityIcon(symbol: display.symbol, size: 24)
            } compactTrailing: {
                TripActivityCompactTrailing(display: display)
            } minimal: {
                TripActivityIcon(symbol: display.symbol, size: 24)
            }
            .widgetURL(link)
            .keylineTint(Color.widgetAccent)
        }
    }
}

private struct TripActivityCompactTrailing: View {
    var display: TripActivityDisplay

    var body: some View {
        if #available(iOS 27.0, *) {
            TripActivityNarrowAware(display: display)
        } else {
            TripActivityCompactTimer(display: display)
        }
    }
}

@available(iOS 27.0, *)
private struct TripActivityNarrowAware: View {
    var display: TripActivityDisplay
    @Environment(\.isDynamicIslandLimitedInWidth) private var limited

    var body: some View {
        if !limited { TripActivityCompactTimer(display: display) }
    }
}

private struct TripActivityCompactTimer: View {
    var display: TripActivityDisplay

    var body: some View {
        TripActivityTrailing(display: display)
            .font(.system(.callout, design: .rounded, weight: .semibold))
            .frame(maxWidth: 56, alignment: .trailing)
    }
}
