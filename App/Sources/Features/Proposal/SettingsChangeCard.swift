import LedgerPersistence
import UIKit

// A propose_settings_change card: each setting with its value now and the one it gets, applied together with one tap.
struct SettingsChangeCardConfiguration: UIContentConfiguration {
    struct Row: Equatable {
        let title: String
        let from: String?
        let to: String
        let pro: Bool
    }

    var rows: Result<[Row], Error>
    var state: ProposalState
    var readOnly = false
    var applying: Bool
    var onApply: @MainActor () -> Void
    var onDismiss: @MainActor () -> Void

    func makeContentView() -> UIView & UIContentView { ChatCardParts.unanimated { SettingsChangeCardContentView(configuration: self) } }
    func updated(for state: UIConfigurationState) -> SettingsChangeCardConfiguration { self }
}

final class SettingsChangeCardContentView: ChatCardContentView<SettingsChangeCardConfiguration> {
    private let rowsSlot = UIStackView()
    private let footerSlot = UIStackView()

    override init(configuration: SettingsChangeCardConfiguration) {
        super.init(configuration: configuration)
        rowsSlot.axis = .vertical
        rowsSlot.spacing = Spacing.s
        footerSlot.axis = .vertical
        let header = ChatCardParts.header(String(localized: "Change Settings"), symbol: "gearshape")
        for view in [header, rowsSlot, footerSlot] { card.stack.addArrangedSubview(view) }
        apply()
    }

    override func apply() {
        setDrafting(current.state == .drafting)
        card.alpha = current.state == .dismissed ? 0.55 : 1
        card.isUserInteractionEnabled = !current.applying
        rowsSlot.arrangedSubviews.forEach { $0.removeFromSuperview() }
        switch current.rows {
        case .success(let rows):
            for row in rows { rowsSlot.addArrangedSubview(view(for: row)) }
        case .failure(let error):
            rowsSlot.addArrangedSubview(ChatCardParts.warning(NetworkFailure.message(error)))
        }
        renderFooter()
    }

    private func view(for row: SettingsChangeCardConfiguration.Row) -> UIView {
        let title = UILabel()
        title.font = .preferredFont(forTextStyle: .subheadline)
        title.adjustsFontForContentSizeCategory = true
        title.numberOfLines = 0
        title.text = row.pro ? "\(row.title) · \(Brand.pro)" : row.title
        let value = UILabel()
        value.font = .preferredFont(forTextStyle: .headline)
        value.adjustsFontForContentSizeCategory = true
        value.numberOfLines = 0
        // Once applied the old value is the new one, so only the result is shown.
        value.text = if current.state == .pending, let from = row.from { "\(from) → \(row.to)" } else { row.to }
        let stack = UIStackView(arrangedSubviews: [title, value])
        stack.axis = .vertical
        stack.spacing = 2
        stack.isAccessibilityElement = true
        stack.accessibilityLabel = "\(title.text ?? ""), \(value.text ?? "")"
        return stack
    }

    private func renderFooter() {
        footerSlot.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let valid = (try? current.rows.get()) != nil
        let footer: UIView = switch current.state {
        case .pending where current.readOnly, .drafting where current.readOnly:
            ChatCardParts.note(String(localized: "Read-only"))
        case .pending, .drafting:
            ChatCardParts.trailing(
                [ChatCardParts.button(String(localized: "Not Now")) { [weak self] in self?.current.onDismiss() }]
                    + (valid ? [ChatCardParts.button(String(localized: "Apply"), prominent: true, identifier: "settings-change-apply") { [weak self] in self?.current.onApply() }] : [])
            )
        case .accepted:
            ChatCardParts.done(String(localized: "Settings changed"))
        case .dismissed:
            ChatCardParts.note(String(localized: "Dismissed"))
        }
        if current.state == .drafting { ChatCardParts.reserve(footer) }
        if current.applying {
            for case let button as UIButton in (footer as? UIStackView)?.arrangedSubviews ?? [] { button.isEnabled = false }
        }
        footerSlot.addArrangedSubview(footer)
    }
}
