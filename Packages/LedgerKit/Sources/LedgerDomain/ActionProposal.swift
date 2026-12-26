import Foundation

// A propose_action card: one app action on a ledger, run when the user taps the card's button. The harness checked the
// action against the ledger; the app checks who may run it (the creator, for most) when it shows the card and again on the tap.
public struct ActionProposal: Equatable, Sendable {
    public enum Action: String, CaseIterable, Sendable {
        case exportExcel = "export_excel"
        case inviteLink = "invite_link"
        case shareItinerary = "share_itinerary"
        case stopItineraryShares = "stop_itinerary_shares"
        case markDone = "mark_done"
        case reopen
    }

    public var action: Action
    // share_itinerary only: the day whose route the link shows; nil shares the whole itinerary.
    public var date: String?

    public init(action: Action, date: String? = nil) {
        self.action = action
        self.date = date
    }

    // Export and the two links can run again from an answered card; the rest change the ledger once.
    public var isRepeatable: Bool { [.exportExcel, .inviteLink, .shareItinerary].contains(action) }
    // Only the ledger's creator completes, reopens or publishes it; anyone in it can export or invite.
    public var needsOwner: Bool { [.shareItinerary, .stopItineraryShares, .markDone, .reopen].contains(action) }

    public static func decode(_ json: String) throws -> ActionProposal {
        guard let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              let action = (object["action"] as? String).flatMap(Action.init(rawValue:)) else { throw ProposalError.malformed(.actionJSON) }
        let date = (object["date"] as? String)?.trimmingCharacters(in: .whitespaces)
        return ActionProposal(action: action, date: action == .shareItinerary && date?.isEmpty == false ? date : nil)
    }
}
