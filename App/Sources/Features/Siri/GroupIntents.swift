import AppIntents
import Foundation
import LedgerDomain
import LedgerPersistence

struct AskMeetupIntent: AppIntent {
    static let title: LocalizedStringResource = "Ask Where to Meet"
    static let description = IntentDescription("Ask everyone in your trip's group chat where to meet up.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetIntent {
        let target: SiriGroup.Target
        switch SiriGroup.target() {
        case .failure(let problem): return .result(dialog: IntentDialog(stringLiteral: problem.text), snippetIntent: problem.snippet)
        case .success(let found): target = found
        }
        let sent = try await SiriGroup.send(String(localized: "Where should we meet up?"), to: target)
        return .result(dialog: sent.dialog, snippetIntent: GroupSendSnippetIntent(ledgerId: target.trip.ledger.id, body: sent.body, delivered: sent.delivered,
                                                                               showsNext: true))
    }
}

struct TellEveryoneIntent: AppIntent {
    static let title: LocalizedStringResource = "Tell Everyone"
    static let description = IntentDescription("Send a message to everyone in your trip's group chat.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Message", requestValueDialog: "What should I say?")
    var text: String?

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetIntent {
        let target: SiriGroup.Target
        switch SiriGroup.target() {
        case .failure(let problem): return .result(dialog: IntentDialog(stringLiteral: problem.text), snippetIntent: problem.snippet)
        case .success(let found): target = found
        }
        let said: String
        if let text, !text.isEmpty { said = text } else { said = try await $text.requestValue() }
        let sent = try await SiriGroup.send(said, to: target)
        return .result(dialog: sent.dialog, snippetIntent: GroupSendSnippetIntent(ledgerId: target.trip.ledger.id, body: sent.body, delivered: sent.delivered,
                                                                               showsNext: false))
    }
}

struct GroupSendSnippetIntent: SnippetIntent {
    static let title: LocalizedStringResource = "Group Message Card"
    static let isDiscoverable = false

    @Parameter var ledgerId: String?
    @Parameter var body: String?
    @Parameter var delivered: Bool
    @Parameter var showsNext: Bool
    @Parameter var problem: String?

    init() {}
    init(ledgerId: EntityID, body: String, delivered: Bool, showsNext: Bool) {
        self.ledgerId = ledgerId.description
        self.body = body
        self.delivered = delivered
        self.showsNext = showsNext
    }
    init(problem: String, ledgerId: EntityID?) {
        self.problem = problem
        self.ledgerId = ledgerId?.description
        delivered = false
        showsNext = false
    }

    @MainActor
    func perform() async throws -> some IntentResult & ShowsSnippetView {
        let trip: SiriTrip? = if case .trip(let found) = try SiriTrip.current() { found } else { nil }
        return .result(view: GroupSendCard(trip: trip, message: body, delivered: delivered, showsNext: showsNext, problem: problem,
                                           ledgerId: ledgerId.flatMap(EntityID.init)))
    }
}

@MainActor enum SiriGroup {
    struct Target {
        var trip: SiriTrip
        var participantId: String
        var name: String
    }

    struct Problem: Error {
        var text: String
        var ledgerId: EntityID?
        var snippet: GroupSendSnippetIntent { GroupSendSnippetIntent(problem: text, ledgerId: ledgerId) }
    }

    struct Sent {
        var body: String
        var delivered: Bool
        var dialog: IntentDialog { delivered ? "Sent to the group." : "Queued. It goes out when you're back online." }
    }

    private static let deliveryWait: Duration = .seconds(6)

    static func target() -> Result<Target, Problem> {
        let lookup: SiriTrip.Lookup
        do { lookup = try SiriTrip.current() } catch { return .failure(Problem(text: NetworkFailure.message(error))) }
        guard case .trip(let trip) = lookup else {
            let ledgerId: EntityID? = if case .locked(let ledger) = lookup { ledger.id } else { nil }
            return .failure(Problem(text: TripSpeech.unavailableText(lookup), ledgerId: ledgerId))
        }
        guard AccountModel.shared.isSignedIn else { return .failure(Problem(text: AISource.signInNotice, ledgerId: trip.ledger.id)) }
        let me = AppServices.actorId
        let offered = (try? AppServices.store.writer.read { try LedgerViewController.offersGroupChat($0, ledgerId: trip.ledger.id, me: me) }) ?? false
        let people = GroupPeople.load(ledgerId: trip.ledger.id)
        guard offered, let participantId = people.me, let name = people.participants[participantId]?.name else {
            return .failure(Problem(text: String(localized: "This trip has no group chat yet."), ledgerId: trip.ledger.id))
        }
        return .success(Target(trip: trip, participantId: participantId, name: name))
    }

    static func send(_ text: String, to target: Target) async throws -> Sent {
        let body = "@\(GroupPeople.everyoneName) \(text)"
        AppServices.startSyncIfNeeded()
        let id = try await AppServices.group.send(ledgerId: target.trip.ledger.id, body: body, mentions: [GroupMessage.everyoneMention], replyTo: nil,
                                                  images: [], participantId: target.participantId, senderName: target.name)
        let clock = ContinuousClock()
        let end = clock.now + deliveryWait
        while clock.now < end {
            let pending = (try? AppServices.groupStore.drafts(ledgerId: target.trip.ledger.id)) ?? []
            guard pending.contains(where: { $0.id == id }) else { return Sent(body: body, delivered: true) }
            try? await Task.sleep(for: .milliseconds(300))
        }
        return Sent(body: body, delivered: false)
    }
}
