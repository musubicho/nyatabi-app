import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

struct OutingLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: OutingActivityAttributes.self) { context in
            OutingLockView(attributes: context.attributes, state: context.state)
                .activityBackgroundTint(Color.cardBackground)
                .activitySystemActionForegroundColor(Color.widgetAccent)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    OutingIcon().padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Recording This Outing").font(.body.weight(.semibold)).lineLimit(1)
                        OutingStopCaption(stopsAt: context.attributes.stopsAt).font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    OutingShapeView(shape: context.state.shape).frame(width: 40, height: 40).padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    OutingFigures(attributes: context.attributes, state: context.state).padding(.horizontal, 4)
                }
            } compactLeading: {
                OutingIcon(size: 24)
            } compactTrailing: {
                OutingDistance(meters: context.state.meters).font(.caption.weight(.semibold)).monospacedDigit()
            } minimal: {
                OutingIcon(size: 24)
            }
            .widgetURL(WidgetLink(.home).url)
            .keylineTint(Color.widgetAccent)
        }
    }
}

private struct OutingLockView: View {
    var attributes: OutingActivityAttributes
    var state: OutingActivityAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                OutingIcon()
                VStack(alignment: .leading, spacing: 2) {
                    Text("Recording This Outing").font(.headline)
                    OutingStopCaption(stopsAt: attributes.stopsAt).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Button(intent: RecordOutingIntent(value: false)) { Text("Stop") }
                    .buttonStyle(.glass).controlSize(.small)
            }
            HStack(alignment: .bottom) {
                OutingFigures(attributes: attributes, state: state)
                Spacer(minLength: 8)
                OutingShapeView(shape: state.shape).frame(width: 56, height: 56)
            }
        }
        .padding(16)
        .widgetURL(WidgetLink(.home).url)
    }
}

private struct OutingFigures: View {
    var attributes: OutingActivityAttributes
    var state: OutingActivityAttributes.ContentState

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 20) {
            VStack(alignment: .leading, spacing: 0) {
                OutingDistance(meters: state.meters).font(.system(.title2, design: .rounded, weight: .semibold)).monospacedDigit()
                Text("Distance").font(.caption2).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(timerInterval: attributes.startedAt...attributes.stopsAt, countsDown: false)
                    .font(.system(.title2, design: .rounded, weight: .semibold)).monospacedDigit()
                Text("Duration").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}

private struct OutingDistance: View {
    var meters: Double

    var body: some View {
        Text(Measurement(value: meters, unit: UnitLength.meters), format: .measurement(width: .abbreviated, usage: .road))
    }
}

private struct OutingStopCaption: View {
    var stopsAt: Date

    var body: some View {
        Text("Stops at home or at \(stopsAt.formatted(date: .omitted, time: .shortened))")
    }
}

private struct OutingIcon: View {
    var size: CGFloat = 32

    var body: some View {
        Image("musubi-walk").resizable().scaledToFit().padding(size * 0.18)
            .frame(width: size, height: size)
            .background(Color.widgetAccent.opacity(0.16), in: RoundedRectangle(cornerRadius: size / 4, style: .continuous))
            .accessibilityHidden(true)
    }
}

private struct OutingShapeView: View {
    var shape: [OutingShape.Point]

    var body: some View {
        Canvas { context, size in
            guard let first = shape.first else { return }
            var path = Path()
            path.move(to: CGPoint(x: first.x * size.width, y: first.y * size.height))
            for point in shape.dropFirst() { path.addLine(to: CGPoint(x: point.x * size.width, y: point.y * size.height)) }
            context.stroke(path, with: .color(.widgetAccent), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
        }
        .accessibilityHidden(true)
    }
}
