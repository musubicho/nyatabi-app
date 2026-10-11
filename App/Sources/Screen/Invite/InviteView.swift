import LedgerDomain
import SwiftUI
import UIKit

struct InviteView: View {
    @State var model: InviteModel
    var onLeft: () -> Void
    @State private var confirmingLeave = false
    @State private var confirmingRevoke = false

    var body: some View {
        List {
            Section {
                if let message = model.nearby.message {
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                    Button("Retry") { model.nearby.retry() }
                } else if model.nearby.peers.isEmpty {
                    HStack(spacing: Spacing.m) {
                        ProgressView()
                        Text("Looking for nearby iPhones…").foregroundStyle(.secondary)
                    }
                }
                ForEach(model.nearby.peers) { peer in
                    HStack(spacing: Spacing.m) {
                        tileRow("iphone", peer.name, detail: peer.connected ? peer.distance.map { String(localized: "About \(Measurement(value: Double($0), unit: UnitLength.meters).formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(1)))))") } ?? String(localized: "Nearby") : String(localized: "Connecting…"))
                        Spacer()
                        if model.isMember(peer) {
                            Text("Joined").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                        } else if peer.invited {
                            Label("Sent", systemImage: "checkmark.circle.fill").font(.footnote.weight(.semibold)).foregroundStyle(Color.matcha)
                        } else if peer.connected {
                            Button("Invite") { Task { await model.inviteNearby(peer.id) } }
                                .font(.footnote.weight(.semibold))
                                .disabled(model.inviteURL == nil)
                        } else {
                            ProgressView()
                        }
                    }
                }
            } header: {
                Text("Nearby iPhones")
            } footer: {
                Text(model.nearby.supportsUWB
                     ? "Ask them to open Nyatabi and tap Join a Nearby Trip or Ledger under + at the top right of Home. Touching the two iPhones together sends the invitation automatically."
                     : "Ask them to open Nyatabi and tap Join a Nearby Trip or Ledger under + at the top right of Home, then tap their name here.")
            }
            .listRowBackground(Color.cardBackground)

            Section {
                if let url = model.inviteURL {
                    ShareLink(item: url, subject: Text("Join “\(model.ledger.name)”"), message: Text("Track “\(model.ledger.name)” together in Nyatabi")) {
                        tileRow("link", String(localized: "Send Invite Link"), detail: String(localized: "Valid for 7 days; anyone in the group chat can join"))
                    }
                    .tint(.primary)
                    .accessibilityIdentifier("invite-link")
                    .accessibilityValue(url.absoluteString)
                } else if model.loading {
                    HStack { ProgressView(); Text("Preparing the invitation…").foregroundStyle(.secondary) }
                }
                if model.amOwner {
                    Button("Revoke All Invite Links") { confirmingRevoke = true }
                        .disabled(model.inviteURL == nil)
                        .confirmationDialog("Invite links you've sent will no longer work. Members who already joined aren't affected.", isPresented: $confirmingRevoke, titleVisibility: .visible) {
                            Button("Revoke Links", role: .destructive) { Task { await model.revokeLinks() } }
                        }
                }
            } header: {
                Text("Remote Invite")
            }
            .listRowBackground(Color.cardBackground)

            if !model.members.isEmpty {
                Section("Joined iPhones") {
                    ForEach(model.members) { member in
                        HStack(spacing: Spacing.m) {
                            AvatarView(name: member.name, avatar: member.avatar, size: 32)
                            Text(member.isMe ? String(localized: "\(member.name) (you)") : member.name)
                            if member.isOwner {
                                Spacer()
                                Text("Owner").font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        .swipeActions {
                            if model.amOwner, !member.isMe {
                                Button("Remove", role: .destructive) { Task { await model.remove(member) } }
                            }
                        }
                    }
                }
                .listRowBackground(Color.cardBackground)
            }

            Section {
                Button(model.ledger.isTrip ? "Leave This Trip" : "Leave This Ledger", role: .destructive) { confirmingLeave = true }
                    .confirmationDialog("After leaving, it becomes read-only on your phone. Other members aren't affected.", isPresented: $confirmingLeave, titleVisibility: .visible) {
                        Button(model.ledger.isTrip ? "Leave This Trip" : "Leave This Ledger", role: .destructive) {
                            Task { if await model.leave() { onLeft() } }
                        }
                    }
            }
            .listRowBackground(Color.cardBackground)
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.pageBackground)
        .listSectionSpacing(Spacing.l)
        .task {
            await model.prepare()
            // ponytail: polls the relay every 5 s while this page is open; switch to a sync socket membership frame if the relay grows one.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                await model.refreshMembers()
            }
        }
        .onAppear { model.nearby.start() }
        .onDisappear { model.nearby.stop() }
        .refreshable { await model.prepare() }
    }

    private func tileRow(_ symbol: String, _ title: String, detail: String) -> some View {
        HStack(spacing: Spacing.m) {
            IconTile(symbol: symbol, color: .accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.medium))
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}

final class InviteViewController: UIHostingController<InviteView> {
    init(ledger: Ledger) {
        weak var weakSelf: InviteViewController?
        super.init(rootView: InviteView(model: InviteModel(ledger: ledger)) { weakSelf?.navigationController?.popViewController(animated: true) })
        weakSelf = self
        title = String(localized: "Invite")
        navigationItem.largeTitleDisplayMode = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}
