import Foundation
@testable import Nyatabi
import Testing

private func arguments(_ request: [String: Any], toolCallId: String = "T1") throws -> Data {
    try JSONSerialization.data(withJSONObject: [request, toolCallId])
}
private func object(_ data: Data) throws -> [String: Any] {
    try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
}
nonisolated(unsafe) private let lite: [String: Any] = ["backend": "lite", "query": "cafe", "need": "recommend", "latitude": 35.0, "longitude": 135.7,
                                   "accuracyM": 20, "capturedAt": 1_790_000_000_000, "radiusM": 1000, "languageCode": "zh-CN"]

@Test func googleSearchesGoToTheRelayKeyedByTheToolCall() async throws {
    var sent: [String: Any]?
    let reply = try await NearbySearch.run(arguments(lite), conversationId: "C1", runId: "R1", token: "session",
                                           relay: { token, body in
                                               #expect(token == "session")
                                               sent = try object(body)
                                               return Data(#"{"status":"ok","backend":"lite","fetchedAt":1,"candidates":[]}"#.utf8)
                                           }, mapKit: { _ in Issue.record("MapKit must not run for Google"); return Data() })
    #expect(try object(reply)["status"] as? String == "ok")
    #expect(sent?["conversationId"] as? String == "C1" && sent?["runId"] as? String == "R1" && sent?["toolCallId"] as? String == "T1")
    #expect((sent?["request"] as? [String: Any])?["query"] as? String == "cafe")
}

@Test func lookupsStayOnTheDevice() async throws {
    var mapped: NearbySearch.Lookup?
    let reply = try await NearbySearch.run(arguments(lite.merging(["backend": "mapkit", "need": "lookup"]) { $1 }), conversationId: "C1", runId: "R1", token: nil,
                                           relay: { _, _ in Issue.record("Lookups must not reach the relay"); return Data() },
                                           mapKit: { lookup in mapped = lookup; return Data(#"{"status":"ok","backend":"mapkit","fetchedAt":1,"candidates":[]}"#.utf8) })
    #expect(mapped == NearbySearch.Lookup(query: "cafe", latitude: 35.0, longitude: 135.7, radiusM: 1000))
    #expect(try object(reply)["backend"] as? String == "mapkit")
}

@Test func googleWithoutASessionOrAfterAFailedCallReportsAStatusInsteadOfThrowing() async throws {
    let signedOut = try await NearbySearch.run(arguments(lite), conversationId: "C1", runId: "R1", token: nil,
                                               relay: { _, _ in Issue.record("No session, no relay call"); return Data() }, mapKit: { _ in Data() })
    #expect(try object(signedOut)["status"] as? String == "unavailable")
    let failed = try await NearbySearch.run(arguments(lite), conversationId: "C1", runId: "R1", token: "session",
                                            relay: { _, _ in throw URLError(.timedOut) }, mapKit: { _ in Data() })
    #expect(try object(failed)["status"] as? String == "failed")
}
