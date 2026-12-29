import Foundation

// Only structured metadata enters this store; never pass payloads, headers or error descriptions.
public actor NetworkDiagnostics {
    public static let shared = NetworkDiagnostics(directory: storageRoot.appending(path: processName), maxBytes: 5 * 1024 * 1024 / 2)
    private static var processName: String {
        let id = Bundle.main.bundleIdentifier ?? ""
        return id.hasSuffix(".locationpush") ? "locationPush" : id.hasSuffix(".share") ? "share" : "app"
    }
    private static var storageRoot: URL {
        #if os(iOS)
        if let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.dev.innei.musubicho") {
            return group.appending(path: "Library/Application Support/NetworkDiagnostics")
        }
        #endif
        return URL.applicationSupportDirectory.appending(path: "NetworkDiagnostics")
    }
    private let directory: URL
    private let maxBytes: Int
    private let retention: TimeInterval
    private let now: @Sendable () -> Date
    private var lastPruned: Date?
    private var droppedRecords = 0
    private let exportDirectory = FileManager.default.temporaryDirectory.appending(path: "NyatabiDiagnostics/\(UUID().uuidString)")

    public init(directory: URL = URL.applicationSupportDirectory.appending(path: "NetworkDiagnostics"),
                maxBytes: Int = 5 * 1024 * 1024, retention: TimeInterval = 7 * 86400,
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.directory = directory
        self.maxBytes = maxBytes
        self.retention = retention
        self.now = now
    }

    @TaskLocal public static var operationID: String?

    public struct Request: Sendable {
        public let id = UUID().uuidString
        let started = Date()
        let operationID: String?
        let operation: String
        let host: String?
        let method: String?
        let route: String?

        public init(_ operation: StaticString, request: URLRequest? = nil, operationID: String? = NetworkDiagnostics.operationID) {
            self.operation = operation.description
            self.operationID = operationID.flatMap { value in
                value.count <= 40 && !value.isEmpty && (UUID(uuidString: value) != nil || value.utf8.allSatisfy { (48...57).contains($0) }) ? value : nil
            }
            host = request?.url?.host
            method = request?.httpMethod
            // Only known static route components survive; IDs, invite tokens and arbitrary URLs do not.
            route = request?.url?.pathComponents.filter { $0 != "/" }.map { Self.components.contains($0) ? $0 : ":id" }.joined(separator: "/")
        }

        private static let components: Set<String> = ["api", "auth", "sign-in", "sign-out", "apple", "email", "account", "devices", "bind", "unbind", "push", "ledgers", "actions", "restore", "members", "invites", "redeem", "billing", "status", "transactions", "storage", "images", "agent", "model", "config", "runs", "cancel", "handoff", "turns", "finish", "conversations", "messages", "sync", "events", "chat", "privacy", "ai", "consent", "memories", "memory", "context", "route", "usage", "summary", "geocode", "locations", "companions", "locate", "places", "city", "cursor", "oidc", "token", "userinfo", "device", "revocation", ".well-known", "openid-configuration", "webapi", "lobehub-model-config", "v1", "completions", "latest"]
    }

    private struct Entry: Codable {
        let at: Date
        let requestID: String
        let operationID: String?
        let operation: String
        let phase: String
        let host: String?
        let method: String?
        let route: String?
        let durationMS: Int
        let status: Int?
        let serverRequestID: String?
        let errorDomain: String?
        let errorCode: Int?
        var underlyingDomain: String?
        var underlyingCode: Int?
        var serverCode: String?
    }

    public func record(_ request: Request, phase: StaticString, response: URLResponse? = nil, error: Error? = nil) {
        let http = response as? HTTPURLResponse
        let ns = error.map { $0 as NSError }
        let underlying = ns?.userInfo[NSUnderlyingErrorKey] as? NSError
        let rawID = http?.value(forHTTPHeaderField: "x-railway-request-id") ?? http?.value(forHTTPHeaderField: "x-request-id")
        let serverID = rawID.flatMap { value in
            value.count <= 128 && value.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_".contains($0)) } ? value : nil
        }
        let entry = Entry(at: now(), requestID: request.id, operationID: request.operationID, operation: request.operation, phase: error is CancellationError || (error as? URLError)?.code == .cancelled ? "cancelled" : phase.description,
                          host: request.host, method: request.method, route: request.route,
                          durationMS: max(0, Int(Date().timeIntervalSince(request.started) * 1000)), status: http?.statusCode,
                          serverRequestID: serverID, errorDomain: ns.map { Self.domain($0.domain) }, errorCode: ns?.code,
                          underlyingDomain: underlying.map { Self.domain($0.domain) }, underlyingCode: underlying?.code,
                          serverCode: Self.serverCode(ns))
        do {
            try prepare()
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            var data = try encoder.encode(entry)
            data.append(10)
            let file = directory.appending(path: "current.jsonl")
            let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            if size + data.count > max(1, maxBytes / 2) {
                let previous = directory.appending(path: "previous.jsonl")
                if FileManager.default.fileExists(atPath: previous.path) { try FileManager.default.removeItem(at: previous) }
                if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.moveItem(at: file, to: previous) }
            }
            guard data.count <= max(1, maxBytes / 2) else { return }
            if !FileManager.default.fileExists(atPath: file.path) { try Data().write(to: file, options: .atomic) }
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: data)
        } catch { droppedRecords += 1 }
    }

    // The server's error code (LedgerPersistence ServerErrorCode.userInfoKey). Only a code-shaped value is kept, never free text.
    private static func serverCode(_ error: NSError?) -> String? {
        guard let code = error?.userInfo["NyatabiServerCode"] as? String, (1...48).contains(code.utf8.count),
              code.utf8.allSatisfy({ (65...90).contains($0) || (48...57).contains($0) || $0 == 95 }) else { return nil }
        return code
    }

    private static func domain(_ value: String) -> String {
        let known = [NSURLErrorDomain, NSCocoaErrorDomain, "MKErrorDomain", "CKErrorDomain", "SKErrorDomain", "LedgerSync.RelayError", "LedgerPersistence.BackupError", "GRDB.DatabaseError", "Nyatabi.BackupCloudError", "Nyatabi.ShareReceiptError", "Nyatabi.NearbyChannelError", "Nyatabi.ShareImportError", "Nyatabi.AccountError", "Nyatabi.DictationError", "LedgerSync.SyncFrameError", "LedgerSync.LobeHubError", "LedgerSync.SyncRejection", "LedgerSync.GroupSyncError", "AgentClient.PiRuntimeError", "AgentClient.AgentError", "AgentClient.CardSession", "LedgerPersistence.AgentStoreError", "LedgerDomain.ProposalError", "LedgerDomain.FootprintImport.Failure", "LedgerPersistence.LedgerExportError", "LedgerPersistence.ExpenseStoreError", "LedgerDomain.PlanError", NSPOSIXErrorDomain, NSOSStatusErrorDomain, "kNWErrorDomainPOSIX", "kNWErrorDomainDNS", "kNWErrorDomainTLS", "com.apple.AuthenticationServices.AuthorizationError", "com.apple.healthkit"]
        return known.contains(value) ? value : "ApplicationError"
    }

    private func prepare(force: Bool = false) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var url = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
        guard force || lastPruned.map({ now().timeIntervalSince($0) >= 3600 }) ?? true else { return }
        lastPruned = now()
        // Prune by entry timestamp: an active file can contain older entries too.
        for name in ["previous.jsonl", "current.jsonl"] {
            let file = directory.appending(path: name)
            guard let data = try? Data(contentsOf: file) else { continue }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let lines = data.split(separator: 10)
            let kept = lines.filter { line in
                guard let entry = try? decoder.decode(Entry.self, from: Data(line)) else { return false }
                return entry.at >= now().addingTimeInterval(-retention)
            }
            if kept.count != lines.count {
                var filtered = Data()
                for line in kept { filtered.append(contentsOf: line); filtered.append(10) }
                try filtered.write(to: file, options: .atomic)
            }
        }
    }

    public func count(since window: TimeInterval?) throws -> Int {
        try prepare(force: true)
        return entries(since: window).count
    }

    public func export(since window: TimeInterval? = nil) throws -> URL {
        try prepare(force: true)
        let folder = exportDirectory
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "diagnostics.txt")
        let info = Bundle.main.infoDictionary ?? [:]
        var data = Data("Nyatabi diagnostics\nApp: \(info["CFBundleShortVersionString"] ?? "unknown") (\(info["CFBundleVersion"] ?? "unknown"))\nOS: \(ProcessInfo.processInfo.operatingSystemVersionString)\nExported: \(now().ISO8601Format())\nSince: \(cutoff(window).ISO8601Format())\nRecords not written this session: \(droppedRecords)\n\nDescribe what happened, the approximate time and the steps to reproduce when sharing this file.\n\n".utf8)
        for line in entries(since: window) { data.append(contentsOf: line); data.append(10) }
        try data.write(to: file, options: .atomic)
        return file
    }

    private func cutoff(_ window: TimeInterval?) -> Date {
        now().addingTimeInterval(-min(window ?? retention, retention))
    }

    private func entries(since window: TimeInterval?) -> [Data.SubSequence] {
        let directories = directory.deletingLastPathComponent().standardizedFileURL.path == Self.storageRoot.standardizedFileURL.path
            ? ["app", "locationPush", "share"].map { Self.storageRoot.appending(path: $0) } : [directory]
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let start = cutoff(window)
        var lines: [Data.SubSequence] = []
        for folder in directories {
            for name in ["previous.jsonl", "current.jsonl"] {
                guard let content = try? Data(contentsOf: folder.appending(path: name)) else { continue }
                for line in content.split(separator: 10) {
                    guard let entry = try? decoder.decode(Entry.self, from: Data(line)), entry.at >= start else { continue }
                    lines.append(line)
                }
            }
        }
        return lines
    }

    public func clear() throws {
        let root = directory.deletingLastPathComponent().standardizedFileURL.path == Self.storageRoot.standardizedFileURL.path ? Self.storageRoot : directory
        if FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
        lastPruned = nil
        let exports = exportDirectory
        if FileManager.default.fileExists(atPath: exports.path) { try FileManager.default.removeItem(at: exports) }
    }

    public static func measure<Value>(_ operation: StaticString, isolation: isolated (any Actor)? = #isolation,
                                      _ work: () async throws -> Value) async rethrows -> Value {
        let trace = Request(operation)
        await shared.record(trace, phase: "started")
        do {
            let value = try await work()
            await shared.record(trace, phase: "completed")
            return value
        } catch {
            await shared.record(trace, phase: "failed", error: error)
            throw error
        }
    }

    public static func data(for request: URLRequest, session: URLSession, operation: StaticString,
                            delegate: (any URLSessionTaskDelegate)? = nil) async throws -> (Data, URLResponse) {
        let trace = Request(operation, request: request)
        await shared.record(trace, phase: "started")
        do {
            let result = try await session.data(for: request, delegate: delegate)
            await shared.record(trace, phase: "completed", response: result.1)
            return result
        } catch {
            await shared.record(trace, phase: "failed", error: error)
            throw error
        }
    }
}
