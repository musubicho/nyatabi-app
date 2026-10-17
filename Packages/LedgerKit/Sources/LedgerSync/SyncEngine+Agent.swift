import Foundation

extension SyncEngine {
    package func agentConnection() async throws -> Int {
        if client.compatibility.requiresUpgrade { throw RelayError.upgradeRequired }
        if connection == .upgradeRequired { throw RelayError.upgradeRequired }
        if connection == .identityLost { throw RelayError.identityLost }
        if connection == .handshaking || connection == .online { return epoch }
        guard running || !started else { throw RelayError.offline }
        let attempt = connection == .disconnected ? epoch + 1 : epoch
        if connection == .disconnected { wake() }
        return try await waitFor(progress: { epoch }) { () throws -> Int? in
            switch connection {
            case .handshaking, .online: return epoch
            case .identityLost: throw RelayError.identityLost
            case .upgradeRequired: throw RelayError.upgradeRequired
            case .disconnected where epoch >= attempt: throw RelayError.offline
            default: return nil
            }
        }
    }

    package func agentFrames(_ streamId: String) -> AsyncThrowingStream<SyncInbound, Error> {
        let (frames, continuation) = AsyncThrowingStream<SyncInbound, Error>.makeStream()
        agentStreams[streamId] = continuation
        return frames
    }

    // Agent frames skip the sync cooldown: the server does not rate-limit them, and a reply must not stall behind sync traffic.
    package func sendAgent(_ message: SyncOutbound) async throws {
        if client.compatibility.requiresUpgrade { throw RelayError.upgradeRequired }
        guard let transport else { throw RelayError.offline }
        try await transport.send(message)
    }

    package func endAgentStream(_ streamId: String) async {
        guard let continuation = agentStreams.removeValue(forKey: streamId) else { return }
        continuation.finish()
        try? await sendAgent(.agentCancel(streamId: streamId))
    }

    func routeAgent(_ message: SyncInbound) {
        switch message {
        case let .agentEvent(streamId, _, kind):
            agentStreams[streamId]?.yield(message)
            if kind == "done" || kind == "error" { agentStreams.removeValue(forKey: streamId)?.finish() }
        case let .agentError(streamId, _, _):
            agentStreams[streamId]?.yield(message)
            agentStreams.removeValue(forKey: streamId)?.finish()
        default:
            break
        }
    }

    func dropAgentStreams() {
        let streams = agentStreams
        agentStreams = [:]
        streams.values.forEach { $0.finish(throwing: URLError(.networkConnectionLost)) }
    }
}
