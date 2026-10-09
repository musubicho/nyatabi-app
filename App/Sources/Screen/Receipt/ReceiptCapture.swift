import CoreLocation
import LedgerPersistence
import PhotosUI
import UIKit
import UniformTypeIdentifiers

enum ReceiptSource { case camera, library }

extension LedgerViewController: UIImagePickerControllerDelegate, UINavigationControllerDelegate, PHPickerViewControllerDelegate {
    func scanReceipt(source: ReceiptSource) {
        if source == .camera, UIImagePickerController.isSourceTypeAvailable(.camera) {
            receiptCaptureLocation = ReceiptCaptureLocation()
            receiptCaptureLocation?.start()
            let picker = UIImagePickerController()
            picker.sourceType = .camera
            picker.delegate = self
            present(picker, animated: true)
        } else {
            var configuration = PHPickerConfiguration()
            configuration.filter = .images
            configuration.selectionLimit = ReceiptPage.limit
            configuration.selection = .ordered
            let picker = PHPickerViewController(configuration: configuration)
            picker.delegate = self
            present(picker, animated: true)
        }
    }

    func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
        let capturedAt = (info[.mediaMetadata] as? [String: Any]).flatMap(ReceiptPhotoMetadata.captureDate)
        let location = capturedAt.flatMap { receiptCaptureLocation?.location(at: $0) }
        receiptCaptureLocation?.stop()
        receiptCaptureLocation = nil
        guard let image = info[.originalImage] as? UIImage else { return picker.dismiss(animated: true) }
        let original = (info[.imageURL] as? URL).flatMap { try? Data(contentsOf: $0) }
        picker.dismiss(animated: true) { [weak self] in
            self?.sendReceipt([(image, original)], location: location, capturedAt: capturedAt ?? Date())
        }
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
        receiptCaptureLocation?.stop()
        receiptCaptureLocation = nil
        picker.dismiss(animated: true)
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        let providers = results.map(\.itemProvider)
        guard !providers.isEmpty else { return picker.dismiss(animated: true) }
        picker.dismiss(animated: true) { [weak self] in self?.loadReceipt(from: providers) }
    }

    private func loadReceipt(from providers: [NSItemProvider]) {
        Task { @MainActor in
            do {
                var pages: [(image: UIImage, original: Data?)] = []
                for provider in providers {
                    guard let data = try await Self.photoData(provider), let image = UIImage(data: data) else {
                        return receiptFailure(String(localized: "Couldn't read the selected photo"))
                    }
                    pages.append((image, data))
                }
                sendReceipt(pages)
            } catch { receiptFailure(NetworkFailure.message(error)) }
        }
    }

    private static func photoData(_ provider: NSItemProvider) async throws -> Data? {
        try await withCheckedThrowingContinuation { continuation in
            provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, error in
                if let error, data == nil { continuation.resume(throwing: error) } else { continuation.resume(returning: data) }
            }
        }
    }

    private func sendReceipt(_ pages: [(image: UIImage, original: Data?)], location: CLLocation? = nil, capturedAt: Date = Date()) {
        do {
            let receipt = try AppServices.store.saveReceipt(ledgerId: ledger.id, pages: Self.receiptPages(pages, location: location, capturedAt: capturedAt))
            openReceipt(receipt.id, recognize: Self.readsNewReceipts)
        } catch {
            let alert = UIAlertController(title: String(localized: "Couldn't save the receipt"), message: NetworkFailure.message(error), preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: String(localized: "Try Saving Again"), style: .default) { [weak self] _ in self?.sendReceipt(pages, location: location, capturedAt: capturedAt) })
            alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
            present(alert, animated: true)
        }
    }

    private func receiptFailure(_ message: String) {
        let alert = UIAlertController(title: String(localized: "Couldn't load photos"), message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .cancel))
        present(alert, animated: true)
    }

    static var readsNewReceipts: Bool { AISource.needsSignIn || AISource.unavailableReason == nil }

    static func receiptPages(_ pages: [(image: UIImage, original: Data?)], location: CLLocation? = nil, capturedAt: Date = Date()) throws -> [ReceiptPage] {
        try pages.map { page in
            guard let jpeg = receiptJPEG(page.image), let source = page.original ?? page.image.jpegData(compressionQuality: 1) else { throw AgentStoreError.invalidMessage }
            return ReceiptPage(original: source, image: ReceiptPhotoMetadata.adding(location, to: jpeg, capturedAt: capturedAt))
        }
    }

    static func receiptJPEG(_ image: UIImage) -> Data? {
        let longest = max(image.size.width, image.size.height)
        let scale = min(1, 1600 / max(longest, 1))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }.jpegData(compressionQuality: 0.75)
    }
}

enum ReceiptPages {
    static func image(_ pages: [Data]) -> UIImage? {
        let images = pages.compactMap(UIImage.init(data:))
        guard let first = images.first else { return nil }
        guard images.count > 1 else { return first }
        let width = first.size.width
        let heights = images.map { $0.size.height * width / max($0.size.width, 1) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = first.scale
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: heights.reduce(0, +)), format: format).image { _ in
            var y: CGFloat = 0
            for (image, height) in zip(images, heights) {
                image.draw(in: CGRect(x: 0, y: y, width: width, height: height))
                y += height
            }
        }
    }
}
