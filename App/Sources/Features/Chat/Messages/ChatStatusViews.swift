import SwiftUI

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
