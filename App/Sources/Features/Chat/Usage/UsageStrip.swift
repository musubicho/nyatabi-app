import LedgerDomain
import SwiftUI

enum UsageFormat {
    static func seconds(_ value: TimeInterval?) -> String { value.map { String(format: "%.1fs", $0) } ?? "—" }
    static func millis(_ value: Int?) -> String { seconds(value.map { Double($0) / 1000 }) }
    static func speed(_ value: Double?) -> String { value.map { String(format: "%.0f/s", $0) } ?? "—" }
    static func tokenSpeed(_ value: Double?) -> String { value.map { String(format: "%.0f tok/s", $0) } ?? "—" }
    static func percent(_ value: Double?) -> String { value.map { String(format: "%.0f%%", $0 * 100) } ?? "—" }
    static func cost(_ micros: Int?) -> String { micros.map { String(format: "$%.4f", Double($0) / 1_000_000) } ?? "—" }
    static func tokens(_ count: Int) -> String { count >= 1000 ? String(format: "%.1fk", Double(count) / 1000) : "\(count)" }
}

enum UsageColor {
    static let read = Color.matcha
    static let write = Color.kin.opacity(0.45)
    static let uncached = Color.secondary.opacity(0.25)
}

struct UsageStrip: View {
    // nil while the numbers load: the same row with dashes, so it keeps its height.
    var reply: UsageReply?
    var onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: Spacing.m) {
                item("clock", UsageFormat.seconds(reply?.elapsed))
                item("bolt", UsageFormat.speed(reply?.outputSpeed))
                if reply?.cold == true {
                    HStack(spacing: 3) {
                        Image(systemName: "asterisk")
                        Text("cold")
                    }
                    .foregroundStyle(Color.kin)
                } else {
                    HStack(spacing: 3) {
                        HitRing(rate: reply?.hitRate ?? 0)
                        Text(UsageFormat.percent(reply?.hitRate))
                    }
                }
                Text(UsageFormat.cost(reply?.costMicros))
            }
            .font(.caption.weight(.medium))
            .monospacedDigit()
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 14)
            .padding(.bottom, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(reply == nil)
        .accessibilityLabel("Usage for this reply")
        .accessibilityIdentifier("usage-strip")
    }

    private func item(_ symbol: String, _ value: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol)
            Text(verbatim: value)
        }
    }
}

struct HitRing: View {
    var rate: Double

    var body: some View {
        ZStack {
            Circle().stroke(UsageColor.uncached, lineWidth: 2)
            Circle()
                .trim(from: 0, to: min(max(rate, 0), 1))
                .stroke(UsageColor.read, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 9, height: 9)
        .padding(1)
    }
}
