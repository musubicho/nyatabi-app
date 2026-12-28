import Charts
import LedgerDomain
import LedgerPersistence
import LedgerSync
import SwiftUI
import UIKit

struct ConversationUsageView: View {
    var subtitle: String
    var prompts: [String: String]
    var load: () async throws -> [UsageRow]
    var onSelect: (UsageReply) -> Void

    @State private var rows: [UsageRow]?
    @State private var failed = false

    private var replies: [UsageReply] { UsageReply.group(rows ?? []) }

    var body: some View {
        ScrollView {
            if let rows {
                content(rows)
            } else if failed {
                Text("Usage is unavailable here.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(Spacing.xl)
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(Spacing.xl)
            }
        }
        .background(Color.pageBackground)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(action: copy) { Label("Copy as JSON", musubi: "doc.on.doc") }
                    .disabled(rows?.isEmpty ?? true)
            }
        }
        .task {
            do { rows = try await load() } catch { failed = true }
        }
    }

    private func content(_ rows: [UsageRow]) -> some View {
        let stats = UsageStats(rows: rows)
        return VStack(alignment: .leading, spacing: Spacing.l) {
            Text(verbatim: String(localized: "\(subtitle) · \(replies.count) turns · \(rows.count) requests"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: Spacing.s), GridItem(.flexible())], spacing: Spacing.s) {
                tile("Cost", UsageFormat.cost(stats.costMicros), String(localized: "\(rows.count) requests"))
                tile("Cache hit", UsageFormat.percent(stats.hitRate), String(localized: "steady \(UsageFormat.percent(stats.steadyHitRate)) · \(stats.coldCount) cold"))
                tile("Output speed", UsageFormat.speed(stats.speedP50), "p90 \(UsageFormat.speed(stats.speedP90))")
                tile("Time to first token", UsageFormat.seconds(stats.ttftP50.map { $0 / 1000 }), "p90 \(UsageFormat.seconds(stats.ttftP90.map { $0 / 1000 }))")
            }
            chart
            list
        }
        .padding(Spacing.l)
    }

    private func tile(_ title: LocalizedStringKey, _ value: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(verbatim: value)
                .font(.system(.title2, design: .rounded, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(verbatim: detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private struct Segment: Identifiable {
        let turn: Int
        let part: String
        let tokens: Int
        var id: String { "\(turn)-\(part)" }
    }

    private var segments: [Segment] {
        replies.enumerated().flatMap { index, reply -> [Segment] in
            guard let row = reply.rows.last(where: { $0.kind == "turn" }) ?? reply.requests.last else { return [] }
            return [
                Segment(turn: index + 1, part: "Cache read", tokens: row.requestCacheRead),
                Segment(turn: index + 1, part: "Cache write", tokens: row.requestCacheWrite),
                Segment(turn: index + 1, part: "Uncached", tokens: row.requestInput),
            ]
        }
    }

    private var chart: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text("Prompt per turn").font(.subheadline.weight(.medium))
            Chart {
                ForEach(segments) { segment in
                    BarMark(x: .value("Turn", segment.turn), y: .value("Tokens", segment.tokens))
                        .foregroundStyle(by: .value("Part", segment.part))
                }
                ForEach(Array(replies.enumerated()).filter { $0.element.rows.contains { $0.kind == "compaction" } }, id: \.offset) { index, reply in
                    PointMark(x: .value("Turn", index + 1), y: .value("Tokens", reply.requests.map(\.requestTokens).max() ?? 0))
                        .opacity(0)
                        .annotation(position: .top, spacing: 2) {
                            Text("compact").font(.caption2).foregroundStyle(Color.kin)
                        }
                }
            }
            .chartForegroundStyleScale(["Cache read": UsageColor.read, "Cache write": UsageColor.write, "Uncached": UsageColor.uncached])
            .chartLegend(.hidden)
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 6)) }
            .frame(height: 160)
            HStack(spacing: Spacing.m) {
                swatch(UsageColor.read, "Cache read")
                swatch(UsageColor.write, "Cache write")
                swatch(UsageColor.uncached, "Uncached")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(Spacing.m)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
    }

    private func swatch(_ color: Color, _ title: LocalizedStringKey) -> some View {
        HStack(spacing: Spacing.xs) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(title)
        }
    }

    private var list: some View {
        let numbered = Array(replies.enumerated()).reversed()
        return VStack(spacing: 0) {
            ForEach(Array(numbered.enumerated()), id: \.offset) { position, item in
                if position > 0 { Divider() }
                Button { onSelect(item.element) } label: { turn(item.offset + 1, item.element) }
                    .buttonStyle(.plain)
            }
        }
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
    }

    private func turn(_ number: Int, _ reply: UsageReply) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
            Text(verbatim: "\(number)").foregroundStyle(.secondary).monospacedDigit()
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: reply.runId.flatMap { prompts[$0] } ?? "—").lineLimit(1)
                Text(verbatim: caption(reply)).font(.caption.monospaced()).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Text(verbatim: UsageFormat.cost(reply.costMicros))
                .font(.system(.subheadline, design: .rounded, weight: .semibold))
                .monospacedDigit()
        }
        .font(.subheadline)
        .padding(.horizontal, Spacing.l)
        .padding(.vertical, Spacing.m)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func caption(_ reply: UsageReply) -> String {
        let hit = reply.cold ? String(localized: "cold") : String(localized: "hit \(UsageFormat.percent(reply.hitRate))")
        return String(localized: "\(reply.rows.count) req") + " · \(hit) · " + UsageFormat.tokenSpeed(reply.outputSpeed)
    }

    private func copy() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let rows, let data = try? encoder.encode(rows), let text = String(data: data, encoding: .utf8) else { return }
        UIPasteboard.general.string = text
        Toast.show(String(localized: "Copied usage as JSON"), style: .success)
    }
}

final class ConversationUsageViewController: UIHostingController<ConversationUsageView> {
    init(session: ChatSession, messages: [Message]) {
        let source = session.cloud != nil ? AISource.cloud.title : AISource.current == .lobehub ? AISource.lobehub.title : AISource.local.title
        let prompts = Dictionary(
            messages.filter { $0.role == .user }.compactMap { message in message.agentRunId.map { ($0.description, message.text) } },
            uniquingKeysWith: { $1 }
        )
        let id = session.conversation.id
        let isCloud = session.cloud != nil
        let store = session.store
        super.init(rootView: ConversationUsageView(
            subtitle: "\(session.scope.ledger?.name ?? String(localized: "Home")) · \(source)",
            prompts: prompts,
            load: {
                guard isCloud else { return try store.usage(conversationId: id) }
                guard let token = AISource.sessionToken else { throw RelayError.notSignedIn }
                let rows = try await AppServices.relay.conversationUsage(sessionToken: token, conversationId: id.description)
                return ChatUsage.withPrompts(rows, from: (try? store.usage(conversationId: id)) ?? [])
            },
            onSelect: { _ in }
        ))
        title = String(localized: "Usage")
        navigationItem.largeTitleDisplayMode = .never
        rootView.onSelect = { [weak self] in self?.presentReplyUsage($0) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}

extension ChatViewController {
    func openUsage() {
        navigationController?.pushViewController(
            ConversationUsageViewController(session: session, messages: Array(messages.values)), animated: true
        )
    }
}
