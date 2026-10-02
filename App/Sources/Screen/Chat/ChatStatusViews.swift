import SwiftUI

struct AgentStatusView: View {
    var status: AgentStatus

    var body: some View {
        Group {
            switch status {
            case .thinking:
                TypingBubbleView()
            case .compacting:
                progress(String(localized: "Tidying up earlier messages…"), detail: String(localized: "The conversation is getting long, so it's summarized before replying. This usually takes a few seconds."))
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

struct TypingBubbleView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        TimelineView(.animation(paused: reduceMotion)) { context in
            HStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { index in
                    let lift = reduceMotion ? 0 : Self.lift(at: context.date, dot: index)
                    Circle()
                        .frame(width: 7, height: 7)
                        .opacity(reduceMotion ? 0.5 : 0.25 + 0.75 * lift)
                        .offset(y: -3 * lift)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
        .background(Color.cardBackground, in: shape)
        .overlay(shape.strokeBorder(Color(uiColor: .separator).opacity(0.3)))
        .accessibilityElement()
        .accessibilityLabel("Typing")
    }

    private static func lift(at date: Date, dot: Int) -> Double {
        let phase = (date.timeIntervalSinceReferenceDate - Double(dot) * 0.15).truncatingRemainder(dividingBy: 1.2) / 1.2
        return phase < 0.3 ? sin(phase / 0.3 * .pi) : 0
    }
}
