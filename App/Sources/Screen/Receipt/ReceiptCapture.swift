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
            self?.sendReceipt(image, original: original, location: location, capturedAt: capturedAt ?? Date())
        }
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
        receiptCaptureLocation?.stop()
        receiptCaptureLocation = nil
        picker.dismiss(animated: true)
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        guard let provider = results.first?.itemProvider else { return picker.dismiss(animated: true) }
        picker.dismiss(animated: true) { [weak self] in self?.loadReceipt(from: provider) }
    }

    private func loadReceipt(from provider: NSItemProvider) {
        provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { [weak self] data, error in
            Task { @MainActor in
                guard let data, let image = UIImage(data: data) else {
                    self?.receiptFailure(error?.localizedDescription ?? String(localized: "Couldn't read the selected photo"))
                    return
                }
                self?.sendReceipt(image, original: data)
            }
        }
    }

    private func sendReceipt(_ image: UIImage, original: Data? = nil, location: CLLocation? = nil, capturedAt: Date = Date()) {
        do {
            guard let jpeg = Self.receiptJPEG(image), let source = original ?? image.jpegData(compressionQuality: 1) else { throw AgentStoreError.invalidMessage }
            let data = ReceiptPhotoMetadata.adding(location, to: jpeg, capturedAt: capturedAt)
            let receipt = try AppServices.store.saveReceipt(ledgerId: ledger.id, original: source, image: data)
            openReceipt(receipt.id, recognize: AISource.needsSignIn || AISource.unavailableReason == nil)
        } catch {
            let alert = UIAlertController(title: String(localized: "Couldn't save the receipt"), message: error.localizedDescription, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: String(localized: "Try Saving Again"), style: .default) { [weak self] _ in self?.sendReceipt(image, original: original, location: location, capturedAt: capturedAt) })
            alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
            present(alert, animated: true)
        }
    }

    private func receiptFailure(_ message: String) {
        let alert = UIAlertController(title: String(localized: "Couldn't load photos"), message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .cancel))
        present(alert, animated: true)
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
