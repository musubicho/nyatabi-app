import LedgerDomain
import SwiftUI

struct FootprintStorageSummary: View {
    var storage: FootprintStorage

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(storage.bytes.formatted(.byteCount(style: .file)))
                .font(.system(.title, design: .rounded, weight: .semibold)).monospacedDigit()
            Text(detail).font(.footnote).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, Spacing.s)
    }

    private var detail: String {
        let points = String(AttributedString(localized: "^[\(storage.stats.points) point](inflect: true)").characters)
        guard let first = storage.stats.first else { return points }
        return String(localized: "\(points) · since \(first.formatted(.dateTime.year().month(.abbreviated)))")
    }
}

struct FootprintCompressSheet: View {
    enum Strength: CaseIterable {
        case light, medium, strong

        var tolerance: Double {
            switch self {
            case .light: 5
            case .medium: 15
            case .strong: 40
            }
        }

        var title: String {
            switch self {
            case .light: String(localized: "Light")
            case .medium: String(localized: "Medium")
            case .strong: String(localized: "Strong")
            }
        }

        var hint: String {
            switch self {
            case .light: String(localized: "Within 5 m of the original path")
            case .medium: String(localized: "Within 15 m. Streets still line up")
            case .strong: String(localized: "Within 40 m. Best for long trips")
            }
        }
    }

    let storage: FootprintStorage
    @State private var strength = Strength.medium
    @State private var removable: [Strength: Int] = [:]
    @State private var running = false
    @State private var failed: String?
    @Environment(\.dismiss) private var dismiss

    private var points: Int { storage.stats.points }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.xl) {
                    ExportSection(title: "Strength") {
                        ExportCard {
                            ForEach(Array(Strength.allCases.enumerated()), id: \.offset) { index, option in
                                if index > 0 { Divider() }
                                row(option)
                            }
                        }
                    }
                    ExportSection(title: "Result", footer: Text("Visits, cities and trips are kept. This can't be undone.")) { result }
                }
                .padding(.horizontal, Spacing.l)
                .padding(.vertical, Spacing.s)
            }
            .safeAreaBar(edge: .bottom) {
                Button { compress() } label: {
                    Text(running ? "Compressing…" : "Compress").frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .disabled(running || (removable[strength] ?? 0) == 0)
                .padding(.horizontal, Spacing.l)
                .padding(.bottom, Spacing.s)
                .accessibilityIdentifier("footprint-compress-confirm")
            }
            .background(Color.pageBackground)
            .navigationTitle("Compress Tracks")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .close) { dismiss() }.buttonBorderShape(.circle)
                }
            }
            .alert("Couldn't compress", isPresented: Binding(get: { failed != nil }, set: { if !$0 { failed = nil } })) {
                Button("OK") {}
            } message: {
                Text(failed ?? "")
            }
        }
        .presentationBackground(Color.pageBackground)
        .interactiveDismissDisabled(running)
        .task {
            for option in Strength.allCases {
                removable[option] = await FootprintRecorder.shared.compressionPreview(tolerance: option.tolerance)
            }
        }
    }

    private func row(_ option: Strength) -> some View {
        Button { strength = option } label: {
            HStack(spacing: Spacing.m) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(option.title).font(.body.weight(.medium))
                    Text(option.hint).font(.footnote).foregroundStyle(.secondary)
                }
                Spacer(minLength: Spacing.s)
                if let count = removable[option], points > 0 {
                    Text((Double(count) / Double(points)).formatted(.percent.precision(.fractionLength(0)))).foregroundStyle(.secondary).monospacedDigit()
                }
                Image(systemName: strength == option ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(strength == option ? Color.accentColor : Color(uiColor: .tertiaryLabel))
            }
            .frame(minHeight: 44)
            .padding(.vertical, Spacing.s)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(strength == option ? .isSelected : [])
    }

    private var result: some View {
        let removed = removable[strength]
        let saved = removed.map { points == 0 ? 0 : Int64(Double(storage.bytes) * Double($0) / Double(points)) }
        return VStack(alignment: .leading, spacing: Spacing.xs) {
            if let removed {
                Text("\(points.formatted()) → \((points - removed).formatted()) points")
                    .font(.system(.title3, design: .rounded, weight: .semibold)).monospacedDigit()
                Text("About \((saved ?? 0).formatted(.byteCount(style: .file))) smaller").font(.footnote).foregroundStyle(.secondary)
            } else {
                ProgressView().frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(Spacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
    }

    private func compress() {
        running = true
        let tolerance = strength.tolerance
        Task {
            defer { running = false }
            do {
                _ = try await FootprintRecorder.shared.compress(tolerance: tolerance)
                dismiss()
            } catch {
                failed = error.localizedDescription
            }
        }
    }
}
