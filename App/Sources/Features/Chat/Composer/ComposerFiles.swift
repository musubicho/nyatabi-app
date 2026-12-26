import LedgerDomain
import LedgerPersistence
import UIKit
import UniformTypeIdentifiers

// The + menu's File: a CSV, TSV or Excel table the assistant reads and can import as a ledger or a trip.
@MainActor
final class ComposerFilePicker: NSObject, UIDocumentPickerDelegate {
    static let actionIdentifier = UIAction.Identifier("composer.file")
    static let types: [UTType] = [.commaSeparatedText, .tabSeparatedText, UTType("org.openxmlformats.spreadsheetml.sheet")].compactMap { $0 }
    private weak var composer: ChatComposerView?

    init(composer: ChatComposerView) {
        self.composer = composer
    }

    var action: UIAction {
        let full = (composer?.attachmentCount ?? 0) >= (composer?.attachmentLimit ?? 0) || (composer?.agentFiles.count ?? 0) >= AgentFile.countLimit
        return UIAction(title: String(localized: "File"), musubi: "tablecells", identifier: Self.actionIdentifier,
                        attributes: full ? .disabled : []) { [weak self] _ in self?.pick() }
    }

    private func pick() {
        guard let presenter = composer?.presenter else { return }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: Self.types, asCopy: true)
        picker.delegate = self
        picker.allowsMultipleSelection = false
        presenter.present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first, let composer else { return }
        do {
            let file = try Self.file(at: url)
            _ = composer.addAttachment(ComposerAttachment(content: .file(file)))
        } catch {
            Toast.show(NetworkFailure.message(error), style: .failure)
        }
    }

    // Read and checked now, so a file the assistant can't read is refused here rather than when the message is sent.
    nonisolated static func file(at url: URL) throws -> AgentFile {
        let name = url.lastPathComponent
        let kind = TableFileKind(filename: name) ?? (UTType(filenameExtension: url.pathExtension)?.conforms(to: .tabSeparatedText) == true ? .tsv : nil)
        guard let kind else { throw MessageFileError.unsupported }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size <= AgentFile.byteLimit else { throw MessageFileError.tooLarge }
        let file = AgentFile(name: name, kind: kind, data: try Data(contentsOf: url))
        try file.validate()
        return file
    }
}
