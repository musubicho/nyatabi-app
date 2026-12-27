import LedgerAgent
import LedgerDomain
import LedgerPersistence
import LedgerSync
import SwiftUI
import UIKit

final class SettingsButtonCell: UICollectionViewListCell {
    let button = UIButton(configuration: .plain())
    private var handler: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        button.contentHorizontalAlignment = .leading
        button.addAction(UIAction { [weak self] _ in self?.handler?() }, for: .primaryActionTriggered)
        button.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(button)
        let margins = contentView.layoutMarginsGuide
        NSLayoutConstraint.activate([
            button.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            button.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            button.topAnchor.constraint(equalTo: contentView.topAnchor),
            button.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func configure(_ title: String, color: UIColor = .tintColor, identifier: String? = nil, enabled: Bool = true, busy: Bool = false,
                   action: @escaping () -> Void) {
        var configuration = UIButton.Configuration.plain()
        configuration.title = title
        configuration.baseForegroundColor = color
        configuration.contentInsets = .zero
        configuration.showsActivityIndicator = busy
        configuration.imagePlacement = .trailing
        configuration.imagePadding = Spacing.s
        button.configuration = configuration
        button.isEnabled = enabled
        button.accessibilityIdentifier = identifier
        handler = action
    }
}

final class SettingsTextFieldCell: UICollectionViewListCell, UITextFieldDelegate {
    let field = UITextField()
    var onChange: ((String) -> Void)?
    var onReturn: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        field.font = .appPreferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.returnKeyType = .done
        field.delegate = self
        field.addAction(UIAction { [weak self] _ in self?.onChange?(self?.field.text ?? "") }, for: .editingChanged)
        field.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(field)
        let margins = contentView.layoutMarginsGuide
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            field.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            field.topAnchor.constraint(equalTo: contentView.topAnchor),
            field.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            field.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        onReturn?()
        return false
    }
}

final class SettingsRateCell: UICollectionViewListCell, UITextFieldDelegate {
    private let prefix = UILabel()
    private let field = UITextField()
    private let suffix = UILabel()
    private let source = UILabel()
    private var rate: ExchangeRate?
    private var originalText = ""
    var onCommit: ((Decimal) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        prefix.font = .appPreferredFont(forTextStyle: .body)
        suffix.font = .appPreferredFont(forTextStyle: .body)
        suffix.textColor = .secondaryLabel
        source.font = .appPreferredFont(forTextStyle: .caption1)
        source.numberOfLines = 0
        for label in [prefix, suffix, source] { label.adjustsFontForContentSizeCategory = true }
        field.font = UIFont.monospacedDigitSystemFont(ofSize: UIFont.appPreferredFont(forTextStyle: .body).pointSize, weight: .regular)
        field.placeholder = String(localized: "Not set")
        field.keyboardType = .decimalPad
        field.textAlignment = .right
        field.delegate = self
        prefix.setContentHuggingPriority(.required, for: .horizontal)
        suffix.setContentHuggingPriority(.required, for: .horizontal)
        let line = UIStackView(arrangedSubviews: [prefix, field, suffix])
        line.spacing = Spacing.s
        let stack = UIStackView(arrangedSubviews: [line, source])
        stack.axis = .vertical
        stack.spacing = Spacing.xs
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        let margins = contentView.layoutMarginsGuide
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            stack.topAnchor.constraint(equalTo: margins.topAnchor),
            stack.bottomAnchor.constraint(equalTo: margins.bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func configure(currency: String, settlement: String, rate: ExchangeRate?, enabled: Bool) {
        self.rate = rate
        prefix.text = "1 \(currency) ="
        suffix.text = settlement
        field.isEnabled = enabled
        field.accessibilityLabel = String(localized: "\(currency) to \(settlement) exchange rate")
        if !field.isFirstResponder { field.text = Self.display(rate?.rate) }
        source.textColor = rate == nil ? .systemOrange : .secondaryLabel
        source.text = switch rate?.source {
        case nil: String(localized: "Rate missing. This currency isn't included in balances yet.")
        case .fetched: String(localized: "European Central Bank · \(rate?.asOf ?? "")")
        case .manual: String(localized: "Manual")
        }
    }

    func textFieldDidBeginEditing(_ textField: UITextField) {
        textField.text = rate?.rate.description ?? ""
        originalText = textField.text ?? ""
    }

    func textFieldDidEndEditing(_ textField: UITextField) {
        let text = textField.text ?? ""
        if text != originalText, let value = ExchangeRateFetcher.manualRate(text), value > 0 {
            onCommit?(value)
            textField.text = Self.display(value)
        } else {
            textField.text = Self.display(rate?.rate)
        }
    }

    private static func display(_ value: Decimal?) -> String {
        value?.formatted(.number.precision(.significantDigits(1...4)).grouping(.never)) ?? ""
    }
}

struct LedgerParticipantRow: View {
    var participant: Participant
    var status: String?

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.m) {
            AvatarView(name: participant.name, avatar: participant.avatar, size: 32, isGuest: participant.isGuest)
            VStack(alignment: .leading, spacing: 6) {
                Text(participant.name).frame(minHeight: 32)
                if let status {
                    Text(status).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            Spacer(minLength: 0)
        }
    }
}

struct LedgerMemoryChip: View {
    var memory: AgentMemory

    var body: some View {
        HStack(spacing: Spacing.s) {
            Text(memory.text)
                .font(.subheadline)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(Color.pageBackground, in: Capsule())
            Text(MemoryLabels.recorded(memory))
                .font(.caption).foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
    }
}

final class SettingsControlCell: UICollectionViewListCell {
    let title = UILabel()
    private weak var control: UIView?

    override init(frame: CGRect) {
        super.init(frame: frame)
        title.font = .appPreferredFont(forTextStyle: .body)
        title.adjustsFontForContentSizeCategory = true
        title.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(title)
        let margins = contentView.layoutMarginsGuide
        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            title.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            contentView.heightAnchor.constraint(greaterThanOrEqualToConstant: 52),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func setControl(_ view: UIView) {
        guard control !== view || view.superview !== contentView else { return }
        control?.removeFromSuperview()
        control = view
        view.translatesAutoresizingMaskIntoConstraints = false
        view.setContentCompressionResistancePriority(.required, for: .horizontal)
        contentView.addSubview(view)
        let margins = contentView.layoutMarginsGuide
        NSLayoutConstraint.activate([
            view.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            view.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            view.leadingAnchor.constraint(greaterThanOrEqualTo: title.trailingAnchor, constant: Spacing.s),
        ])
    }
}
