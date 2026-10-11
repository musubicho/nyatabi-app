import LedgerPersistence
import LedgerSync
import SwiftUI
import UIKit

struct SyncInspectorView: View {
    enum Filter: CaseIterable {
        case all, socket, http, errors

        var title: LocalizedStringKey {
            switch self {
            case .all: "All"
            case .socket: "Socket"
            case .http: "HTTP"
            case .errors: "Errors"
            }
        }

        func includes(_ entry: SyncInspector.Entry) -> Bool {
            switch self {
            case .all: true
            case .socket: entry.kind != .http
            case .http: entry.kind == .http
            case .errors: entry.isError
            }
        }
    }

    struct Group: Identifiable {
        var id: Int { entries[0].id }
        var screen: String
        var entries: [SyncInspector.Entry]
    }

    let feed: SyncInspectorFeed
    var onOpen: (Int) -> Void
    var onShare: ([SyncInspector.Entry]) -> Void
    @State private var filter = Filter.all
    @State private var hidePing = true
    @State private var parked: [ParkedAction] = []

    private var visible: [SyncInspector.Entry] {
        feed.entries.reversed().filter { filter.includes($0) && !(hidePing && $0.type == "ping") }
    }

    private var groups: [Group] {
        visible.reduce(into: []) { groups, entry in
            let screen = entry.screen ?? "—"
            if groups.last?.screen == screen { groups[groups.count - 1].entries.append(entry) } else { groups.append(Group(screen: screen, entries: [entry])) }
        }
    }

    var body: some View {
        List {
            Section {
                SyncStatusCard(status: feed.status, counts: feed.counts)
                if !parked.isEmpty {
                    LabeledContent("Parked actions") {
                        Text(verbatim: Dictionary(grouping: parked, by: \.reason).map { "\($0.value.count) \($0.key.rawValue)" }.sorted().joined(separator: " · "))
                    }
                }
            }
            .listRowBackground(Color.cardBackground)
            Section {
                chips
            } footer: {
                if visible.isEmpty { Text(feed.isPaused ? "Capture is paused." : "No frames yet.") }
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
            ForEach(groups) { group in
                Section {
                    ForEach(group.entries) { entry in
                        Button { onOpen(entry.id) } label: { SyncEntryRow(entry: entry) }
                            .tint(.primary)
                    }
                } header: {
                    HStack {
                        Text(verbatim: group.screen)
                        Spacer()
                        Text(verbatim: group.entries[0].time).monospacedDigit()
                    }
                }
                .listRowBackground(Color.cardBackground)
            }
        }
        .settingsStyle()
        .task { parked = (try? AppServices.store.parkedActions()) ?? [] }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button(feed.isPaused ? "Resume Capture" : "Pause Capture", systemImage: feed.isPaused ? "play.fill" : "pause.fill") {
                    SyncInspector.shared.isPaused.toggle()
                }
                Button("Share", systemImage: "square.and.arrow.up") { onShare(visible) }
                    .disabled(visible.isEmpty)
                Menu("More", systemImage: "ellipsis") {
                    Button("Clear", systemImage: "trash", role: .destructive) { SyncInspector.shared.clear() }
                }
            }
        }
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Spacing.s) {
                ForEach(Filter.allCases, id: \.self) { item in
                    chip(item.title, on: filter == item) { filter = item }
                }
                chip("Hide Ping", symbol: hidePing ? "checkmark" : nil, on: false) { hidePing.toggle() }
                    .accessibilityAddTraits(hidePing ? .isSelected : [])
            }
        }
        .scrollClipDisabled()
    }

    private func chip(_ title: LocalizedStringKey, symbol: String? = nil, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Spacing.xs) {
                if let symbol { Image(systemName: symbol).font(.caption.weight(.bold)) }
                Text(title)
            }
            .font(.footnote.weight(.medium))
            .foregroundStyle(on ? Color.pageBackground : Color.primary)
            .padding(.horizontal, Spacing.m)
            .frame(height: 30)
            .background(on ? Color.primary : Color.cardBackground, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct SyncStatusCard: View {
    var status: SyncInspector.Status
    var counts: SyncInspector.Counts

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            HStack(spacing: Spacing.s) {
                Circle().fill(status.color).frame(width: 10, height: 10)
                    .background(Circle().fill(status.color.opacity(0.16)).frame(width: 18, height: 18))
                Text(verbatim: status.title).font(.headline)
                Text(verbatim: detail).font(.footnote.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
            }
            if let url = status.url {
                Text(verbatim: url).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
            }
            HStack(spacing: Spacing.s) {
                stat("Sent", counts.sent)
                stat("Received", counts.received)
                stat("HTTP", counts.http)
            }
            HStack(spacing: Spacing.s) {
                Spacer()
                Button("Drop Socket") { Task { await AppServices.sync.dropConnection() } }
                    .buttonStyle(.capsule(.neutral))
                Button("Send Hello") { Task { await AppServices.sync.refresh() } }
                    .buttonStyle(.capsule(.tint))
            }
            .controlSize(.small)
        }
        .padding(.vertical, Spacing.xs)
    }

    private var detail: String {
        var parts = [String(localized: "epoch \(status.epoch)")]
        if let since = status.since { parts.append(String(localized: "since \(since.formatted(SyncInspector.Entry.clock))")) }
        return "· " + parts.joined(separator: " · ")
    }

    private func stat(_ title: LocalizedStringKey, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(verbatim: "\(value)").font(.system(.title3, design: .rounded, weight: .semibold)).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Spacing.m)
        .padding(.vertical, Spacing.s)
        .background(Color.pageBackground, in: RoundedRectangle(cornerRadius: Spacing.m, style: .continuous))
    }
}

final class SyncInspectorViewController: UIHostingController<SyncInspectorView> {
    init() {
        super.init(rootView: SyncInspectorView(feed: SyncInspector.shared.feed, onOpen: { _ in }, onShare: { _ in }))
        title = String(localized: "Sync Socket")
        navigationItem.largeTitleDisplayMode = .never
        rootView = SyncInspectorView(feed: SyncInspector.shared.feed) { [weak self] id in
            self?.navigationController?.pushViewController(SyncFrameDetailViewController(entryId: id), animated: true)
        } onShare: { [weak self] entries in
            self?.share(entries)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    private func share(_ entries: [SyncInspector.Entry]) {
        let url = FileManager.default.temporaryDirectory.appending(path: "sync-socket-\(Int(Date().timeIntervalSince1970)).json")
        do {
            try SyncFrameExport.json(entries).write(to: url, options: [.atomic, .completeFileProtection])
        } catch {
            return Toast.show(error.localizedDescription, style: .failure)
        }
        let share = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        share.completionWithItemsHandler = { _, _, _, _ in try? FileManager.default.removeItem(at: url) }
        share.popoverPresentationController?.sourceView = view
        present(share, animated: true)
    }
}
