import LedgerDomain
import LedgerPersistence
import LedgerSync
import Observation
import SwiftUI
import UIKit

@MainActor @Observable
final class SharedAIPointsModel {
    static let defaultCap = 100

    let ledgerId: EntityID
    private(set) var pool: AIPool?
    private(set) var saving = false
    private(set) var error: String?

    init(ledgerId: EntityID) {
        self.ledgerId = ledgerId
    }

    func load() async {
        guard let session = AISource.sessionToken else { return error = String(localized: "Sign in to share AI points.") }
        do {
            pool = try await AppServices.relay.aiPool(ledgerId: ledgerId, sessionToken: session)
            error = nil
        } catch {
            self.error = NetworkFailure.message(error)
        }
    }

    func save(_ setting: AIPool.Setting) async {
        guard let session = AISource.sessionToken, setting != pool?.mine else { return }
        let previous = pool
        pool?.mine = setting
        saving = true
        defer { saving = false }
        do {
            pool = try await AppServices.relay.setAIPool(ledgerId: ledgerId, setting, sessionToken: session)
            error = nil
        } catch {
            pool = previous
            self.error = NetworkFailure.message(error)
        }
    }
}

struct SharedAIPointsView: View {
    var model: SharedAIPointsModel
    var participants: [Participant]
    var myUserId: String?

    @State private var capText = ""
    @FocusState private var capFocused: Bool

    private var mine: AIPool.Setting { model.pool?.mine ?? AIPool.Setting(enabled: false, monthlyCapPoints: 0) }

    private var sharing: Binding<Bool> {
        Binding(get: { mine.enabled }, set: { on in
            let cap = on && mine.monthlyCapPoints == 0 ? SharedAIPointsModel.defaultCap : mine.monthlyCapPoints
            capText = String(cap)
            Task { await model.save(AIPool.Setting(enabled: on, monthlyCapPoints: cap)) }
        })
    }

    var body: some View {
        List {
            Section {
                TileRow(String(localized: "Let members use my points"), symbol: "gift", color: .accentColor) {
                    Toggle(String(localized: "Let members use my points"), isOn: sharing).labelsHidden()
                        .disabled(model.pool == nil || model.saving)
                        .accessibilityIdentifier("ai-pool-enabled")
                }
                if mine.enabled {
                    HStack {
                        Text("Monthly limit").font(.body.weight(.medium))
                        Spacer(minLength: Spacing.s)
                        TextField(String(localized: "Points"), text: $capText)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .font(.system(.body, design: .rounded, weight: .semibold)).monospacedDigit()
                            .focused($capFocused)
                            .frame(maxWidth: 120)
                            .accessibilityIdentifier("ai-pool-cap")
                        Text("pts").foregroundStyle(.secondary)
                    }
                }
            } footer: {
                Text("When a member runs out of AI points, Musubi uses points from members who share theirs, up to each one's monthly limit. Limits reset at the start of each month (UTC).")
            }
            .listRowBackground(Color.cardBackground)

            if let pool = model.pool, !pool.contributors.isEmpty {
                Section {
                    ForEach(pool.contributors, id: \.userId) { contributor in
                        LabeledContent(name(userId: contributor.userId, participantId: contributor.participantId, fallback: contributor.name)) {
                            Text("\(contributor.usedPoints) / \(contributor.capPoints) pts").monospacedDigit()
                        }
                    }
                } header: {
                    Text("Sharing This Month")
                }
                .listRowBackground(Color.cardBackground)
            }

            if let pool = model.pool, !pool.usage.isEmpty {
                Section {
                    ForEach(pool.usage, id: \.self) { row in
                        LabeledContent(usageTitle(row, pool: pool)) {
                            Text("\(row.points) pts").monospacedDigit()
                        }
                    }
                } header: {
                    Text("Used This Month")
                }
                .listRowBackground(Color.cardBackground)
            }

            if let error = model.error {
                Section { Text(error).font(.footnote).foregroundStyle(.red).listCaptionRow() }
            }
        }
        .listStyle(.insetGrouped)
        .settingsStyle()
        .task {
            await model.load()
            capText = String(mine.monthlyCapPoints)
        }
        .refreshable { await model.load() }
        .onChange(of: capFocused) { _, focused in
            if !focused { commitCap() }
        }
        .onSubmit(commitCap)
        .toolbar {
            if capFocused {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button(String(localized: "Done")) { capFocused = false }
                }
            }
        }
    }

    private func commitCap() {
        guard let cap = Int(capText.filter(\.isNumber)), cap <= 1_000_000 else { return capText = String(mine.monthlyCapPoints) }
        capText = String(cap)
        Task { await model.save(AIPool.Setting(enabled: mine.enabled, monthlyCapPoints: cap)) }
    }

    private func usageTitle(_ row: AIPool.Usage, pool: AIPool) -> String {
        let user = name(userId: row.userId, participantId: row.participantId, fallback: nil)
        if row.payerUserId == myUserId { return String(localized: "\(user) used your points") }
        let payer = pool.contributors.first { $0.userId == row.payerUserId }
        let payerName = name(userId: row.payerUserId, participantId: payer?.participantId, fallback: payer?.name)
        return String(localized: "\(user) used \(payerName)’s points")
    }

    private func name(userId: String, participantId: String?, fallback: String?) -> String {
        if userId == myUserId { return String(localized: "You") }
        if let participantId, let person = participants.first(where: { $0.id.description == participantId }) { return person.name }
        return fallback ?? String(localized: "A former member")
    }
}

final class SharedAIPointsViewController: UIHostingController<SharedAIPointsView> {
    init(ledgerId: EntityID, participants: [Participant]) {
        let me = Keychain.read(account: AccountModel.userIdKey).flatMap { $0.isEmpty ? nil : $0 }
        super.init(rootView: SharedAIPointsView(model: SharedAIPointsModel(ledgerId: ledgerId), participants: participants, myUserId: me))
        title = String(localized: "Shared AI Points")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}
