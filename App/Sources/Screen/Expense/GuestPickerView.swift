import LedgerDomain
import SwiftUI

struct GuestPickerView: View {
    var participants: [Participant]
    var onJoin: (GuestDraft) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var matches: [Participant] {
        participants.filter { trimmed.isEmpty ? $0.isGuest : $0.name.localizedCaseInsensitiveContains(trimmed) }
    }
    private var exactMatches: [Participant] { participants.filter { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame } }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("名字", text: $name)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("guest-name")
                    Button("加入这笔") {
                        join(GuestDraft(id: exactMatches.first?.id ?? EntityID(), name: trimmed))
                    }
                    .disabled(trimmed.isEmpty || exactMatches.count > 1)
                    .accessibilityIdentifier("guest-join")
                } footer: {
                    Text("只在你选中的消费里参与分摊。")
                }
                .listRowBackground(Color.cardBackground)
                if !matches.isEmpty {
                    Section(trimmed.isEmpty ? "之前的来宾" : "账本里已有的人") {
                        ForEach(matches) { person in
                            Button { join(GuestDraft(id: person.id, name: person.name)) } label: {
                                HStack(spacing: Spacing.s) {
                                    AvatarView(name: person.name, avatar: person.avatar, size: 32, isGuest: person.isGuest)
                                    Text(person.name).foregroundStyle(.primary)
                                    Spacer()
                                }
                                .frame(minHeight: 44)
                            }
                            .accessibilityLabel(person.name + (person.isGuest ? "，来宾" : "，同行人"))
                        }
                    }
                    .listRowBackground(Color.cardBackground)
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Color.pageBackground)
            .navigationTitle("添加来宾")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
        }
    }

    private func join(_ guest: GuestDraft) {
        onJoin(guest)
        dismiss()
    }
}
