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
                                    Image(systemName: "person.fill")
                                        .font(.footnote.weight(.semibold))
                                        .foregroundStyle(Color.accentColor)
                                        .frame(width: 32, height: 32)
                                        .background(Color.accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: Spacing.s, style: .continuous))
                                    Text(participant.name).font(.body.weight(.medium))
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                                }
                            }
                            .tint(.primary)
                            .listRowBackground(Color.cardBackground)
                        }
                    } header: {
                        Text("你是哪位？")
                    } footer: {
                        Text("账本里已经有人记过你的名字的话，选中它，之前记在这个名字下的消费会归到你名下。")
                    }
                }
                Section {
                    TextField("你的名字", text: $newName)
                        .listRowBackground(Color.cardBackground)
                    Button("以新成员加入") { claim { try AppServices.store.claimAsNew(ledgerId: ledgerId, name: newName).name } }
                        .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .listRowBackground(Color.cardBackground)
                } header: {
                    Text(participants.isEmpty ? "你是哪位？" : "不在上面")
                } footer: {
                    if let error { Text(error).foregroundStyle(.red) }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Color.pageBackground)
            .listSectionSpacing(Spacing.l)
            .navigationTitle("加入「\(ledgerName)」")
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
            self.error = error.localizedDescription
        }
    }
}
