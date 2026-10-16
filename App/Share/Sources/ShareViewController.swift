import AppDiagnostics
import SwiftUI
import UIKit

final class ShareViewController: UIViewController {
    private let model = ShareModel()
    private var autoClose: Task<Void, Never>?
    private var submitted = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.maximumContentSizeCategory = AppTypography.maximumCategory
        view.backgroundColor = .pageBackground
        let host = UIHostingController(rootView: ShareView(model: model, onCancel: { [weak self] in self?.cancel() }, onSubmit: { [weak self] in self?.submit() },
                                                           onUndo: { [weak self] in self?.undo() }, onDone: { [weak self] in self?.finish() })
            .dynamicTypeSize(...AppTypography.maximumSize))
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
        let items = extensionContext?.inputItems.compactMap { $0 as? NSExtensionItem } ?? []
        Task { await model.load(items) }
    }

    private func cancel() {
        autoClose?.cancel()
        extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
    }

    private func submit() {
        if case .pages(let pages) = model.content {
            do {
                guard let id = model.ledgerId else { throw ShareReceiptError.setup }
                let controller = try ShareReceiptController(pages: pages.map(\.data), note: model.note, context: ShareReceiptContext.read(id),
                                                            credentials: ShareCredentials.load()) { [weak self] in self?.finish() }
                present(UINavigationController(rootViewController: controller), animated: true)
            } catch {
                Task { await NetworkDiagnostics.shared.record(.init("share.receipt.open"), phase: "failed", error: error) }
                model.failed = error.localizedDescription
            }
            return
        }
        guard !submitted else { return }
        submitted = true
        do {
            let id = try model.save()
            if model.addsIdeaQuietly {
                withAnimation(.snappy) { model.saved = id }
                autoClose = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(2))
                    guard !Task.isCancelled else { return }
                    self?.finish()
                }
                return
            }
            openApp(ShareInbox.openURL(id))
            finish()
        } catch {
            Task { await NetworkDiagnostics.shared.record(.init("share.save"), phase: "failed", error: error) }
            submitted = false
            model.failed = error.localizedDescription
        }
    }

    private func undo() {
        autoClose?.cancel()
        guard let id = model.saved else { return }
        submitted = false
        model.discard(id)
        withAnimation(.snappy) { model.saved = nil }
    }

    private func finish() {
        autoClose?.cancel()
        extensionContext?.completeRequest(returningItems: nil)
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
