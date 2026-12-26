import AppDiagnostics
import LedgerDomain
import LedgerPersistence
import UIKit

@MainActor
final class LedgerExportController: NSObject, UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate {
    enum Destination { case share, files }
    private weak var presenter: UIViewController?
    private var worker: Task<URL, Error>?
    private var directory: URL?
    private var finished: (() -> Void)?

    // Export is Pro, so it asks to sign in, then shows the paywall; Local AI mode skips both. start runs once allowed.
    static func requireAccess(from presenter: UIViewController, then start: @escaping @MainActor () -> Void) {
        guard AISource.current != .local else { return start() }
        guard AccountModel.shared.isSignedIn else {
            let alert = UIAlertController(title: String(localized: "Export is a Nyatabi Pro feature"), message: String(localized: "Sign in to Nyatabi and subscribe to Pro to export Excel spreadsheets."), preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
            alert.addAction(UIAlertAction(title: String(localized: "Sign In"), style: .default) { [weak presenter] _ in
                guard let presenter else { return }
                if let navigation = presenter.navigationController {
                    navigation.pushViewController(AgentSettingsViewController(), animated: true)
                } else {
                    presenter.present(UINavigationController(rootViewController: AgentSettingsViewController()), animated: true)
                }
            })
            return presenter.present(alert, animated: true)
        }
        Task {
            await BillingModel.shared.refresh()
            if BillingModel.shared.isPro { start() } else { presenter.present(PaywallViewController(context: .export, onFinish: { start() }), animated: true) }
        }
    }

    // created runs once the spreadsheet exists, before it is shared or saved; finished runs however the export ends.
    func start(from presenter: UIViewController, ledger: Ledger, destination: Destination, created: (@MainActor () -> Void)? = nil, finished: @escaping () -> Void) {
        if LedgerAccess.shared.isLocked(ledger.id) {
            Task { [self] in
                guard await LedgerAccess.shared.require([ledger.id]) else { return finished() }
                start(from: presenter, ledger: ledger, destination: destination, created: created, finished: finished)
            }
            return
        }
        self.presenter = presenter
        self.finished = finished
        let progress = UIAlertController(title: String(localized: "Creating spreadsheet"), message: String(localized: "Expenses, splits, and settlements are saved as an Excel spreadsheet."), preferredStyle: .alert)
        progress.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel) { [weak self] _ in self?.worker?.cancel() })
        presenter.present(progress, animated: true)
        let store = AppServices.store
        let worker = Task.detached(priority: .userInitiated) {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("NyatabiExports", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            // Remove only stale files owned by this exporter, e.g. after process termination.
            for old in (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.creationDateKey])) ?? [] {
                if let created = try? old.resourceValues(forKeys: [.creationDateKey]).creationDate, created < Date().addingTimeInterval(-86400) { try? FileManager.default.removeItem(at: old) }
            }
            let directory = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            do {
                let safe = String(ledger.name.prefix(60)).components(separatedBy: CharacterSet(charactersIn: "/\\:?\"<>|\n\r")).joined(separator: "_")
                let url = directory.appendingPathComponent(String(localized: "\(safe.isEmpty ? String(localized: "Ledger") : safe) Settlement Report") + ".xlsx")
                try store.exportXLSX(ledgerId: ledger.id, to: url)
                try Task.checkCancellation()
                return url
            } catch {
                try? FileManager.default.removeItem(at: directory)
                throw error
            }
        }
        self.worker = worker
        Task { [self] in
            let result = await worker.result
            self.worker = nil
            if progress.presentingViewController != nil {
                await withCheckedContinuation { continuation in progress.dismiss(animated: true) { continuation.resume() } }
            }
            switch result {
            case .success(let url):
                directory = url.deletingLastPathComponent()
                created?()
                guard presenter.viewIfLoaded?.window != nil else { cleanup();return }
                switch destination {
                case .share:
                    let activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
                    activity.popoverPresentationController?.sourceView = presenter.view
                    activity.popoverPresentationController?.sourceRect = CGRect(x: presenter.view.bounds.midX,y: presenter.view.safeAreaInsets.top,width: 1,height: 1)
                    activity.completionWithItemsHandler = { [weak self] _,completed,_,error in
                        Task { @MainActor in
                            if let error { self?.showError(error) }
                            else { Toast.show(completed ? String(localized: "Exported") : String(localized: "Export canceled")) }
                            self?.cleanup()
                        }
                    }
                    presenter.present(activity, animated: true)
                    activity.presentationController?.delegate = self
                case .files:
                    let picker = UIDocumentPickerViewController(forExporting: [url],asCopy:true)
                    picker.delegate = self
                    presenter.present(picker,animated:true)
                    picker.presentationController?.delegate = self
                }
            case .failure(let error):
                if error is CancellationError { Toast.show(String(localized: "Export canceled")) } else { showError(error) }
                cleanup()
            }
        }
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        Toast.show(urls.isEmpty ? String(localized: "Export canceled") : String(localized: "Spreadsheet saved"))
        cleanup()
    }
    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { Toast.show(String(localized: "Export canceled"));cleanup() }
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) { cleanup() }
    private func cleanup() {
        if let directory { try? FileManager.default.removeItem(at: directory) }
        directory = nil
        let callback = finished;finished = nil;callback?()
    }
    private func showError(_ error: Error) {
        Task { await NetworkDiagnostics.shared.record(.init("export.xlsx"), phase: "failed", error: error) }
        let alert = UIAlertController(title: String(localized: "Couldn't export"), message: NetworkFailure.message(error), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        presenter?.present(alert,animated:true)
    }
}
