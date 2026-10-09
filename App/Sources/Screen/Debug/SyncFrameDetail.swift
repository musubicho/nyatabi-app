import LedgerSync
import SwiftUI
import UIKit

enum SyncFrameExport {
    static func pretty(_ text: String) -> String {
        guard let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else { return text }
        return String(decoding: data, as: UTF8.self)
    }

    static func json(_ entries: [SyncInspector.Entry]) throws -> Data {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let items: [[String: Any]] = entries.map { entry in
            var item: [String: Any] = ["id": entry.id, "kind": entry.kind.rawValue, "type": entry.type, "time": iso.string(from: entry.date),
                                       "epoch": entry.epoch, "summary": entry.summary, "error": entry.isError]
            item["screen"] = entry.screen
            item["size"] = entry.size
            item["ms"] = entry.milliseconds
            item["reply"] = entry.reply
            item["request"] = entry.request
            item["frame"] = entry.text.map { text in (try? JSONSerialization.jsonObject(with: Data(text.utf8))) ?? text }
            return item
        }
        return try JSONSerialization.data(withJSONObject: items, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }
}

struct SyncFrameDetailView: View {
    let feed: SyncInspectorFeed
    let entryId: Int
    var onOpen: (Int) -> Void

    var body: some View {
        if let entry = feed.entries.first(where: { $0.id == entryId }) {
            content(entry)
        } else {
            ContentUnavailableView("Entry Dropped", systemImage: "tray", description: Text("It left the 1,000-entry buffer or was cleared."))
                .background(Color.pageBackground)
        }
    }

    private func content(_ entry: SyncInspector.Entry) -> some View {
        let pretty = entry.text.map(SyncFrameExport.pretty)
        return List {
            Section {
                LabeledContent("Direction", value: direction(entry))
                LabeledContent("Time", value: entry.date.formatted(SyncInspector.Entry.preciseClock))
                if let size = entry.sizeText { LabeledContent("Size", value: size) }
                if entry.kind == .http, let milliseconds = entry.milliseconds { LabeledContent("Duration", value: "\(milliseconds) ms") }
                LabeledContent("Connection", value: String(localized: "epoch \(entry.epoch)"))
                LabeledContent("Screen", value: entry.screen ?? "—")
                if entry.text == nil { LabeledContent("Summary", value: entry.summary) }
            }
            .monospacedDigit()
            .listRowBackground(Color.cardBackground)
            if let pairedId = entry.reply ?? entry.request, let paired = feed.entries.first(where: { $0.id == pairedId }) {
                Section(entry.reply != nil ? "Reply" : "Reply To") {
                    Button { onOpen(paired.id) } label: {
                        HStack(spacing: Spacing.s) {
                            SyncEntryRow(entry: paired, latency: (entry.reply != nil ? paired : entry).milliseconds)
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Color(uiColor: .tertiaryLabel))
                        }
                    }
                    .tint(.primary)
                }
                .listRowBackground(Color.cardBackground)
            }
            if let pretty {
                Section {
                    Text(verbatim: pretty)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } header: {
                    HStack {
                        Text("Frame")
                        Spacer()
                        Button("Copy JSON") {
                            UIPasteboard.general.string = pretty
                            Toast.show(String(localized: "Copied"), style: .success)
                        }
                        .buttonStyle(.capsule(.tint))
                        .controlSize(.small)
                        .textCase(nil)
                    }
                }
                .listRowBackground(Color.cardBackground)
            }
        }
        .settingsStyle()
    }

    private func direction(_ entry: SyncInspector.Entry) -> String {
        switch entry.kind {
        case .sent: String(localized: "Sent ↑")
        case .received: String(localized: "Received ↓")
        case .event: String(localized: "Connection event")
        case .http: String(localized: "HTTP request")
        }
    }
}

final class SyncFrameDetailViewController: UIHostingController<SyncFrameDetailView> {
    init(entryId: Int) {
        let feed = SyncInspector.shared.feed
        super.init(rootView: SyncFrameDetailView(feed: feed, entryId: entryId, onOpen: { _ in }))
        title = feed.entries.first { $0.id == entryId }?.type
        navigationItem.largeTitleDisplayMode = .never
        rootView = SyncFrameDetailView(feed: feed, entryId: entryId) { [weak self] id in
            self?.navigationController?.pushViewController(SyncFrameDetailViewController(entryId: id), animated: true)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}
