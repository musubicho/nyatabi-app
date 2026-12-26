import SwiftUI

struct ShareView: View {
    @Bindable var model: ShareModel
    var onCancel: () -> Void
    var onSubmit: () -> Void
    var onUndo: () -> Void
    var onDone: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    preview
                    if model.dropped > 0 {
                        Label {
                            Text("\(model.pages.count + model.dropped) selected. A receipt reads up to \(ShareInbox.pageLimit), so only the first \(ShareInbox.pageLimit) are kept.")
                        } icon: {
                            Image(systemName: "exclamationmark.circle").foregroundStyle(.orange)
                        }
                        .font(.subheadline)
                        .listRowBackground(Color.cardBackground)
                    }
                } footer: {
                    if let footer { Text(footer).frame(maxWidth: .infinity) }
                }
                Section {
                    NavigationLink {
                        LedgerPicker(model: model)
                    } label: {
                        HStack(spacing: 12) {
                            ShareTile(icon: model.ledger?.isTrip == false ? "musubi-home" : "musubi-plane")
                            Text("Save to").font(.body.weight(.medium))
                            Spacer(minLength: 8)
                            Text(model.ledger?.name ?? String(localized: "Choose in Nyatabi")).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .disabled(model.ledgers.isEmpty)
                    HStack(spacing: 12) {
                        ShareTile(icon: "musubi-edit")
                        TextField(notePrompt, text: $model.note)
                    }
                }
                .listRowBackground(Color.cardBackground)
                if let failed = model.failed {
                    Section { Text(failed).foregroundStyle(.red) }.listRowBackground(Color.cardBackground)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.pageBackground)
            .navigationTitle("Save to Nyatabi")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark", action: onCancel).tint(.primary)
                }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 10) {
                    Button(action: onSubmit) {
                        Text(action).font(.body.weight(.semibold)).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                    .disabled(model.content == nil)
                    if let caption { Text(caption).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center) }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }
        }
        .tint(Color(.accent))
        .overlay {
            if model.saved != nil, let place = model.placeLink {
                ShareSavedView(place: place, ledger: model.ledger?.name ?? "", onUndo: onUndo, onDone: onDone)
            }
        }
    }

    @ViewBuilder private var preview: some View {
        Group {
            switch model.content {
            case nil:
                if model.loading {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 212)
                } else {
                    Text("Nothing here Nyatabi can read").foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 120)
                }
            case .pages(let pages): SharePagesPreview(pages: pages)
            case .pdf(let document): ShareDocumentPreview(document: document)
            case .table(let table): ShareTablePreview(table: table)
            case .link(let link):
                if link.mapProvider != nil { SharePlacePreview(link: link) } else { ShareLinkPreview(link: link) }
            case .text(let text): ShareTextPreview(text: text)
            }
        }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
    }

    private var footer: String? {
        switch model.content {
        case .pages(let pages) where pages.count > 1: String(localized: "These screenshots are read as one bill, in any order.")
        case .link(let link) where link.mapProvider == nil: String(localized: "Nyatabi reads the page to tell a booking, an expense or a place to go.")
        default: nil
        }
    }

    private var notePrompt: String {
        switch model.content {
        case .pdf: String(localized: "Add a note, like “outbound, two people”")
        case .table: String(localized: "Add a note, like “make it a new trip”")
        case .text: String(localized: "Add a note, like “already paid”")
        case .link(let link) where link.mapProvider != nil:
            model.addsIdeaQuietly ? String(localized: "Add a note, like “go early, before the crowds”") : String(localized: "Add a note, like “lunch, ¥3,200”")
        case .link: String(localized: "Add a note, like “return flight”")
        case .pages, nil: String(localized: "Add a note, like “split with Kobayashi”")
        }
    }

    private var action: String {
        switch model.content {
        case .pages: String(localized: "Read Receipt")
        case .pdf, .table, nil: String(localized: "Open Nyatabi to Read")
        case .link(let link) where link.mapProvider != nil:
            model.addsIdeaQuietly ? String(localized: "Add to Ideas") : String(localized: "Open Nyatabi to Record")
        case .link, .text: String(localized: "Open Nyatabi")
        }
    }

    private var caption: String? {
        switch model.content {
        case .link(let link) where link.mapProvider != nil:
            model.addsIdeaQuietly ? String(localized: "No need to open Nyatabi. Keep picking places on the map.") : String(localized: "The place is attached to this expense.")
        case .pages: String(localized: "Review and record your receipt here without opening Nyatabi.")
        case nil: nil
        default: String(localized: "Saved in Nyatabi first, so nothing is lost offline.")
        }
    }
}

private struct ShareSavedView: View {
    var place: ShareModel.Link
    var ledger: String
    var onUndo: () -> Void
    var onDone: () -> Void

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.25).ignoresSafeArea()
            VStack(spacing: 12) {
                ShareTile(icon: "musubi-done", background: Color.matcha.opacity(0.16), size: 56)
                Text("Added to Ideas").font(.title2.weight(.bold))
                Text("\(place.placeName) · \(ledger)\nShows up in your ideas next time you open Nyatabi")
                    .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                HStack(spacing: 10) {
                    Button(action: onUndo) { Text("Undo").font(.body.weight(.semibold)).frame(maxWidth: .infinity) }
                        .buttonStyle(.glass)
                    Button(action: onDone) { Text("Done").font(.body.weight(.semibold)).frame(maxWidth: .infinity) }
                        .buttonStyle(.glassProminent)
                }
                .controlSize(.large)
                .padding(.top, 8)
            }
            .padding(24)
            .frame(maxWidth: .infinity)
            .background(Color.pageBackground, in: RoundedRectangle(cornerRadius: 36, style: .continuous))
            .padding(8)
        }
        .tint(Color(.accent))
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

private struct LedgerPicker: View {
    @Bindable var model: ShareModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            section("Trips", model.ledgers.filter(\.isTrip))
            section("Everyday", model.ledgers.filter { !$0.isTrip })
        }
        .scrollContentBackground(.hidden)
        .background(Color.pageBackground)
        .navigationTitle("Save to")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func section(_ title: LocalizedStringKey, _ ledgers: [ShareInbox.Ledger]) -> some View {
        if !ledgers.isEmpty {
            Section(title) {
                ForEach(ledgers) { ledger in
                    Button {
                        model.ledgerId = ledger.id
                        dismiss()
                    } label: {
                        HStack(spacing: 12) {
                            ShareTile(icon: ledger.isTrip ? "musubi-plane" : "musubi-home")
                            VStack(alignment: .leading, spacing: 2) {
                                Text(ledger.name).font(.body.weight(.medium)).foregroundStyle(.primary)
                                if let detail = ledger.detail { Text(detail).font(.footnote).foregroundStyle(.secondary) }
                            }
                            Spacer(minLength: 8)
                            if ledger.id == model.ledgerId {
                                Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(Color(.accent))
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .listRowBackground(Color.cardBackground)
        }
    }
}
