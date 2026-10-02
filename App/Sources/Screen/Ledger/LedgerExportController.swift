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

    func start(from presenter: UIViewController, ledger: Ledger, destination: Destination, finished: @escaping () -> Void) {
        self.presenter = presenter
        self.finished = finished
        let progress = UIAlertController(title: "正在生成表格", message: "消费明细、分摊与结算会保存成 Excel 表格。", preferredStyle: .alert)
        progress.addAction(UIAlertAction(title: "取消", style: .cancel) { [weak self] _ in self?.worker?.cancel() })
        presenter.present(progress, animated: true)
        let store = AppServices.store
        let worker = Task.detached(priority: .userInitiated) {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("MusubichoExports", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            // Remove only stale files owned by this exporter, e.g. after process termination.
            for old in (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.creationDateKey])) ?? [] {
                if let created = try? old.resourceValues(forKeys: [.creationDateKey]).creationDate, created < Date().addingTimeInterval(-86400) { try? FileManager.default.removeItem(at: old) }
            }
            let directory = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            do {
                let safe = String(ledger.name.prefix(60)).components(separatedBy: CharacterSet(charactersIn: "/\\:?\"<>|\n\r")).joined(separator: "_")
                let url = directory.appendingPathComponent("\(safe.isEmpty ? "账本" : safe)-分账报告.xlsx")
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
                guard presenter.viewIfLoaded?.window != nil else { cleanup();return }
                switch destination {
                case .share:
                    let activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
                    activity.popoverPresentationController?.sourceView = presenter.view
                    activity.popoverPresentationController?.sourceRect = CGRect(x: presenter.view.bounds.midX,y: presenter.view.safeAreaInsets.top,width: 1,height: 1)
                    activity.completionWithItemsHandler = { [weak self] _,completed,_,error in
                        Task { @MainActor in
                            if let error { self?.showError(error) }
                            else { Toast.show(completed ? "已导出" : "已取消导出") }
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
                if error is CancellationError { Toast.show("已取消导出") } else { showError(error) }
                cleanup()
            }
        }
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        Toast.show(urls.isEmpty ? "已取消导出" : "已保存表格")
        cleanup()
    }
    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { Toast.show("已取消导出");cleanup() }
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) { cleanup() }
    private func cleanup() {
        if let directory { try? FileManager.default.removeItem(at: directory) }
        directory = nil
        let callback = finished;finished = nil;callback?()
    }
    private func showError(_ error: Error) {
        let alert = UIAlertController(title:"没能导出",message:error.localizedDescription,preferredStyle:.alert)
        alert.addAction(UIAlertAction(title:"好",style:.default))
        presenter?.present(alert,animated:true)
    }
}
