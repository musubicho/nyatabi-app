import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

final class ClipClaimViewController: UIViewController {
    private let ledger: Ledger
    private let onDone: () -> Void

    init(ledger: Ledger, onDone: @escaping () -> Void) {
        self.ledger = ledger
        self.onDone = onDone
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = String(localized: "Join “\(ledger.name)”")
        navigationItem.largeTitleDisplayMode = .never
        view.backgroundColor = .pageBackground
        let host = UIHostingController(rootView: ClipClaimView(ledger: ledger, onDone: onDone))
        host.view.backgroundColor = .clear
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
    }
}

struct ClipClaimView: View {
    let ledger: Ledger
    var onDone: () -> Void
    @State private var participants: [Participant] = []
    @State private var memberCount = 0
    @State private var newName = ""
    @State private var error: String?

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(ledger.name).font(.headline)
                    Text(summary).font(.footnote).foregroundStyle(.secondary)
                }
                .listRowBackground(Color.cardBackground)
            }
            if !participants.isEmpty {
                Section {
                    ForEach(participants) { participant in
                        Button { claim(participant) } label: {
                            HStack(spacing: Spacing.m) {
                                AvatarView(name: participant.name, avatar: participant.avatar, size: 32, isGuest: participant.isGuest)
                                Text(participant.name).font(.body.weight(.medium))
                                Spacer()
                                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                            }
                        }
                        .tint(.primary)
                        .listRowBackground(Color.cardBackground)
                    }
                } header: {
                    Text("Which one are you?")
                } footer: {
                    Text("If someone already added your name to the trip, pick it and the expenses under that name become yours.")
                }
            }
            Section {
                TextField("Your name", text: $newName)
                    .listRowBackground(Color.cardBackground)
                Button("Join as a New Member") { claimAsNew() }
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
        .task {
            participants = (try? ClipServices.store.unclaimedParticipants(ledgerId: ledger.id)) ?? []
            memberCount = (try? ClipServices.store.participants(ledgerId: ledger.id).count) ?? 0
        }
    }

    private var summary: String {
        let people = String(localized: "\(memberCount) people")
        guard let dates = DayFormat.range(ledger.startsOn, ledger.endsOn) else { return people }
        return "\(dates) · \(people)"
    }

    private func claim(_ participant: Participant) {
        perform { try ClipServices.store.claim(ledgerId: ledger.id, participantId: participant.id) }
    }

    private func claimAsNew() {
        perform { _ = try ClipServices.store.claimAsNew(ledgerId: ledger.id, name: newName) }
    }

    private func perform(_ action: () throws -> Void) {
        do {
            try action()
            onDone()
        } catch {
            self.error = NetworkFailure.message(error)
            participants = (try? ClipServices.store.unclaimedParticipants(ledgerId: ledger.id)) ?? []
        }
    }
}
