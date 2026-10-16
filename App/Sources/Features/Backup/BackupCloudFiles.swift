import AppDiagnostics
import Foundation
import LedgerPersistence

// All coordinated file access runs off the main actor; transfer polling stays outside coordination.
enum BackupCloudFiles {
    static func coordinated<T>(_ url: URL, deleting: Bool = false, body: (URL) throws -> T) throws -> T {
        var coordinationError: NSError?
        var result: Result<T, Error>?
        let coordinator = NSFileCoordinator()
        if deleting {
            coordinator.coordinate(writingItemAt: url, options: .forDeleting, error: &coordinationError) { coordinatedURL in result = Result { try body(coordinatedURL) } }
        } else {
            coordinator.coordinate(readingItemAt: url, options: .withoutChanges, error: &coordinationError) { coordinatedURL in result = Result { try body(coordinatedURL) } }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw BackupError.invalid(.coordination) }
        return try result.get()
    }

    static func uploaded(_ package: URL, manifest: BackupManifest) throws -> Bool {
        for path in ["manifest.json"] + manifest.files.map(\.path) {
            let info = try package.appendingPathComponent(path).resourceValues(forKeys: [.ubiquitousItemIsUploadedKey, .ubiquitousItemUploadingErrorKey])
            if let error = info.ubiquitousItemUploadingError { throw error }
            if info.ubiquitousItemIsUploaded != true { return false }
        }
        return true
    }

    static func download(_ url: URL) async throws {
        try await NetworkDiagnostics.measure("icloud.download") {
            try FileManager.default.startDownloadingUbiquitousItem(at: url)
            for _ in 0..<120 {
                try Task.checkCancellation()
                let info = try url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey, .ubiquitousItemDownloadingErrorKey])
                if let error = info.ubiquitousItemDownloadingError { throw error }
                if info.ubiquitousItemDownloadingStatus == .current { return }
                try await Task.sleep(for: .seconds(1))
            }
            throw BackupCloudError.waiting
        }
    }
}

// Codes reach exported diagnostics; never renumber.
enum BackupCloudError: LocalizedError, CustomNSError {
    case unavailable, proRequired, waiting, accountChanged, iCloudChanged, signedOut, noContainer
    static var errorDomain: String { "Nyatabi.BackupCloudError" }
    var errorCode: Int {
        switch self {
        case .unavailable: 1
        case .proRequired: 2
        case .waiting: 3
        case .accountChanged: 4
        case .iCloudChanged: 5
        case .signedOut: 6
        case .noContainer: 7
        }
    }
    var errorDescription: String? {
        switch self {
        case .unavailable, .signedOut, .noContainer: String(localized: "iCloud Drive is unavailable. Sign in to iCloud and enable iCloud Drive in Settings.")
        case .proRequired: String(localized: "An active Nyatabi Pro subscription is required to create or restore backups.")
        case .waiting: String(localized: "Waiting for iCloud. Check your connection and iCloud storage, then try again.")
        case .accountChanged, .iCloudChanged: String(localized: "Your account changed. The operation stopped. Enable automatic backups again if you want to use this iCloud account.")
        }
    }
}
