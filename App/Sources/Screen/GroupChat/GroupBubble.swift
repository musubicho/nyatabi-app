import LedgerDomain
import LedgerPersistence
import SwiftUI

struct GroupBubble: View {
    let row: GroupRow
    var online = true
    var onReact: (String) -> Void = { _ in }
    var onPicture: (Int) -> Void = { _ in }
    var onLocation: () -> Void = {}
    var onRetry: () -> Void = {}
    var onDiscard: () -> Void = {}

    private var pendingOpacity: Double { row.status == .sending ? 0.55 : 1 }

    var body: some View {
        VStack(spacing: 0) {
            if let time = row.timeLabel {
                Text(time)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, Spacing.s)
                    .padding(.bottom, Spacing.s)
                    .accessibilityAddTraits(.isHeader)
            }
            content
        }
    }

    @ViewBuilder private var content: some View {
        if row.recalled {
            Text(row.mine ? String(localized: "You recalled a message") : String(localized: "\(row.sender) recalled a message"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 2)
        } else {
            HStack(alignment: .top, spacing: Spacing.s) {
                if row.mine { Spacer(minLength: 56) }
                if !row.mine {
                    Group {
                        if row.isAgent { GroupAgentAvatar(size: 32) } else { AvatarView(name: row.sender, avatar: row.avatar, size: 32) }
                    }
                    .opacity(row.showsSender ? 1 : 0)
                }
                VStack(alignment: row.mine ? .trailing : .leading, spacing: Spacing.xs) {
                    if row.showsSender, !row.mine {
                        Text(row.sender).font(.caption).foregroundStyle(.secondary)
                    }
                    if let quote = row.quote, row.body.isEmpty { quoteView(quote, inBubble: false) }
                    if let location = row.location { locationCard(location) }
                    if !row.pictures.isEmpty {
                        GroupPictureGrid(ledgerId: row.ledgerId, messageId: row.id, pictures: row.pictures, uploading: row.status == .sending,
                                         onTap: onPicture)
                            .opacity(pendingOpacity)
                            .animation(.easeOut(duration: 0.2), value: row.status == .sending)
                    }
                    if !row.body.isEmpty { textBubble }
                    if !row.reactions.isEmpty { reactions }
                    footer
                }
                .overlay(alignment: .leading) { if row.mine { statusMark } }
                if !row.mine { Spacer(minLength: 56) }
            }
        }
    }

    private var bodyText: Text {
        let text = Text(GroupText.attributed(row.body, mentions: row.mentionNames, mine: row.mine))
        guard row.edited else { return text }
        let mark = Text("Edited").font(.caption2).foregroundStyle(row.mine ? Color.white.opacity(0.7) : Color.secondary)
        return text + Text(verbatim: "  ") + mark
    }

    private var textBubble: some View {
        GroupBubbleStack {
            if let quote = row.quote {
                quoteView(quote, inBubble: true)
                    .padding([.top, .horizontal], 6)
            }
            bodyText
                .font(.body)
                .foregroundStyle(row.mine ? Color.white : Color.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, row.quote == nil ? 9 : 6)
                .padding(.bottom, 9)
                .padding(.horizontal, 14)
        }
            .background(row.mine ? Color.accentColor : Color.cardBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .background(SendBubbleAnchor())
            .opacity(pendingOpacity)
            .animation(.easeOut(duration: 0.2), value: row.status == .sending)
            .textSelection(.disabled)
            .accessibilityIdentifier(row.isAgent ? "group-agent-bubble" : "group-bubble")
    }

    private func locationCard(_ location: GroupLocation) -> some View {
        Button(action: onLocation) {
            switch location {
            case let .point(point): GroupPlaceCard(point: point)
            case let .live(live): GroupLiveCard(row: row, live: live)
            }
        }
        .buttonStyle(.plain)
        .opacity(pendingOpacity)
    }

    private func quoteView(_ quote: GroupRow.Quote, inBubble: Bool) -> some View {
        let onAccent = inBubble && row.mine
        return HStack(spacing: Spacing.s) {
            Capsule().fill(onAccent ? Color.white.opacity(0.75) : Color.accentColor.opacity(0.6)).frame(width: 3)
            VStack(alignment: .leading, spacing: 1) {
                Text(quote.name).font(.caption.weight(.semibold))
                Text(quote.text).font(.caption).foregroundStyle(onAccent ? Color.white.opacity(0.85) : Color.secondary).lineLimit(2)
            }
        }
        .foregroundStyle(onAccent ? Color.white : Color.primary)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 6)
        .padding(.leading, Spacing.s)
        .padding(.trailing, 10)
        .frame(maxWidth: inBubble ? .infinity : nil, alignment: .leading)
        .background(onAccent ? Color.white.opacity(0.18) : Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var reactions: some View {
        HStack(spacing: Spacing.xs) {
            ForEach(row.reactions, id: \.emoji) { reaction in
                Button { onReact(reaction.emoji) } label: {
                    Text(verbatim: "\(reaction.emoji) \(reaction.count)").monospacedDigit()
                }
                .buttonStyle(.capsule(reaction.mine ? .tint : .neutral))
                .controlSize(.small)
                .disabled(!online)
                .accessibilityLabel(Text(verbatim: "\(reaction.emoji), \(reaction.count)"))
            }
        }
    }

    // Beside the bubble rather than under it, so the row keeps its height when the message goes out and the bubble stays put.
    @ViewBuilder private var statusMark: some View {
        Group {
            switch row.status {
            case .sending: GroupSendingMark(queuedAt: row.queuedAt)
            case let .failed(code): failureMenu(code)
            case .sent: EmptyView()
            }
        }
        .fixedSize()
        .frame(width: 0, alignment: .trailing)
        .offset(x: -Spacing.xs)
    }

    private func failureMenu(_ code: String) -> some View {
        Menu {
            Section(GroupText.failure(code)) {
                if GroupText.retryable(code) { Button("Try Again", menuMusubi: "arrow.clockwise", action: onRetry) }
                Button("Delete", menuMusubi: "trash", role: .destructive, action: onDiscard)
            }
        } label: {
            Image(systemName: "exclamationmark.circle.fill")
                .font(.title3)
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, .red)
                .frame(width: 28, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text("Not sent"))
        .accessibilityHint(Text(GroupText.failure(code)))
        .accessibilityIdentifier("group-failed")
    }

    @ViewBuilder private var footer: some View {
        switch row.status {
        case .sending:
            EmptyView()
        case .failed:
            Text("Not sent").font(.caption2).foregroundStyle(.red)
        case .sent:
            if let invocation = row.invocation, invocation.endsRun {
                Text(invocation.footnote).font(.caption2).foregroundStyle(.secondary).padding(.leading, 6)
                    .accessibilityIdentifier("group-agent-invocation")
            }
            if row.edited, row.body.isEmpty { Text("Edited").font(.caption2).foregroundStyle(.secondary) }
        }
    }
}

// Sizes to the widest child's natural width (capped by the offer) and stretches every child to it, so a quote fills the
// bubble without pushing a short reply to full width.
private struct GroupBubbleStack: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = width(for: proposal, subviews)
        let height = subviews.reduce(0) { $0 + $1.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for subview in subviews {
            let size = ProposedViewSize(width: bounds.width, height: nil)
            let height = subview.sizeThatFits(size).height
            subview.place(at: CGPoint(x: bounds.minX, y: y), proposal: ProposedViewSize(width: bounds.width, height: height))
            y += height
        }
    }

    private func width(for proposal: ProposedViewSize, _ subviews: Subviews) -> CGFloat {
        let natural = subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        guard let limit = proposal.width else { return natural }
        return min(natural, limit)
    }
}

private struct GroupSendingMark: View {
    let queuedAt: Date?
    @State private var slow = false

    var body: some View {
        Image(systemName: "clock")
            .font(.caption.weight(.medium))
            .foregroundStyle(slow ? Color.secondary : Color.clear)
            .padding(.horizontal, Spacing.xs)
            .animation(.easeOut(duration: 0.2), value: slow)
            .task {
                let wait = 2 - Date().timeIntervalSince(queuedAt ?? Date())
                if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
                slow = !Task.isCancelled
            }
            .accessibilityLabel(Text("Sending…"))
            .accessibilityIdentifier("group-sending")
    }
}

enum GroupText {
    static func attributed(_ body: String, mentions: [String], mine: Bool) -> AttributedString {
        var text = AttributedString()
        for (index, line) in MarkdownPlain.lines(body).enumerated() {
            if index > 0 { text += AttributedString("\n") }
            var piece = AttributedString(MarkdownPlain.prefix(line.block)) + MarkdownPlain.inline(line.text)
            if line.block == .heading { piece.font = .body.weight(.semibold) }
            if line.block == .quote { piece.foregroundColor = mine ? Color.white.opacity(0.75) : .secondary }
            text += piece
        }
        for name in Set(mentions) {
            var searchRange = text.startIndex..<text.endIndex
            while let range = text[searchRange].range(of: "@" + name) {
                text[range].font = .body.weight(.semibold)
                if !mine { text[range].foregroundColor = .accentColor }
                searchRange = range.upperBound..<text.endIndex
            }
        }
        return text
    }

    static func retryable(_ code: String) -> Bool {
        !["NOT_MEMBER", "NOT_FOUND", "PAYLOAD_TOO_LARGE"].contains(code)
    }

    static func failure(_ code: String) -> String {
        switch code {
        case "STORAGE_FULL": String(localized: "Temporary photo relay is full")
        case "NOT_MEMBER", "NOT_FOUND": String(localized: "You're no longer on this trip")
        case "PAYLOAD_TOO_LARGE": String(localized: "Photo is too large")
        default: ServerErrorCode(rawValue: code).map { $0.message + "\n" + ServerErrorCode.codeLine(code) } ?? String(localized: "Couldn't send")
        }
    }
}
