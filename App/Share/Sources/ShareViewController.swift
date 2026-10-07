import SwiftUI
import UIKit

final class ShareViewController: UIViewController {
    private let model = ShareModel()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pageBackground
        let host = UIHostingController(rootView: ShareView(model: model, onCancel: { [weak self] in self?.cancel() }, onSubmit: { [weak self] in self?.submit() }))
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
        let items = extensionContext?.inputItems.compactMap { $0 as? NSExtensionItem } ?? []
        Task { await model.load(items) }
    }

    private func cancel() {
        extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
    }

    private func submit() {
        do {
            let id = try model.save()
            openApp(ShareInbox.openURL(id))
            extensionContext?.completeRequest(returningItems: nil)
        } catch {
            model.failed = error.localizedDescription
        }
    }

    // Extensions have no supported way to open their app; the UIApplication found up the responder chain still opens it (iOS 26/27).
    private func openApp(_ url: URL) {
        var responder: UIResponder? = self
        while let current = responder {
            if let application = current as? UIApplication {
                application.open(url)
                return
            }
            responder = current.next
        }
    }
}
