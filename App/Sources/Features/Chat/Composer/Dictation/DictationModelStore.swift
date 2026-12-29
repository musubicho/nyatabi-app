import CryptoKit
import Foundation
import zlib

// Downloaded TinyASR models in Application Support/Dictation, kept out of device backups.
@MainActor
final class DictationModelStore {
    typealias Fetch = @Sendable (URL, @escaping @Sendable (Double) -> Void) async throws -> URL

    static let shared = DictationModelStore(
        directory: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appending(path: "Dictation")
    )

    let directory: URL
    private let fetch: Fetch
    private(set) var changes = 0

    init(directory: URL, fetch: @escaping Fetch = DictationModelStore.urlSessionFetch) {
        self.directory = directory
        self.fetch = fetch
    }

    func location(of asset: DictationAsset) -> URL { directory.appending(path: asset.name) }

    func isInstalled(_ model: DictationAsset) -> Bool {
        FileManager.default.fileExists(atPath: location(of: model).path) && FileManager.default.fileExists(atPath: location(of: DictationModelCatalog.vad).path)
    }

    var installed: [(model: DictationAsset, bytes: Int64)] {
        DictationModelCatalog.models.compactMap { model in
            let values = try? location(of: model).resourceValues(forKeys: [.fileSizeKey])
            return values?.fileSize.map { (model, Int64($0)) }
        }
    }

    func delete(_ model: DictationAsset) {
        try? FileManager.default.removeItem(at: location(of: model))
        if installed.isEmpty { try? FileManager.default.removeItem(at: location(of: DictationModelCatalog.vad)) }
        changes += 1
    }

    // Progress runs 0…1 over the bytes still to fetch (the VAD comes along with the first model).
    func download(_ model: DictationAsset, progress: @escaping @MainActor (Double) -> Void) async throws {
        let pending = [DictationModelCatalog.vad, model].filter { !FileManager.default.fileExists(atPath: location(of: $0).path) }
        let total = Double(pending.reduce(0) { $0 + $1.bytes })
        var done = 0.0
        try prepareDirectory()
        for asset in pending {
            let before = done
            let share = Double(asset.bytes)
            let file = try await fetch(asset.url) { fraction in
                Task { @MainActor in progress(total > 0 ? (before + share * fraction) / total : 1) }
            }
            defer { try? FileManager.default.removeItem(at: file) }
            try Task.checkCancellation()
            try await Self.install(file, as: asset, at: location(of: asset))
            done += share
        }
        changes += 1
        progress(1)
    }

    private func prepareDirectory() throws {
        var url = directory
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        // Left by an unpack the app didn't live to finish.
        for leftover in (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? [] where leftover.pathExtension == "part" {
            try? FileManager.default.removeItem(at: leftover)
        }
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
    }

    // Checks the gzip against the catalog hash, unpacks it beside the target and renames it into place, so a partial
    // file never looks installed.
    nonisolated static func install(_ gzip: URL, as asset: DictationAsset, at target: URL) async throws {
        try await Task.detached(priority: .userInitiated) {
            guard try sha256(of: gzip) == asset.sha256 else { throw DictationError.modelDamaged }
            let partial = target.appendingPathExtension("part")
            try? FileManager.default.removeItem(at: partial)
            do {
                try gunzip(gzip, to: partial)
                try? FileManager.default.removeItem(at: target)
                try FileManager.default.moveItem(at: partial, to: target)
            } catch {
                try? FileManager.default.removeItem(at: partial)
                throw error
            }
        }.value
    }

    nonisolated static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    nonisolated static func gunzip(_ source: URL, to target: URL) throws {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        guard FileManager.default.createFile(atPath: target.path, contents: nil) else { throw DictationError.modelDamaged }
        let output = try FileHandle(forWritingTo: target)
        defer { try? output.close() }
        var stream = z_stream()
        // 16 + MAX_WBITS: expect a gzip header and trailer.
        guard inflateInit2_(&stream, 16 + MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { throw DictationError.modelDamaged }
        defer { inflateEnd(&stream) }
        var buffer = [UInt8](repeating: 0, count: 1 << 20)
        var status = Z_OK
        while status != Z_STREAM_END, let chunk = try input.read(upToCount: 1 << 20), !chunk.isEmpty {
            var bytes = [UInt8](chunk)
            try bytes.withUnsafeMutableBufferPointer { inBuffer in
                stream.next_in = inBuffer.baseAddress
                stream.avail_in = uInt(inBuffer.count)
                repeat {
                    let written = buffer.withUnsafeMutableBufferPointer { outBuffer -> Int in
                        stream.next_out = outBuffer.baseAddress
                        stream.avail_out = uInt(outBuffer.count)
                        status = inflate(&stream, Z_NO_FLUSH)
                        return outBuffer.count - Int(stream.avail_out)
                    }
                    guard status == Z_OK || status == Z_STREAM_END else { throw DictationError.modelDamaged }
                    if written > 0 { try output.write(contentsOf: buffer[0..<written]) }
                } while stream.avail_in > 0 && status != Z_STREAM_END
            }
        }
        guard status == Z_STREAM_END else { throw DictationError.modelDamaged }
    }

    nonisolated static let urlSessionFetch: Fetch = { url, progress in
        let observer = DownloadProgress(progress)
        let (file, response) = try await URLSession.shared.download(from: url, delegate: observer)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            try? FileManager.default.removeItem(at: file)
            throw DictationError.modelDownloadFailed
        }
        return file
    }
}

private final class DownloadProgress: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let report: @Sendable (Double) -> Void
    private var observation: NSKeyValueObservation?

    init(_ report: @escaping @Sendable (Double) -> Void) { self.report = report }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        observation = task.progress.observe(\.fractionCompleted) { [report] progress, _ in report(progress.fractionCompleted) }
    }
}
