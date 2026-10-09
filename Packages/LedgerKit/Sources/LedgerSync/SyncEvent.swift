import Foundation
import AppDiagnostics
import LedgerDomain

public enum SyncEvent: Hashable, Sendable {
    case seq(ledgerId: EntityID, seq: Int64)
    case removed(ledgerId: EntityID)
    case chat(seq: Int64)
    case transfer(ChatTransfer)
    case location(CompanionUpdate)
}

public struct CompanionFix: Hashable, Sendable, Codable {
    public var latitude: Double
    public var longitude: Double
    public var accuracy: Double
    public var at: Date
    public var live: Bool

    public init(latitude: Double, longitude: Double, accuracy: Double, at: Date, live: Bool = false) {
        self.latitude = latitude
        self.longitude = longitude
        self.accuracy = accuracy
        self.at = at
        self.live = live
    }
}

extension CompanionFix {
    init?(latitude: Double?, longitude: Double?, accuracy: Double?, at: String?, live: Bool?) {
        guard let latitude, let longitude, let at,
              let date = try? Date(at, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true)) else { return nil }
        self.init(latitude: latitude, longitude: longitude, accuracy: accuracy ?? 0, at: date, live: live ?? false)
    }

    public var wireTimestamp: String { at.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)) }
}

public struct CompanionUpdate: Hashable, Sendable {
    public let ledgerId: EntityID
    public let deviceId: EntityID
    public let fix: CompanionFix?

    public init(ledgerId: EntityID, deviceId: EntityID, fix: CompanionFix?) {
        self.ledgerId = ledgerId
        self.deviceId = deviceId
        self.fix = fix
    }
}

public struct ChatTransfer: Hashable, Sendable {
    public let id: String
    public let deviceId: EntityID

    public init(id: String, deviceId: EntityID) {
        self.id = id
        self.deviceId = deviceId
    }
}

struct SyncEventParser {
    private var event: String?

    mutating func feed(_ line: String) -> SyncEvent? {
        if line.hasPrefix("event:") {
            event = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
            return nil
        }
        guard line.hasPrefix("data:"), let name = event else { return nil }
        event = nil
        struct Payload: Decodable {
            var ledgerId: EntityID?; var seq: Int64?; var id: String?; var deviceId: EntityID?
            var latitude: Double?; var longitude: Double?; var accuracy: Double?; var at: String?; var live: Bool?
        }
        guard let payload = try? JSONDecoder().decode(Payload.self, from: Data(line.dropFirst(5).trimmingCharacters(in: .whitespaces).utf8)) else { return nil }
        switch name {
        case "seq": return payload.ledgerId.flatMap { ledgerId in payload.seq.map { .seq(ledgerId: ledgerId, seq: $0) } }
        case "removed": return payload.ledgerId.map { .removed(ledgerId: $0) }
        case "chat": return payload.seq.map { .chat(seq: $0) }
        case "transfer": return payload.id.flatMap { id in payload.deviceId.map { .transfer(ChatTransfer(id: id, deviceId: $0)) } }
        case "location":
            guard let ledgerId = payload.ledgerId, let deviceId = payload.deviceId else { return nil }
            let fix = CompanionFix(latitude: payload.latitude, longitude: payload.longitude, accuracy: payload.accuracy, at: payload.at, live: payload.live)
            return .location(CompanionUpdate(ledgerId: ledgerId, deviceId: deviceId, fix: fix))
        default: return nil
        }
    }
}

extension RelayClient {
    public func events() -> AsyncThrowingStream<SyncEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                var trace: NetworkDiagnostics.Request?
                do {
                    let request = try await eventsRequest()
                    let connection = NetworkDiagnostics.Request("sync.events", request: request)
                    trace = connection
                    await NetworkDiagnostics.shared.record(connection, phase: "started")
                    let (bytes, response) = try await session.bytes(for: request)
                    await NetworkDiagnostics.shared.record(connection, phase: "headers", response: response)
                    switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
                    case 200: break
                    case 401:
                        resetToken(ifStill: String(request.value(forHTTPHeaderField: "Authorization")?.dropFirst(7) ?? ""))
                        throw RelayError.unauthorized
                    case let status: throw RelayError.server(status)
                    }
                    var parser = SyncEventParser()
                    for try await line in bytes.lines {
                        if let event = parser.feed(line) { continuation.yield(event) }
                    }
                    await NetworkDiagnostics.shared.record(connection, phase: "completed")
                    continuation.finish()
                } catch let error as URLError {
                    if let trace { await NetworkDiagnostics.shared.record(trace, phase: "failed", error: error) }
                    if error.code == .cancelled { continuation.finish(); return }
                    continuation.finish(throwing: error.code == .notConnectedToInternet ? RelayError.offline : RelayError.network(error.code.rawValue))
                } catch {
                    if let trace { await NetworkDiagnostics.shared.record(trace, phase: "failed", error: error) }
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
