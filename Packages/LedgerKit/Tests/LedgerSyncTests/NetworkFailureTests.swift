import Foundation
import LedgerPersistence
@testable import LedgerSync
import Testing

@Test func relayPreservesTransportCauseAndCancellation() async throws {
    let relay = FakeRelay()
    let client = makeClient(relay)
    for code in [URLError.timedOut, .networkConnectionLost, .cannotFindHost, .secureConnectionFailed] {
        relay.withState { $0.transportError = code }
        await #expect(throws: RelayError.network(code.rawValue)) { try await client.billingStatus(sessionToken: "test") }
    }
    relay.withState { $0.transportError = .cancelled }
    await #expect(throws: CancellationError.self) { try await client.billingStatus(sessionToken: "test") }
    relay.withState { $0.transportError = .notConnectedToInternet }
    await #expect(throws: RelayError.offline) { try await client.billingStatus(sessionToken: "test") }
}

@Test func networkMessagesDistinguishTimeoutFromOffline() {
    let timeout = NetworkFailure.message(URLError(.timedOut))
    let offline = NetworkFailure.message(URLError(.notConnectedToInternet))
    #expect(timeout != offline)
    #expect(AgentFailure.text("transportError:-1001") == timeout)
    #expect(AgentFailure.text("transportError:-1009") == offline)
    #expect(AgentFailure.text("transportError:-1005") == NetworkFailure.message(URLError(.networkConnectionLost)))
    #expect(!RelayError.server(503).localizedDescription.contains("RelayError"))
    #expect(!RelayError.unauthorized.localizedDescription.contains("error 3"))
    #expect(!NetworkFailure.message(NSError(domain: "private-internal-domain", code: 42)).contains("private-internal-domain"))
}
