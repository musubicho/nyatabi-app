import Foundation

public struct ModelRelayResponse: Sendable {
    public let status: Int
    public let chunks: AsyncThrowingStream<Data, Error>

    public init(status: Int, chunks: AsyncThrowingStream<Data, Error>) {
        self.status = status
        self.chunks = chunks
    }
}

// Carries the requests the harness posts to its relay URL. `chunks` is the response body: server-sent events when the status is 200,
// the refusal's JSON otherwise.
public protocol ModelRelayChannel: Sendable {
    func open(_ body: Data) async throws -> ModelRelayResponse
}
