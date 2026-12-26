import UIKit

// An open_screen card: where in the app the assistant sends the user, with one button that goes there.
struct OpenScreenCardConfiguration: UIContentConfiguration {
    var title: String
    var onOpen: (@MainActor () -> Void)?

    func makeContentView() -> UIView & UIContentView { ChatCardParts.unanimated { OpenScreenCardContentView(configuration: self) } }
    func updated(for state: UIConfigurationState) -> OpenScreenCardConfiguration { self }
}

final class OpenScreenCardContentView: ChatCardContentView<OpenScreenCardConfiguration> {
    private let row = UIStackView()

    override init(configuration: OpenScreenCardConfiguration) {
        super.init(configuration: configuration)
        row.alignment = .center
        row.spacing = Spacing.s
        card.stack.addArrangedSubview(row)
        apply()
    }

    override func apply() {
        row.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let header = ChatCardParts.header(current.title, symbol: "gearshape")
        header.setContentHuggingPriority(.defaultLow, for: .horizontal)
        row.addArrangedSubview(header)
        let trailing: UIView = if let onOpen = current.onOpen {
            ChatCardParts.button(String(localized: "Open"), prominent: true, identifier: "open-screen") { onOpen() }
        } else {
            ChatCardParts.note(String(localized: "Not available in this version"))
        }
        // The title takes the spare width, so a short one ("Stats") does not stretch the button.
        trailing.setContentHuggingPriority(.required, for: .horizontal)
        row.addArrangedSubview(trailing)
    }
}
