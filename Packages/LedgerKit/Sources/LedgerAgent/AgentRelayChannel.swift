import AgentClient
import CryptoKit
import Foundation
import LedgerDomain
import LedgerPersistence
import LedgerSync

public actor AgentRelayChannel: ModelRelayChannel {
    private struct Held {
        var epoch: Int
        var count: Int
        var head: String
    }

    private struct Photo {
        var mimeType: String
        var data: Data
    }

    private enum Opening {
        case refused(Int, Data)
        case streaming
    }

    static let maxFrameBytes = 8 * 1024 * 1024

    private let engine: SyncEngine
    private let client: RelayClient
    private let firstFrameTimeout: Duration
    private var held: [String: Held] = [:]
    private var uploaded: Set<String> = []

    public init(engine: SyncEngine, client: RelayClient, firstFrameTimeout: Duration = .seconds(15)) {
        self.engine = engine
        self.client = client
        self.firstFrameTimeout = firstFrameTimeout
    }

    public func open(_ body: Data) async throws -> ModelRelayResponse {
        guard var request = try JSONSerialization.jsonObject(with: body) as? [String: Any], let conversation = request["conversationId"] as? String,
              let context = request["context"] as? [String: Any], let original = context["messages"] as? [[String: Any]] else {
            throw URLError(.badURL)
        }
        let turn = request["kind"] as? String == "turn"
        var photos: [String: Photo] = [:]
        let messages = try original.map { try Self.reference($0, into: &photos) }
        let chain = try Self.chain(messages)
        try await upload(photos)
        var whole = !turn
        var reuploaded: Set<String> = []
        while true {
            let epoch = try await transport { try await self.engine.agentConnection() }
            let base = whole ? nil : held[conversation].flatMap { held in
                held.epoch == epoch && held.count >= 1 && held.count <= messages.count && chain[held.count] == held.head ? held : nil
            }
            let appended = Array(messages[(base?.count ?? 0)...])
            request["context"] = ["messages": appended]
            let streamId = UUID().uuidString.lowercased()
            var frame: [String: Any] = ["type": "agent.model", "streamId": streamId, "head": chain[messages.count], "request": request]
            if let base { frame["base"] = ["count": base.count, "digest": base.head] }
            if turn { held[conversation] = Held(epoch: epoch, count: messages.count, head: chain[messages.count]) }
            let (status, response) = try await send(frame, streamId: streamId, delta: base != nil, messages: messages.count - (base?.count ?? 0))
            guard let status else { return ModelRelayResponse(status: 200, chunks: response) }
            if turn { held[conversation] = nil }
            let body = try await Self.collect(response)
            let refusal = try? JSONDecoder().decode(RelayErrorEnvelope.self, from: body).error
            if refusal?.code == "AGENT_CONTEXT_MISS", base != nil {
                whole = true
                continue
            }
            if refusal?.code == "AGENT_BLOB_MISSING", let sha = refusal?.details?.sha256, let photo = photos[sha], reuploaded.insert(sha).inserted {
                try await put(sha, photo)
                continue
            }
            // Codes the channel recovers from stay inside it; every other refusal goes to the request-level interceptor.
            if let refusal = ServerRefusal(status: status, body: body) { client.report(refusal) }
            return ModelRelayResponse(status: status, chunks: AsyncThrowingStream { $0.yield(body); $0.finish() })
        }
    }

    private func send(_ frame: [String: Any], streamId: String, delta: Bool, messages: Int) async throws -> (Int?, AsyncThrowingStream<Data, Error>) {
        let text = String(decoding: try JSONSerialization.data(withJSONObject: frame), as: UTF8.self)
        guard text.utf8.count <= Self.maxFrameBytes else { throw URLError(.dataLengthExceedsMaximum) }
        let engine = engine
        let frames = await engine.agentFrames(streamId)
        do {
            try await engine.sendAgent(.agentModel(streamId: streamId, delta: delta, messages: messages, text: text))
        } catch {
            await engine.endAgentStream(streamId)
            throw Self.mapped(error)
        }
        let (output, sink) = AsyncThrowingStream<Data, Error>.makeStream()
        let refused = Refusal()
        let opening = Opened()
        let forward = Task {
            do {
                for try await message in frames {
                    switch message {
                    case let .agentError(_, status, body):
                        refused.set(status)
                        sink.yield(body)
                        sink.finish()
                        opening.resolve(nil)
                        return
                    case let .agentEvent(_, event, kind):
                        opening.resolve(nil)
                        sink.yield(Data("data: ".utf8) + event + Data("\n\n".utf8))
                        if kind == "done" || kind == "error" {
                            sink.finish()
                            return
                        }
                    default:
                        continue
                    }
                }
                throw URLError(.networkConnectionLost)
            } catch {
                if !opening.resolve(Self.mapped(error)) { sink.finish(throwing: Self.mapped(error)) }
            }
        }
        let stop: @Sendable () -> Void = {
            forward.cancel()
            Task { await engine.endAgentStream(streamId) }
        }
        sink.onTermination = { termination in
            if case .cancelled = termination { stop() }
        }
        // The relay answers every request with a first frame before it calls the model, so silence means the server is not handling it.
        let deadline = Task { [firstFrameTimeout] in
            try await Task.sleep(for: firstFrameTimeout)
            opening.resolve(URLError(.timedOut))
        }
        defer { deadline.cancel() }
        do {
            try await withTaskCancellationHandler { try await opening.wait() } onCancel: { stop() }
        } catch {
            stop()
            throw error
        }
        return (refused.status, output)
    }

    private func upload(_ photos: [String: Photo]) async throws {
        let pending = photos.keys.filter { !uploaded.contains($0) }.sorted()
        guard !pending.isEmpty else { return }
        let missing = try await transport { try await self.client.missingChatBlobs(pending) }
        for sha in missing.sorted() { if let photo = photos[sha] { try await put(sha, photo) } }
        uploaded.formUnion(pending)
    }

    private func put(_ sha: String, _ photo: Photo) async throws {
        try await transport { try await self.client.putChatBlob(sha256: sha, mimeType: photo.mimeType, data: photo.data) }
        uploaded.insert(sha)
    }

    private static func reference(_ message: [String: Any], into photos: inout [String: Photo]) throws -> [String: Any] {
        guard let content = message["content"] as? [Any] else { return message }
        var copy = message
        copy["content"] = try content.map { item -> Any in
            guard var block = item as? [String: Any], block["type"] as? String == "image", let base64 = block["data"] as? String else { return item }
            guard let data = Data(base64Encoded: base64) else { throw URLError(.cannotDecodeContentData) }
            let sha = hex(SHA256.hash(data: data))
            photos[sha] = Photo(mimeType: block["mimeType"] as? String ?? "image/jpeg", data: data)
            block["data"] = nil
            block["sha256"] = sha
            return block
        }
        return copy
    }

    private static func chain(_ messages: [[String: Any]]) throws -> [String] {
        var link = hex(SHA256.hash(data: Data()))
        var chain = [link]
        for message in messages {
            link = hex(SHA256.hash(data: Data(link.utf8) + (try canonical(message))))
            chain.append(link)
        }
        return chain
    }

    private static func canonical(_ value: Any) throws -> Data {
        try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes])
    }

    private static func hex(_ digest: SHA256.Digest) -> String { digest.map { String(format: "%02x", $0) }.joined() }

    private static func collect(_ chunks: AsyncThrowingStream<Data, Error>) async throws -> Data {
        var data = Data()
        for try await chunk in chunks { data.append(chunk) }
        return data
    }

    private func transport<T>(_ body: () async throws -> T) async throws -> T {
        do { return try await body() } catch { throw Self.mapped(error) }
    }

    // The harness reads transport failures from the URLError text the runtime builds, so relay errors must arrive as URLError as they did over HTTP.
    private static func mapped(_ error: Error) -> Error {
        switch error {
        case RelayError.offline: URLError(.notConnectedToInternet)
        case let RelayError.network(code): URLError(URLError.Code(rawValue: code))
        default: error
        }
    }
}

private final class Opened: @unchecked Sendable {
    private let lock = NSLock()
    private var outcome: Result<Void, Error>?
    private var waiter: CheckedContinuation<Void, Error>?

    @discardableResult
    func resolve(_ error: Error?) -> Bool {
        let waiting = lock.withLock { () -> CheckedContinuation<Void, Error>?? in
            guard outcome == nil else { return .none }
            outcome = error.map { .failure($0) } ?? .success(())
            defer { waiter = nil }
            return .some(waiter)
        }
        guard let waiting else { return false }
        if let error { waiting?.resume(throwing: error) } else { waiting?.resume() }
        return true
    }

    func wait() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let settled = lock.withLock { () -> Result<Void, Error>? in
                if outcome == nil { waiter = continuation }
                return outcome
            }
            if let settled { continuation.resume(with: settled) }
        }
    }
}

private final class Refusal: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Int?
    var status: Int? { lock.withLock { value } }
    func set(_ status: Int) { lock.withLock { value = status } }
}
