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
                    HStack(spacing: Spacing.s) {
                        tile("Time", UsageFormat.seconds(reply.elapsed))
                        tile("TTFT", UsageFormat.millis(reply.ttftMs))
                        tile("Output", UsageFormat.speed(reply.outputSpeed))
                        tile("Hit", UsageFormat.percent(reply.hitRate))
                    }
                    legend
                    VStack(spacing: 0) {
                        ForEach(Array(reply.rows.enumerated()), id: \.offset) { index, row in
                            if index > 0 { Divider() }
                            if let prompt = row.prompt {
                                NavigationLink {
                                    UsagePromptView(number: index + 1, prompt: prompt)
                                } label: {
                                    RequestUsageRow(number: index + 1, row: row)
                                }
                                .buttonStyle(.plain)
                            } else {
                                RequestUsageRow(number: index + 1, row: row)
                            }
                        }
                    }
                    .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
                    if reply.cold, let first = reply.requests.first {
                        Text("Cold: the first request wrote \(first.requestCacheWrite) tokens to cache.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(Spacing.l)
            }
            .background(Color.pageBackground)
            .toolbar { ToolbarItem(placement: .confirmationAction) {
                Button("Done", systemImage: "checkmark") { dismiss() }
            } }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("This reply")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
            Text(verbatim: UsageFormat.cost(reply.costMicros))
                .font(.system(.largeTitle, design: .rounded, weight: .semibold))
                .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    private func tile(_ title: LocalizedStringKey, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(verbatim: value)
                .font(.system(.headline, design: .rounded, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var legend: some View {
        HStack(spacing: Spacing.m) {
            swatch(UsageColor.read, "Cache read")
            swatch(UsageColor.write, "Cache write")
            swatch(UsageColor.uncached, "Uncached")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private func swatch(_ color: Color, _ title: LocalizedStringKey) -> some View {
        HStack(spacing: Spacing.xs) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(title)
        }
    }
}

struct RequestUsageRow: View {
    var number: Int
    var row: UsageRow

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: Spacing.s) {
                Text(verbatim: "#\(number)")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Text(verbatim: row.kind)
                    .fontWeight(.medium)
                Spacer(minLength: 0)
                Text(verbatim: UsageFormat.cost(row.costMicros))
                    .font(.system(.subheadline, design: .rounded, weight: .semibold))
                    .monospacedDigit()
            }
            .font(.subheadline)
            UsageBar(read: row.requestCacheRead, write: row.requestCacheWrite, total: row.requestTokens)
            Text(verbatim: caption)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, Spacing.l)
        .padding(.vertical, Spacing.m)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var caption: String {
        var parts: [String] = []
        if let ttft = row.ttftMs { parts.append("ttft " + UsageFormat.millis(ttft)) }
        if let duration = row.durationMs { parts.append(UsageFormat.millis(duration)) }
        if let speed = row.outputSpeed { parts.append(String(format: "%.0f tok/s", speed)) }
        parts.append("in " + UsageFormat.tokens(row.requestTokens))
        parts.append(row.cold ? String(localized: "write \(UsageFormat.tokens(row.requestCacheWrite))") : String(localized: "hit \(UsageFormat.percent(row.hitRate))"))
        parts.append("out \(row.output)")
        return parts.joined(separator: " · ")
    }
}

struct UsagePromptView: View {
    var number: Int
    var prompt: String

    var body: some View {
        ScrollView {
            Text(verbatim: prompt)
                .font(.caption.monospaced())
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Spacing.l)
        }
        .background(Color.pageBackground)
        .navigationTitle(Text(verbatim: "#\(number)"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .primaryAction) {
            ShareLink(item: prompt)
        } }
    }
}

struct UsageBar: View {
    var read: Int
    var write: Int
    var total: Int

    var body: some View {
        GeometryReader { proxy in
            let scale = proxy.size.width / CGFloat(max(total, 1))
            HStack(spacing: 0) {
                UsageColor.read.frame(width: CGFloat(read) * scale)
                UsageColor.write.frame(width: CGFloat(write) * scale)
                UsageColor.uncached
            }
        }
        .frame(height: 8)
        .clipShape(Capsule())
        .accessibilityHidden(true)
    }
}
