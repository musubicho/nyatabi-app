import UIKit

// An open_screen card: where in the app the assistant sends the user, with one button that goes there.
struct OpenScreenCardConfiguration: UIContentConfiguration {
    var title: String
    var onOpen: (@MainActor () -> Void)?

    func makeContentView() -> UIView & UIContentView { ChatCardParts.unanimated { OpenScreenCardContentView(configuration: self) } }
    func updated(for state: UIConfigurationState) -> OpenScreenCardConfiguration { self }
}

final class OpenScreenCardContentView: ChatCardContentView<OpenScreenCardConfiguration> {
    private let header = CardHeaderView()
    private let footerSlot = UIStackView()

    override init(configuration: OpenScreenCardConfiguration) {
        super.init(configuration: configuration)
        footerSlot.axis = .vertical
        for view in [header, footerSlot] { card.stack.addArrangedSubview(view) }
        apply()
    }

    override func apply() {
        header.show(current.title, symbol: "gearshape")
        footerSlot.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if let onOpen = current.onOpen {
            footerSlot.addArrangedSubview(ChatCardParts.trailing([ChatCardParts.button(String(localized: "Open"), prominent: true, identifier: "open-screen") { onOpen() }]))
        } else {
            footerSlot.addArrangedSubview(ChatCardParts.note(String(localized: "Not available in this version")))
        }
    }
}
