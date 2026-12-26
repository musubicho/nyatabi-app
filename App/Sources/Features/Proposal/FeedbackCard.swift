import LedgerPersistence
import UIKit

// A feedback card: the problem report the assistant wrote, and what goes with it. Nothing is sent until the user taps Send.
struct FeedbackCardConfiguration: UIContentConfiguration {
    var draft: Result<FeedbackReportBuilder.Draft, Error>
    var state: ProposalState
    var signedIn: Bool
    var sending: Bool
    var onSend: @MainActor () -> Void
    var onDismiss: @MainActor () -> Void

    func makeContentView() -> UIView & UIContentView { ChatCardParts.unanimated { FeedbackCardContentView(configuration: self) } }
    func updated(for state: UIConfigurationState) -> FeedbackCardConfiguration { self }

    static func attachments(cards: Int) -> String {
        let parts = (cards > 0 ? [cards == 1 ? String(localized: "1 card") : String(localized: "\(cards) cards")] : [])
            + [String(localized: "device and app version"), String(localized: "diagnostics from the last 2 hours")]
        return String(localized: "Also sends: \(parts.joined(separator: " · "))")
    }
}

final class FeedbackCardContentView: ChatCardContentView<FeedbackCardConfiguration> {
    private let bodySlot = UIStackView()
    private let footerSlot = UIStackView()

    override init(configuration: FeedbackCardConfiguration) {
        super.init(configuration: configuration)
        bodySlot.axis = .vertical
        bodySlot.spacing = Spacing.s
        footerSlot.axis = .vertical
        let header = ChatCardParts.header(String(localized: "Report a Problem"), symbol: "exclamationmark.bubble")
        for view in [header, bodySlot, footerSlot] { card.stack.addArrangedSubview(view) }
        apply()
    }

    override func apply() {
        setDrafting(current.state == .drafting)
        card.alpha = current.state == .dismissed ? 0.55 : 1
        bodySlot.arrangedSubviews.forEach { $0.removeFromSuperview() }
        switch current.draft {
        case .success(let draft):
            bodySlot.addArrangedSubview(label(draft.title, style: .headline))
            for (title, text) in [(String(localized: "What happened"), draft.happened), (String(localized: "Expected"), draft.expected),
                                  (String(localized: "Actual"), draft.actual)] {
                bodySlot.addArrangedSubview(section(title, text))
            }
            if current.state == .pending || current.state == .drafting {
                bodySlot.addArrangedSubview(ChatCardParts.note(FeedbackCardConfiguration.attachments(cards: draft.cards?.count ?? 0)))
            }
        case .failure(let error):
            bodySlot.addArrangedSubview(ChatCardParts.warning(NetworkFailure.message(error)))
        }
        renderFooter()
    }

    private func label(_ text: String, style: UIFont.TextStyle, color: UIColor = .label) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = .appPreferredFont(forTextStyle: style)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = color
        label.numberOfLines = 0
        return label
    }

    private func section(_ title: String, _ text: String) -> UIView {
        let stack = UIStackView(arrangedSubviews: [label(title, style: .footnote, color: .secondaryLabel), label(text, style: .subheadline)])
        stack.axis = .vertical
        stack.spacing = 2
        stack.isAccessibilityElement = true
        stack.accessibilityLabel = "\(title), \(text)"
        return stack
    }

    private func renderFooter() {
        footerSlot.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let valid = (try? current.draft.get()) != nil
        let footer: UIView = switch current.state {
        case .pending, .drafting:
            ChatCardParts.trailing(
                [ChatCardParts.button(String(localized: "Not Now"), identifier: "feedback-dismiss") { [weak self] in self?.current.onDismiss() }]
                    + (valid ? [sendButton()] : [])
            )
        case .accepted:
            ChatCardParts.done(String(localized: "Sent"))
        case .dismissed:
            ChatCardParts.note(String(localized: "Not sent"))
        }
        if current.state == .drafting { ChatCardParts.reserve(footer) }
        if current.sending {
            for case let button as UIButton in (footer as? UIStackView)?.arrangedSubviews ?? [] { button.isEnabled = false }
        }
        footerSlot.addArrangedSubview(footer)
    }

    private func sendButton() -> UIButton {
        let title = current.signedIn ? String(localized: "Send") : String(localized: "Sign In to Send")
        let button = ChatCardParts.button(title, prominent: true, identifier: "feedback-send") { [weak self] in self?.current.onSend() }
        button.configuration?.showsActivityIndicator = current.sending
        return button
    }
}
