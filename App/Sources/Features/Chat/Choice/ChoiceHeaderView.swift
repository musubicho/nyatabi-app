import UIKit

// Tile, question and a quiet second line; the answered state swaps the tile for a matcha check and the question for the pick.
final class ChoiceHeaderView: UIStackView {
    let tile = IconTileView(side: 32)
    let title = UILabel()
    let subtitle = UILabel()

    init() {
        super.init(frame: .zero)
        title.font = .appPreferredFont(forTextStyle: .headline)
        title.numberOfLines = 0
        subtitle.font = .appPreferredFont(forTextStyle: .footnote)
        subtitle.textColor = .secondaryLabel
        subtitle.numberOfLines = 0
        let texts = UIStackView(arrangedSubviews: [title, subtitle])
        texts.axis = .vertical
        texts.spacing = 2
        addArrangedSubview(tile)
        addArrangedSubview(texts)
        spacing = Spacing.m
        alignment = .center
        isAccessibilityElement = true
        accessibilityTraits = .header
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    func show(symbol: String?, title text: String, subtitle detail: String?) {
        if let symbol { tile.show(symbol: symbol) } else { tile.showDone() }
        tile.isHidden = false
        title.text = text
        title.font = .appPreferredFont(forTextStyle: .headline)
        title.textColor = .label
        subtitle.text = detail
        subtitle.isHidden = detail?.isEmpty != false
        accessibilityLabel = [text, detail].compactMap { $0 }.joined(separator: ", ")
    }

    func showLapsed(_ question: String) {
        tile.isHidden = true
        title.text = String(localized: "\(question) · Not answered")
        title.font = .appPreferredFont(forTextStyle: .subheadline)
        title.textColor = .secondaryLabel
        subtitle.isHidden = true
        accessibilityLabel = title.text
    }
}
