import AppDiagnostics
import LedgerPersistence
import SwiftUI
import UIKit

struct DiagnosticsView: View {
    var onShare: (URL) -> Void
    @State private var working = false
    @State private var confirmsClear = false
    @State private var message: String?

    var body: some View {
        Form {
            Section {
                Text("If something goes wrong, export diagnostics to help us understand what happened. Include the approximate time and what you were doing when sharing the file.")
                    .foregroundStyle(.secondary)
                Button {
                    working = true
                    message = nil
                    Task {
                        defer { working = false }
                        do { onShare(try await NetworkDiagnostics.shared.export()) }
                        catch { message = NetworkFailure.message(error) }
                    }
                } label: {
                    HStack {
                        Text("Export Diagnostics")
                        Spacer()
                        if working { ProgressView() }
                    }
                }
                .disabled(working)
                .accessibilityIdentifier("diagnostics-export")
            } footer: {
                Text("Includes app and system versions, request timing and error codes. Does not include ledger entries, chat content, photos, precise locations or sign-in credentials. Server host names are included.")
            }
            .listRowBackground(Color.cardBackground)
            Section {
                Button("Clear Diagnostics", role: .destructive) { confirmsClear = true }
                    .disabled(working)
                    .accessibilityIdentifier("diagnostics-clear")
            } footer: {
                Text("Diagnostics stay on this device for up to 7 days, within a 5 MB limit. Nothing is uploaded automatically. You choose where to share the exported file.")
            }
            .listRowBackground(Color.cardBackground)
            if let message { Section { Text(message).foregroundStyle(.secondary) } }
        }
        .settingsStyle()
        .confirmationDialog("Clear diagnostics on this device?", isPresented: $confirmsClear, titleVisibility: .visible) {
            Button("Clear Diagnostics", role: .destructive) {
                working = true
                Task {
                    defer { working = false }
                    do {
                        try await NetworkDiagnostics.shared.clear()
                        message = String(localized: "Diagnostics cleared.")
                    } catch { message = NetworkFailure.message(error) }
                }
            }
        }
    }
}

final class DiagnosticsViewController: UIHostingController<DiagnosticsView> {
    init() {
        super.init(rootView: DiagnosticsView(onShare: { _ in }))
        title = String(localized: "Diagnostics & Feedback")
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
