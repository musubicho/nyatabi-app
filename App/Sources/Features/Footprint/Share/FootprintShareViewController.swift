import SwiftUI
import UIKit

final class FootprintShareViewController: UIViewController {
    private let model: FootprintShareModel

    init(model: FootprintShareModel) {
        self.model = model
        super.init(nibName: nil, bundle: nil)
        title = String(localized: "Share Footprint")
        navigationItem.largeTitleDisplayMode = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    static func present(_ source: FootprintShareModel.Source, from presenter: UIViewController) {
        present(FootprintShareModel(source: source), from: presenter)
    }

    static func present(_ model: FootprintShareModel, from presenter: UIViewController) {
        presenter.present(UINavigationController(rootViewController: FootprintShareViewController(model: model)), animated: true)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pageBackground
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        let host = UIHostingController(rootView: FootprintShareView(model: model, onShare: { [weak self] in self?.share() },
                                                                   onUpgrade: { [weak self] in self?.upgrade() }))
        host.view.backgroundColor = .pageBackground
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        host.didMove(toParent: self)
    }

    private func share() {
        guard model.canShare, let data = model.image?.pngData() else { return }
        let file = FileManager.default.temporaryDirectory.appending(path: "\(Brand.name) \(String(localized: "Footprint")).png")
        guard (try? data.write(to: file, options: .atomic)) != nil else { return }
        let activity = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        activity.popoverPresentationController?.sourceView = view
        present(activity, animated: true)
    }

    private func upgrade() {
        present(PaywallViewController(context: .shareCard), animated: true)
    }
}
