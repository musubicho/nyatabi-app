import UIKit

final class AISignInBar: UIView {
    var onSignIn: (() -> Void)?
    var onTurnOff: (() -> Void)?

    private let capsule = UIVisualEffectView(effect: nil)
    private let notice = ComposerNoticeView(inline: false)

    override init(frame: CGRect) {
        super.init(frame: frame)
        let glass = UIGlassEffect(style: .regular)
        glass.isInteractive = true
        capsule.effect = glass
        capsule.cornerConfiguration = .capsule(maximumRadius: 26)
        capsule.addInteraction(UIContextMenuInteraction(delegate: self))
        notice.onTap = { [weak self] in self?.onSignIn?() }
        addSubview(capsule)
        capsule.contentView.addSubview(notice)
        for view in [capsule, notice] { view.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            capsule.topAnchor.constraint(equalTo: topAnchor, constant: Spacing.s),
            capsule.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Spacing.l),
            capsule.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Spacing.l),
            capsule.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Spacing.s),
            capsule.heightAnchor.constraint(equalToConstant: ComposerNoticeView.height),
            notice.topAnchor.constraint(equalTo: capsule.contentView.topAnchor),
            notice.leadingAnchor.constraint(equalTo: capsule.contentView.leadingAnchor),
            notice.trailingAnchor.constraint(equalTo: capsule.contentView.trailingAnchor),
            notice.bottomAnchor.constraint(equalTo: capsule.contentView.bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func updateProperties() {
        super.updateProperties()
        notice.configure(text: AISource.signInNotice, action: String(localized: "Sign In"))
    }
}

extension AISignInBar: UIContextMenuInteractionDelegate {
    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        UIContextMenuConfiguration(actionProvider: { [weak self] _ in
            UIMenu(children: [
                UIAction(title: String(localized: "Sign In"), musubi: "person.fill") { _ in self?.onSignIn?() },
                UIAction(title: String(localized: "Turn Off AI"), musubi: "sparkles") { _ in self?.onTurnOff?() },
            ])
        })
    }
}

extension UIViewController {
    func confirmTurningOffAI() {
        let alert = UIAlertController(title: String(localized: "Turn Off AI?"),
                                      message: String(localized: "Recording with AI, receipt reading and chat are hidden. Manual entry isn't affected. You can turn AI back on in Settings."),
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: String(localized: "Turn Off"), style: .destructive) { _ in AIPreference.shared.isEnabled = false })
        present(alert, animated: true)
    }
}
