import AppDiagnostics
import LedgerPersistence
import SwiftUI
import UIKit

enum DiagnosticsRange: CaseIterable, Identifiable {
    case quarterHour, hour, day, week

    var id: Self { self }

    var interval: TimeInterval? {
        switch self {
        case .quarterHour: 15 * 60
        case .hour: 3600
        case .day: 86400
        case .week: nil
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .quarterHour: "Last 15 Minutes"
        case .hour: "Last Hour"
        case .day: "Last 24 Hours"
        case .week: "Last 7 Days"
        }
    }
}

struct DiagnosticsView: View {
    var onShare: (URL) -> Void
    @State private var range = DiagnosticsRange.hour
    @State private var count: Int?
    @State private var working = false
    @State private var confirmsClear = false
    @State private var message: String?

    var body: some View {
        Form {
            Section {
                Picker("Time Range", selection: $range) {
                    ForEach(DiagnosticsRange.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.menu)
                .tint(.secondary)
                .accessibilityIdentifier("diagnostics-range")
                VStack(alignment: .leading, spacing: Spacing.m) {
                    Group {
                        if let count { Text("^[\(count) request](inflect: true)") } else { Text(verbatim: " ") }
                    }
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Button(action: export) {
                        ZStack {
                            Text("Export Diagnostics").opacity(working ? 0 : 1)
                            if working { ProgressView() }
                        }
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                    .disabled(working)
                    .accessibilityIdentifier("diagnostics-export")
                }
                .padding(.vertical, Spacing.xs)
            } footer: {
                Text("Pick a range that covers when it happened. When you share the file, say what you were doing.")
            }
            .listRowBackground(Color.cardBackground)
            Section("In the File") {
                VStack(alignment: .leading, spacing: Spacing.s) {
                    Text("Included").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                    item("App and system versions", included: true)
                    item("Request timing and error codes", included: true)
                    item("Server host names", included: true)
                    Divider().padding(.vertical, Spacing.xs)
                    Text("Never Included").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                    item("Ledger entries", included: false)
                    item("Chat content and photos", included: false)
                    item("Precise location", included: false)
                    item("Sign-in credentials", included: false)
                }
                .padding(.vertical, Spacing.xs)
            }
            .listRowBackground(Color.cardBackground)
            Section {
                Button("Clear Diagnostics", role: .destructive) { confirmsClear = true }
                    .disabled(working)
                    .accessibilityIdentifier("diagnostics-clear")
            } footer: {
                Text("Kept on this iPhone for 7 days, up to 5 MB. Nothing is uploaded on its own.")
            }
            .listRowBackground(Color.cardBackground)
            if let message { Section { Text(message).foregroundStyle(.secondary) }.listRowBackground(Color.cardBackground) }
        }
        .settingsStyle()
        .task(id: range) { await refreshCount() }
        .alert("Clear Diagnostics?", isPresented: $confirmsClear) {
            Button("Clear", role: .destructive, action: clear)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Diagnostics on this iPhone are deleted. Files you already shared aren't affected.")
        }
    }

    private func item(_ text: LocalizedStringKey, included: Bool) -> some View {
        Label {
            Text(text).foregroundStyle(included ? .primary : .secondary)
        } icon: {
            Image(systemName: included ? "checkmark" : "nosign")
                .fontWeight(.semibold)
                .foregroundStyle(included ? Color.matcha : .secondary)
        }
        .font(.subheadline)
    }

    private func refreshCount() async {
        count = try? await NetworkDiagnostics.shared.count(since: range.interval)
    }

    private func export() {
        working = true
        message = nil
        Task {
            defer { working = false }
            do { onShare(try await NetworkDiagnostics.shared.export(since: range.interval)) }
            catch { message = NetworkFailure.message(error) }
        }
    }

    private func clear() {
        working = true
        Task {
            defer { working = false }
            do {
                try await NetworkDiagnostics.shared.clear()
                message = String(localized: "Diagnostics cleared.")
            } catch { message = NetworkFailure.message(error) }
            await refreshCount()
        }
    }
}

final class DiagnosticsViewController: UIHostingController<DiagnosticsView> {
    init() {
        super.init(rootView: DiagnosticsView(onShare: { _ in }))
        title = String(localized: "Diagnostics")
        rootView.onShare = { [weak self] url in
            guard let self else { return }
            let share = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            share.popoverPresentationController?.sourceView = view
            share.completionWithItemsHandler = { _, _, _, _ in try? FileManager.default.removeItem(at: url) }
            present(share, animated: true)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}
