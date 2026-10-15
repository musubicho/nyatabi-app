import LedgerAgent
import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

struct GroupMemoryGroup: Identifiable {
    var person: Participant
    var memories: [CloudMemory]
    var id: EntityID { person.id }

    static func make(memories: [EntityID: [CloudMemory]], participants: [Participant]) -> [GroupMemoryGroup] {
        participants.compactMap { person in
            let own = (memories[person.id] ?? []).sorted { ($0.recordedAt, $1.id) > ($1.recordedAt, $0.id) }
            return own.isEmpty ? nil : GroupMemoryGroup(person: person, memories: own)
        }
    }
}

struct GroupAgentMemoryView: View {
    var memories: LedgerMemberMemories
    var participants: [Participant]

    private var groups: [GroupMemoryGroup] { GroupMemoryGroup.make(memories: memories.byParticipant, participants: participants) }

    var body: some View {
        List {
            if !memories.isAvailable {
                Section { empty(String(localized: "Needs Nyatabi Cloud"), detail: String(localized: "Sign in and use Nyatabi Cloud to see what Musubi remembers about your companions.")) }
            } else if groups.isEmpty {
                Section { empty(String(localized: "Nothing remembered yet"), detail: String(localized: "Food restrictions, allergies, and health notes your companions mention in the group chat show up here.")) }
            } else {
                ForEach(groups) { group in
                    Section {
                        ForEach(group.memories) { memory in
                            LedgerMemoryChip(memory: memory)
                                .contextMenu {
                                    Button(role: .destructive) { Task { await memories.forget(memory) } } label: {
                                        Label("Forget", menuMusubi: "trash")
                                    }
                                }
                                .accessibilityElement(children: .combine)
                                .accessibilityAction(named: String(localized: "Forget")) { Task { await memories.forget(memory) } }
                        }
                    } header: {
                        Text(verbatim: group.person.name)
                    }
                    .listRowBackground(Color.cardBackground)
                }
                Section {
                    Text("All members can see these, and any member can forget one. Touch and hold a memory to forget it.")
                        .font(.footnote).foregroundStyle(.secondary)
                        .listCaptionRow()
                }
            }
            if let error = memories.error {
                Section { Text(error).font(.footnote).foregroundStyle(.red).listCaptionRow() }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.pageBackground)
        .task { await memories.load() }
        .refreshable { await memories.load() }
    }

    private func empty(_ title: String, detail: String) -> some View {
        ContentUnavailableView {
            Label {
                Text(title)
            } icon: {
                Image("state-memory").resizable().scaledToFit().frame(width: 120, height: 120)
            }
        } description: {
            Text(detail)
        }
        .listRowBackground(Color.clear)
    }
}

final class GroupAgentMemoryViewController: UIHostingController<GroupAgentMemoryView> {
    init(memories: LedgerMemberMemories, participants: [Participant]) {
        super.init(rootView: GroupAgentMemoryView(memories: memories, participants: participants))
        title = String(localized: "What Musubi remembers")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}
