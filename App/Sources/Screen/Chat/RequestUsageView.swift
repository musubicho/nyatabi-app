import LedgerDomain
import SwiftUI

struct RequestUsageView: View {
    var row: UsageRow
    var offset: TimeInterval

    @State private var prompt: ParsedPrompt?
    @State private var response: [PromptBlock] = []
    @State private var expanded: Set<Int> = []
    @State private var showsEarlier = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.m) {
                metrics
                promptSection
                if !response.isEmpty {
                    sectionHeader(Text("Response · \(row.output) out").foregroundStyle(Color.accentColor))
                    PromptBlockList(blocks: response, expanded: nil)
                }
                if let tools = prompt?.tools, !tools.isEmpty {
                    NavigationLink { PromptToolsView(tools: tools) } label: { toolsRow(tools) }
                        .buttonStyle(.plain)
                }
            }
            .padding(Spacing.l)
        }
        .background(Color.pageBackground)
        .navigationTitle(Text(verbatim: row.kind))
        .navigationSubtitle(Text(verbatim: subtitle))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let body = row.prompt {
                ToolbarItem(placement: .primaryAction) { ShareLink(item: body) }
            }
        }
        .task {
            prompt = row.prompt.flatMap(UsagePrompt.parse)
            response = row.response.map(UsagePrompt.response) ?? []
        }
    }

    private var subtitle: String {
        let end = offset + Double(row.durationMs ?? 0) / 1000
        return String(format: "%.1f–%.1fs", offset, end) + " · " + UsageFormat.cost(row.costMicros)
    }

    private var metrics: some View {
        VStack(spacing: 0) {
            Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    metric("First token", UsageFormat.millis(row.ttftMs))
                    metric("Streaming", UsageFormat.millis(row.ttftMs.flatMap { ttft in row.durationMs.map { $0 - ttft } }))
                    metric("Speed", UsageFormat.speed(row.outputSpeed))
                }
                Divider()
                GridRow {
                    metric("Input", UsageFormat.tokens(row.requestTokens))
                    metric("Cache hit", UsageFormat.percent(row.hitRate), tint: .matcha)
                    metric("Output", "\(row.output)")
                }
            }
            Divider()
            VStack(spacing: 6) {
                UsageBar(read: row.requestCacheRead, write: row.requestCacheWrite, total: row.requestTokens)
                HStack {
                    Text("\(UsageFormat.tokens(row.requestCacheRead)) from cache")
                    Spacer(minLength: 0)
                    if row.requestCacheWrite > 0 { Text("\(UsageFormat.tokens(row.requestCacheWrite)) written") }
                    Text("\(UsageFormat.tokens(row.requestInput)) new")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
    }

    private func metric(_ title: LocalizedStringKey, _ value: String, tint: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(verbatim: value)
                .font(.system(.headline, design: .rounded, weight: .semibold))
                .foregroundStyle(tint)
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var promptSection: some View {
        if let prompt {
            sectionHeader(Text("Prompt"), trailing: Text("\(prompt.messageCount) messages · system not stored"))
            let earlier = prompt.turns.dropLast()
            if !earlier.isEmpty {
                if showsEarlier {
                    ForEach(Array(earlier.enumerated()), id: \.offset) { index, blocks in
                        sectionHeader(Text("Turn \(index + 1)"))
                        PromptBlockList(blocks: blocks, expanded: $expanded)
                    }
                } else {
                    Button { showsEarlier = true } label: { earlierRow(Array(earlier)) }
                        .buttonStyle(.plain)
                }
            }
            if let last = prompt.turns.last {
                sectionHeader(Text("Turn \(prompt.turns.count)"))
                PromptBlockList(blocks: last, expanded: $expanded)
            }
        } else if let body = row.prompt {
            sectionHeader(Text("Prompt"))
            Text(verbatim: body)
                .font(.caption.monospaced())
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Spacing.l)
                .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
        } else {
            Text("No prompt was recorded for this request.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal, Spacing.xs)
        }
    }

    private func earlierRow(_ turns: [[PromptBlock]]) -> some View {
        let blocks = turns.joined()
        return HStack(spacing: Spacing.s) {
            Text(turns.count == 1 ? "Turn 1" : "Turns 1–\(turns.count)").fontWeight(.medium)
            Text("\(blocks.count) blocks").font(.footnote).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Text(verbatim: "≈" + UsageFormat.tokens(blocks.reduce(0) { $0 + $1.tokens }))
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            Image(systemName: "chevron.down").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, Spacing.l)
        .padding(.vertical, Spacing.m)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
        .contentShape(Rectangle())
    }

    private func toolsRow(_ tools: [PromptTool]) -> some View {
        HStack(spacing: Spacing.s) {
            Image(systemName: "wrench.adjustable").foregroundStyle(.secondary)
            Text("Tools").fontWeight(.medium)
            Text("\(tools.count) · sent every request").font(.footnote).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Text(verbatim: "≈" + UsageFormat.tokens(tools.reduce(0) { $0 + $1.tokens }))
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, Spacing.l)
        .padding(.vertical, Spacing.m)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
        .contentShape(Rectangle())
    }

    private func sectionHeader(_ title: Text, trailing: Text? = nil) -> some View {
        HStack(alignment: .firstTextBaseline) {
            title.font(.caption.weight(.semibold)).textCase(.uppercase)
            Spacer(minLength: Spacing.s)
            trailing?.font(.caption).monospacedDigit()
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, Spacing.xs)
        .padding(.top, Spacing.xs)
    }
}

private struct PromptToolsView: View {
    var tools: [PromptTool]

    var body: some View {
        let sorted = tools.sorted { $0.tokens > $1.tokens }
        let largest = max(sorted.first?.tokens ?? 1, 1)
        ScrollView {
            VStack(spacing: 0) {
                ForEach(Array(sorted.enumerated()), id: \.element.id) { index, tool in
                    if index > 0 { Divider().padding(.leading, Spacing.l) }
                    NavigationLink { PromptToolView(tool: tool) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: Spacing.s) {
                                Text(verbatim: tool.name).font(.subheadline.monospaced().weight(.semibold))
                                Text("\(tool.parameters) params").font(.caption).foregroundStyle(.secondary)
                                Spacer(minLength: 0)
                                Text(verbatim: "≈\(tool.tokens)").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                            }
                            GeometryReader { proxy in
                                Capsule().fill(Color.secondary.opacity(0.08))
                                    .overlay(alignment: .leading) {
                                        Capsule().fill(Color.secondary).frame(width: proxy.size.width * CGFloat(tool.tokens) / CGFloat(largest))
                                    }
                            }
                            .frame(height: 4)
                            .accessibilityHidden(true)
                        }
                        .padding(.horizontal, Spacing.l)
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
            .padding(Spacing.l)
        }
        .background(Color.pageBackground)
        .navigationTitle("Tools")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct PromptToolView: View {
    var tool: PromptTool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.m) {
                Text(verbatim: tool.description)
                    .font(.subheadline)
                    .textSelection(.enabled)
                Text("Input schema")
                    .font(.caption.weight(.semibold))
                    .textCase(.uppercase)
                    .foregroundStyle(.secondary)
                Text(verbatim: tool.schema)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Spacing.m)
                    .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
            }
            .padding(Spacing.l)
        }
        .background(Color.pageBackground)
        .navigationTitle(Text(verbatim: tool.name))
        .navigationBarTitleDisplayMode(.inline)
    }
}
