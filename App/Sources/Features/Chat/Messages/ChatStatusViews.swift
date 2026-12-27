import SwiftUI

struct AgentStatusView: View {
    var status: AgentStatus

    var body: some View {
        Group {
            switch status {
            case .thinking:
                TypingBubble()
            case .compacting:
                progress(String(localized: "Tidying up earlier messages…"), detail: String(localized: "The conversation is getting long, so it's summarized before replying. This usually takes a few seconds."))
            case .reconnecting:
                progress(String(localized: "Can't reach the server. Retrying…"), detail: nil)
            case .working(let title, _):
                progress(title, detail: nil)
            case .drafting:
                EmptyView()
            }
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 6)
    }

    private func progress(_ title: String, detail: String?) -> some View {
        HStack(alignment: .top, spacing: 10) {
            ProgressView().controlSize(.small)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline).foregroundStyle(.primary)
                if let detail { Text(detail).font(.footnote) }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct CompactionDividerView: View {
    var body: some View {
        HStack(spacing: Spacing.s) {
            line
            Text("Earlier messages were summarized")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize()
            line
        }
        .padding(.vertical, Spacing.s)
        .accessibilityElement(children: .combine)
    }

    private var line: some View {
        Rectangle().fill(Color(uiColor: .separator)).frame(height: 0.5)
    }
}

extension View {
    func chatCard() -> some View {
        let shape = RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous)
        return background(Color.cardBackground, in: shape)
            .overlay(shape.strokeBorder(Color(uiColor: .separator).opacity(0.3)))
    }
}
