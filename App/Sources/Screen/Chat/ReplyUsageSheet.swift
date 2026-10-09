import LedgerDomain
import SwiftUI
import UIKit

extension UIViewController {
    func presentReplyUsage(_ reply: UsageReply) {
        let host = UIHostingController(rootView: ReplyUsageSheet(reply: reply))
        host.sheetPresentationController?.detents = [.medium(), .large()]
        present(host, animated: true)
    }
}

struct ReplyUsageSheet: View {
    var reply: UsageReply
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.l) {
                    header
                    UsageTimeline(rows: reply.rows)
                    InputTokensCard(requests: reply.requests)
                }
                .padding(Spacing.l)
            }
            .background(Color.pageBackground)
            .navigationTitle("This reply")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) {
                Button("Done", systemImage: "checkmark") { dismiss() }
            } }
        }
    }

    private var header: some View {
        HStack(alignment: .lastTextBaseline, spacing: Spacing.m) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: UsageFormat.seconds(reply.elapsed))
                    .font(.system(.largeTitle, design: .rounded, weight: .semibold))
                Text(verbatim: String(localized: "first token \(UsageFormat.millis(reply.ttftMs)) · \(reply.output) out · \(UsageFormat.tokenSpeed(reply.outputSpeed))"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 2) {
                Text(verbatim: UsageFormat.cost(reply.costMicros))
                    .font(.system(.title3, design: .rounded, weight: .semibold))
                Text("\(reply.rows.count) requests")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .monospacedDigit()
        .padding(.horizontal, Spacing.xs)
        .accessibilityElement(children: .combine)
    }
}

private struct UsageTimeline: View {
    var rows: [UsageRow]

    private var start: Date { rows.map(\.startedAt).min() ?? .now }
    private var span: TimeInterval { max((rows.map(\.createdAt).max() ?? start).timeIntervalSince(start), 0.1) }

    var body: some View {
        let ordered = rows.sorted { $0.startedAt < $1.startedAt }
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Spacing.m) {
                swatch(TimelineColor.waiting, "waiting")
                swatch(TimelineColor.streaming, "streaming")
                Spacer(minLength: 0)
                Text(verbatim: "0 – \(UsageFormat.seconds(span))").monospacedDigit()
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, Spacing.l)
            .padding(.top, Spacing.m)
            .padding(.bottom, Spacing.xs)
            ForEach(Array(ordered.enumerated()), id: \.offset) { index, row in
                if index > 0 { Divider().padding(.leading, Spacing.l) }
                let offset = row.startedAt.timeIntervalSince(start)
                NavigationLink {
                    RequestUsageView(row: row, offset: offset)
                } label: {
                    TimelineRow(row: row, start: offset / span, scale: 1 / span)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.bottom, Spacing.xs)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
    }

    private func swatch(_ color: Color, _ title: LocalizedStringKey) -> some View {
        HStack(spacing: Spacing.xs) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 10, height: 8)
            Text(title)
        }
    }
}

private enum TimelineColor {
    static let waiting = Color.secondary.opacity(0.25)
    static let streaming = Color.primary.opacity(0.7)
}

private struct TimelineRow: View {
    var row: UsageRow
    var start: Double
    var scale: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: Spacing.s) {
                Text(verbatim: row.kind)
                    .fontWeight(.medium)
                    .foregroundStyle(row.isModelRequest ? .primary : .secondary)
                if row.cold {
                    Text("cold")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.kin)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.kin.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                Spacer(minLength: 0)
                Text(verbatim: UsageFormat.cost(row.costMicros))
                    .font(.system(.subheadline, design: .rounded, weight: .semibold))
                    .monospacedDigit()
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .font(.subheadline)
            bar
            Text(caption)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(.horizontal, Spacing.l)
        .padding(.vertical, Spacing.m)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var bar: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.08))
                if let duration = row.durationMs {
                    let wait = Double(min(row.ttftMs ?? 0, duration)) / 1000 * scale
                    let stream = Double(duration) / 1000 * scale - wait
                    HStack(spacing: 0) {
                        TimelineColor.waiting.frame(width: width * wait)
                        TimelineColor.streaming.frame(width: width * stream)
                    }
                    .frame(width: max(width * (wait + stream), 3), alignment: .leading)
                    .clipShape(Capsule())
                    .offset(x: width * start)
                }
            }
        }
        .frame(height: 10)
        .accessibilityHidden(true)
    }

    private var caption: AttributedString {
        var parts: [String] = []
        if row.isModelRequest, let ttft = row.ttftMs, let duration = row.durationMs {
            parts.append(String(localized: "\(UsageFormat.millis(ttft)) wait"))
            parts.append(String(localized: "\(UsageFormat.millis(duration - ttft)) at \(UsageFormat.tokenSpeed(row.outputSpeed))"))
        }
        parts.append(String(localized: "\(UsageFormat.tokens(row.requestTokens)) in"))
        if !row.isModelRequest { parts.append(String(localized: "\(row.output) out")) }
        if row.searches > 0 { parts.append(String(localized: "\(row.searches) searches")) }
        var text = AttributedString(parts.joined(separator: " · "))
        guard row.isModelRequest else { return text }
        let wrote = row.cold && row.requestCacheWrite > 0
        var cache = AttributedString(wrote
            ? String(localized: "wrote \(UsageFormat.tokens(row.requestCacheWrite)) to cache")
            : String(localized: "\(UsageFormat.percent(row.hitRate)) hit"))
        cache.foregroundColor = wrote ? .kin : .matcha
        text += AttributedString(" · ")
        text += cache
        return text
    }
}

private struct InputTokensCard: View {
    var requests: [UsageRow]

    var body: some View {
        let read = requests.reduce(0) { $0 + $1.requestCacheRead }
        let write = requests.reduce(0) { $0 + $1.requestCacheWrite }
        let uncached = requests.reduce(0) { $0 + $1.requestInput }
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Input").fontWeight(.medium)
                Spacer(minLength: 0)
                Text(verbatim: String(localized: "\(UsageFormat.tokens(read + write + uncached)) tokens"))
                    .font(.system(.subheadline, design: .rounded, weight: .semibold))
                    .monospacedDigit()
            }
            .font(.subheadline)
            UsageBar(read: read, write: write, total: read + write + uncached, height: 12)
            HStack(alignment: .top, spacing: Spacing.s) {
                amount(UsageColor.read, "Cache read", read)
                amount(UsageColor.write, "Cache write", write)
                amount(UsageColor.uncached, "Uncached", uncached)
            }
        }
        .padding(.horizontal, Spacing.l)
        .padding(.vertical, 14)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
    }

    private func amount(_ color: Color, _ title: LocalizedStringKey, _ count: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: Spacing.xs) {
                Circle().fill(color).frame(width: 8, height: 8)
                Text(title)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            Text(verbatim: UsageFormat.tokens(count))
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct UsageBar: View {
    var read: Int
    var write: Int
    var total: Int
    var height: CGFloat = 8

    var body: some View {
        GeometryReader { proxy in
            let scale = proxy.size.width / CGFloat(max(total, 1))
            HStack(spacing: 0) {
                UsageColor.read.frame(width: CGFloat(read) * scale)
                UsageColor.write.frame(width: CGFloat(write) * scale)
                UsageColor.uncached
            }
        }
        .frame(height: height)
        .clipShape(Capsule())
        .accessibilityHidden(true)
    }
}
