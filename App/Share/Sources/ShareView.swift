import SwiftUI

struct ShareView: View {
    @Bindable var model: ShareModel
    var onCancel: () -> Void
    var onSubmit: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    pages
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
                    if model.pages.count > 1 {
                        Text("These screenshots are read as one bill, in any order.").frame(maxWidth: .infinity)
                    }
                }
                Section {
                    NavigationLink {
                        LedgerPicker(model: model)
                    } label: {
                        HStack(spacing: 12) {
                            ShareTile(icon: model.ledger?.isTrip == false ? "musubi-home" : "musubi-plane", color: model.ledger?.isTrip == false ? .kin : Color(.accent))
                            Text("Record in").font(.body.weight(.medium))
                            Spacer(minLength: 8)
                            Text(model.ledger?.name ?? String(localized: "Choose in Nyatabi")).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .disabled(model.ledgers.isEmpty)
                    HStack(spacing: 12) {
                        ShareTile(icon: "musubi-edit", color: Color(.accent))
                        TextField("Add a note, like “split with Kobayashi”", text: $model.note)
                    }
                }
                .listRowBackground(Color.cardBackground)
                if let failed = model.failed {
                    Section { Text(failed).foregroundStyle(.red) }.listRowBackground(Color.cardBackground)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.pageBackground)
            .navigationTitle("Add Expense")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark", action: onCancel).tint(.primary)
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button(action: onSubmit) {
                    Text("Open Nyatabi to Read").frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .disabled(model.pages.isEmpty)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }
        }
        .tint(Color(.accent))
    }

    @ViewBuilder private var pages: some View {
        if model.loading {
            ProgressView().frame(maxWidth: .infinity, minHeight: 212)
                .listRowBackground(Color.clear)
        } else if model.pages.isEmpty {
            Text("No images to read").foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 120)
                .listRowBackground(Color.clear)
        } else {
            HStack(spacing: 12) {
                ForEach(Array(model.pages.enumerated()), id: \.element.id) { index, page in
                    thumbnail(page, number: index + 1)
                }
            }
            .frame(maxWidth: .infinity)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
        }
    }

    private func thumbnail(_ page: ShareModel.Page, number: Int) -> some View {
        let width: CGFloat = model.pages.count > 3 ? 78 : 98
        return Color.cardBackground
            .overlay {
                if let image = page.thumbnail {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            }
            .frame(width: width, height: width * 2.17)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(alignment: .bottomLeading) {
                Text(number, format: .number)
                    .font(.caption.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(.white)
                    .frame(minWidth: 20, minHeight: 20)
                    .background(.black.opacity(0.8), in: Capsule())
                    .padding(6)
            }
            .shadow(color: .black.opacity(0.1), radius: 8, y: 4)
            .accessibilityLabel(Text("Page \(number)"))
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
        .navigationTitle("Record in")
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
                            ShareTile(icon: ledger.isTrip ? "musubi-plane" : "musubi-home", color: ledger.isTrip ? Color(.accent) : .kin)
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

private struct ShareTile: View {
    var icon: String
    var color: Color

    var body: some View {
        Image(decorative: icon)
            .resizable()
            .scaledToFit()
            .frame(width: 24, height: 24)
            .frame(width: 32, height: 32)
            .background(color.opacity(0.16), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .accessibilityHidden(true)
    }
}
