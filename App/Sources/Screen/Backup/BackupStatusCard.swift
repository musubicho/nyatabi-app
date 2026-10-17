import SwiftUI

struct BackupStatusCard: View {
    let model: BackupModel
    var ownPoints: Int
    var onPro: () -> Void

    private enum Status { case unavailable, locked, working, failed(String), done(BackupSummary), empty }

    private var status: Status {
        if !BillingModel.shared.isPro { return .locked }
        if !model.available { return .unavailable }
        if model.waitingToUpload || (model.busy && model.restoreStep == nil && model.phase != nil) { return .working }
        if let message = model.message { return .failed(message) }
        if let last = model.lastSuccess { return .done(last) }
        return .empty
    }

    private var canBackUp: Bool { !model.busy && !model.waitingToUpload && !AppServices.needsDataRecovery }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch status {
            case .unavailable:
                header("icloud", .secondary, "iCloud Drive Is Off", String(localized: "Sign in to iCloud and turn on iCloud Drive in Settings."))
            case .locked:
                header("lock", .kin, "iCloud Backup Is a Pro Feature", String(localized: "Back up automatically and restore on a new iPhone."))
                HStack {
                    Spacer()
                    Button("Learn About Pro", action: onPro).buttonStyle(.capsule(.primary)).controlSize(.small)
                }
                .padding(.top, Spacing.m)
            case .working:
                header("icloud.and.arrow.up", .accentColor, model.pending == nil ? "Creating Backup…" : "Uploading to iCloud", uploadDetail) {
                    if model.busy && !model.installing {
                        Button("Cancel") { model.cancel() }.buttonStyle(.capsule(.neutral)).controlSize(.small)
                    }
                }
                if let progress = model.progress { BackupProgressBar(value: progress, label: uploadedLabel) }
            case .failed(let message):
                header("xmark.circle", .red, "Backup Didn't Finish", message) {
                    Button("Try Again") { Task { await model.start(); model.backUp() } }
                        .buttonStyle(.capsule(.tint)).controlSize(.small)
                }
            case .done(let last):
                header("icloud", .matcha, "Backed Up", "\(last.createdAt.backupLabel) · \(last.deviceName)") { backUpButton }
                HStack(alignment: .top) {
                    stat(last.addedBytes.map { "+" + $0.byteText } ?? "—", "Added This Time")
                    stat(model.saved.libraryBytes?.byteText ?? "—", "In iCloud")
                    stat("\(ownPoints)", "Restore Points")
                }
                .padding(.top, Spacing.m)
                .overlay(alignment: .top) { Divider() }
            case .empty:
                header("icloud", .accentColor, "Not Backed Up Yet", String(localized: "Back up to iCloud to restore on a new iPhone.")) { backUpButton }
            }
        }
        .padding(.vertical, Spacing.xs)
    }

    private var backUpButton: some View {
        Button("Back Up Now") { model.backUp() }
            .buttonStyle(.capsule(.tint)).controlSize(.small)
            .disabled(!canBackUp)
            .accessibilityIdentifier("backup-now")
    }

    private var uploadDetail: String? {
        guard let total = model.pending?.uploading else { return nil }
        return String(localized: "\(total) new files. The rest are already in iCloud.")
    }

    private var uploadedLabel: String? {
        guard let pending = model.pending, let total = pending.uploading else { return nil }
        return String(localized: "Uploaded \(max(0, total - pending.awaiting.count)) of \(total)")
    }

    private func header(_ symbol: String, _ color: Color, _ title: LocalizedStringKey, _ subtitle: String?) -> some View {
        header(symbol, color, title, subtitle) { EmptyView() }
    }

    private func header(_ symbol: String, _ color: Color, _ title: LocalizedStringKey, _ subtitle: String?, @ViewBuilder trailing: () -> some View) -> some View {
        HStack(spacing: Spacing.m) {
            IconTile(symbol: symbol, color: color)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                if let subtitle { Text(subtitle).font(.footnote).foregroundStyle(.secondary) }
            }
            Spacer(minLength: Spacing.s)
            trailing()
        }
        .padding(.bottom, Spacing.s)
    }

    private func stat(_ value: String, _ label: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(.body, design: .rounded, weight: .semibold)).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, Spacing.m)
    }
}

struct BackupProgressBar: View {
    var value: Double
    var label: String?

    var body: some View {
        VStack(spacing: Spacing.xs) {
            ProgressView(value: min(max(value, 0), 1)).tint(.accentColor)
            HStack {
                if let label { Text(label) }
                Spacer()
                Text(value, format: .percent.precision(.fractionLength(0)))
            }
            .font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }
        .padding(.top, Spacing.s)
    }
}

extension Date {
    var backupLabel: String {
        let time = formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDateInToday(self) { return String(localized: "Today \(time)") }
        if Calendar.current.isDateInYesterday(self) { return String(localized: "Yesterday \(time)") }
        return formatted(.dateTime.month().day().hour().minute())
    }
}
