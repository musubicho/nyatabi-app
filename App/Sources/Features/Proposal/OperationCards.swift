import LedgerDomain
import LedgerPersistence
import UIKit

// What a tools.run message holds (OperationStore): the operation, what it said it did, and how its undo went.
struct OperationRecord {
    var id = ""
    var args: [String: Any] = [:]
    var line = ""
    var hasUndo = false
    // The device that ran a direct operation; only it can undo it.
    var device: String?
    var undoFailed: String?
    var doneLine: String?

    init(_ payload: String?) {
        guard let object = (try? JSONSerialization.jsonObject(with: Data((payload ?? "").utf8))) as? [String: Any] else { return }
        id = object["id"] as? String ?? ""
        args = object["args"] as? [String: Any] ?? [:]
        hasUndo = object["undo"] is [String: Any]
        device = object["device"] as? String
        line = object["line"] as? String ?? object["summary"] as? String ?? ""
        undoFailed = object["undoFailed"] as? String
        let done = object["done"] as? [String: Any]
        doneLine = done?["line"] as? String ?? done?["summary"] as? String
    }
}

// The generic confirm card's words per operation; an operation the app does not name yet still gets a plain card.
enum OperationLabels {
    struct Card {
        var title: String
        var symbol: String
        var detail: String?
        var button: String
        var done: String
    }

    static func card(_ id: String, args: [String: Any] = [:], isTrip: Bool, settlement: String? = nil) -> Card {
        let name = args["name"] as? String ?? ""
        return switch id {
        case "ledger.delete":
            Card(title: isTrip ? String(localized: "Delete Trip") : String(localized: "Delete Ledger"), symbol: "trash",
                 detail: isTrip ? String(localized: "The trip and its expenses will be removed.") : String(localized: "The ledger and its expenses will be removed."),
                 button: String(localized: "Delete"), done: String(localized: "Deleted"))
        case "plan.delete":
            Card(title: String(localized: "Delete Plan"), symbol: "trash", detail: nil, button: String(localized: "Delete"), done: String(localized: "Deleted"))
        case "ledger.setRate":
            Card(title: String(localized: "Exchange Rate"), symbol: "arrow.left.arrow.right",
                 detail: String(localized: "1 \(args["currency"] as? String ?? "") = \(args["rate"] as? String ?? "") \(settlement ?? "")"),
                 button: String(localized: "Use This Rate"), done: String(localized: "Rate set"))
        case "member.add":
            Card(title: String(localized: "Add \(name)"), symbol: "person.badge.plus",
                 detail: String(localized: "A person in this ledger, without a device; they can join later. People can't be removed afterwards."),
                 button: String(localized: "Add"), done: String(localized: "Added"))
        case "member.makeCompanion":
            Card(title: String(localized: "Make Companion"), symbol: "person.2", detail: String(localized: "\(name) shares costs from now on."),
                 button: String(localized: "Make Companion"), done: String(localized: "Done"))
        case "member.remove":
            Card(title: String(localized: "Remove \(name)"), symbol: "person.badge.minus", detail: String(localized: "Their device stops syncing this ledger."),
                 button: String(localized: "Remove"), done: String(localized: "Removed"))
        case "member.leave":
            Card(title: isTrip ? String(localized: "Leave Trip") : String(localized: "Leave Ledger"), symbol: "rectangle.portrait.and.arrow.right",
                 detail: String(localized: "This phone stops syncing it. Someone has to invite you again to come back."),
                 button: String(localized: "Leave"), done: String(localized: "Left"))
        case "member.revokeInviteLinks":
            Card(title: String(localized: "Stop Invite Links"), symbol: "link", detail: String(localized: "Links sent so far stop working. People who already joined stay."),
                 button: String(localized: "Stop Links"), done: String(localized: "Links stopped"))
        default:
            Card(title: String(localized: "Confirm"), symbol: "checkmark.circle", detail: nil, button: String(localized: "Confirm"), done: String(localized: "Done"))
        }
    }
}

// A direct operation the assistant ran: one line saying what changed, with Undo until the chat moves on.
struct OperationDoneConfiguration: UIContentConfiguration {
    var line: String
    var state: ProposalState
    var undoFailed: String?
    var undoable = true
    var running: Bool
    var onUndo: @MainActor () -> Void

    var canUndo: Bool { state == .pending && undoable }
    var note: String? {
        if let undoFailed { return String(localized: "Couldn't undo: \(undoFailed)") }
        return state == .dismissed ? String(localized: "Undone") : nil
    }

    func makeContentView() -> UIView & UIContentView { ChatCardParts.unanimated { OperationDoneContentView(configuration: self) } }
    func updated(for state: UIConfigurationState) -> OperationDoneConfiguration { self }
}

final class OperationDoneContentView: ChatCardContentView<OperationDoneConfiguration> {
    private let glyph = UIImageView()
    private let label = UILabel()
    private let undo = UIButton.capsule(.tint)
    private let note = ChatCardParts.note("")

    override init(configuration: OperationDoneConfiguration) {
        super.init(configuration: configuration)
        card.inset = 0
        card.stack.spacing = Spacing.xs
        card.stack.isLayoutMarginsRelativeArrangement = true
        card.stack.directionalLayoutMargins = NSDirectionalEdgeInsets(top: Spacing.m, leading: Spacing.l, bottom: Spacing.m, trailing: Spacing.l)
        glyph.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .subheadline)
        glyph.setContentHuggingPriority(.required, for: .horizontal)
        glyph.isAccessibilityElement = false
        label.font = .appPreferredFont(forTextStyle: .subheadline)
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        undo.configuration?.title = String(localized: "Undo")
        undo.accessibilityIdentifier = "operation-undo"
        undo.setContentHuggingPriority(.required, for: .horizontal)
        undo.setContentCompressionResistancePriority(.required, for: .horizontal)
        undo.addAction(UIAction { [weak self] _ in self?.current.onUndo() }, for: .primaryActionTriggered)
        // The note sits under the line, where its text starts.
        let text = UIStackView(arrangedSubviews: [label, note])
        text.axis = .vertical
        text.spacing = 2
        let row = UIStackView(arrangedSubviews: [glyph, text, undo])
        row.alignment = .center
        row.spacing = Spacing.s
        row.setCustomSpacing(Spacing.m, after: text)
        card.stack.addArrangedSubview(row)
        apply()
    }

    override func apply() {
        let undone = current.state == .dismissed && current.undoFailed == nil
        glyph.image = UIImage(systemName: undone ? "arrow.uturn.backward.circle" : "checkmark.circle.fill")
        glyph.tintColor = undone ? .secondaryLabel : .matcha
        label.attributedText = NSAttributedString(string: current.line, attributes: [
            .foregroundColor: undone ? UIColor.secondaryLabel : UIColor.label,
            .strikethroughStyle: undone ? NSUnderlineStyle.single.rawValue : 0,
        ])
        undo.isHidden = !current.canUndo
        undo.isEnabled = !current.running
        note.text = current.note
        note.isHidden = current.note == nil
    }
}
