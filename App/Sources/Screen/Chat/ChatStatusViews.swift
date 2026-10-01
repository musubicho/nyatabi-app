import SwiftUI

struct AgentStatusView: View {
    var status: AgentStatus

    var body: some View {
        Group {
            switch status {
            case .thinking:
                Image(systemName: "ellipsis")
                    .font(.title3.weight(.semibold))
                    .symbolEffect(.variableColor.iterative.dimInactiveLayers, options: .repeating)
                    .accessibilityLabel("思考中")
            case .compacting:
                progress("正在整理较早的对话…", detail: "对话有点长，先整理一下再回答，通常几秒")
            case .working(let title):
                progress(title, detail: nil)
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
            Text("较早的对话已整理")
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
