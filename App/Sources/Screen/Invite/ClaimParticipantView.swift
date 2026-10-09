import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

struct ClaimParticipantView: View {
    let ledgerId: EntityID
    let ledgerName: String
    var onDone: (String) -> Void
    @State private var participants: [Participant] = []
    @State private var newName = ""
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                if !participants.isEmpty {
                    Section {
                        ForEach(participants) { participant in
                            Button {
                                claim {
                                    try AppServices.store.claim(ledgerId: ledgerId, participantId: participant.id)
                                    return participant.name
                                }
                            } label: {
                                HStack(spacing: Spacing.m) {
                                    AvatarView(name: participant.name, avatar: participant.avatar, size: 32, isGuest: participant.isGuest)
                                    Text(participant.name).font(.body.weight(.medium))
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                                }
                            }
                            .accessibilityLabel(participant.isGuest ? String(localized: "\(participant.name), guest") : participant.name)
                            .tint(.primary)
                            .listRowBackground(Color.cardBackground)
                        }
                    } header: {
                        Text("Which one are you?")
                    } footer: {
                        Text("If someone already added your name to the ledger, pick it and the expenses under that name become yours.")
                    }
                }
                Section {
                    TextField("Your name", text: $newName)
                        .listRowBackground(Color.cardBackground)
                    Button("Join as a New Member") { claim { try AppServices.store.claimAsNew(ledgerId: ledgerId, name: newName).name } }
                        .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .listRowBackground(Color.cardBackground)
                } header: {
                    Text(participants.isEmpty ? "Which one are you?" : "Not listed")
                } footer: {
                    if let error { Text(error).foregroundStyle(.red) }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Color.pageBackground)
            .listSectionSpacing(Spacing.l)
            .navigationTitle("Join “\(ledgerName)”")
            .navigationBarTitleDisplayMode(.inline)
        }
        .interactiveDismissDisabled()
        .task {
            participants = (try? AppServices.store.unclaimedParticipants(ledgerId: ledgerId)) ?? []
            newName = (try? AppServices.store.profile()?.displayName) ?? ""
        }
    }

    private func claim(_ action: () throws -> String) {
        do {
            onDone(try action())
        } catch {
            self.error = NetworkFailure.message(error)
        }
    }
}
