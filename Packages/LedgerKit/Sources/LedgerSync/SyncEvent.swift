import Foundation
import LedgerDomain

public enum SyncEvent: Hashable, Sendable {
    case seq(ledgerId: EntityID, seq: Int64)
    case removed(ledgerId: EntityID)
    case chat(seq: Int64)
    case transfer(ChatTransfer)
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
        struct Payload: Decodable { var ledgerId: EntityID?; var seq: Int64?; var id: String?; var deviceId: EntityID? }
        guard let payload = try? JSONDecoder().decode(Payload.self, from: Data(line.dropFirst(5).trimmingCharacters(in: .whitespaces).utf8)) else { return nil }
        switch name {
        case "seq": return payload.ledgerId.flatMap { ledgerId in payload.seq.map { .seq(ledgerId: ledgerId, seq: $0) } }
        case "removed": return payload.ledgerId.map { .removed(ledgerId: $0) }
        case "chat": return payload.seq.map { .chat(seq: $0) }
        case "transfer": return payload.id.flatMap { id in payload.deviceId.map { .transfer(ChatTransfer(id: id, deviceId: $0)) } }
        default: return nil
        }
    }
}

extension RelayClient {
    public func events() -> AsyncThrowingStream<SyncEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let request = try await eventsRequest()
                    let (bytes, response) = try await session.bytes(for: request)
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
                    continuation.finish()
                } catch is URLError {
                    continuation.finish(throwing: RelayError.offline)
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
