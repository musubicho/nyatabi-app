import XCTest

final class ChatRelayUITests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment
    private var relay: URL { URL(string: env["E2E_RELAY"] ?? "http://127.0.0.1:3001")! }
    override func setUp() { continueAfterFailure = false }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-debug-seed", "-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-relayBaseURL", relay.absoluteString, "-debug-open", "open-home-chat"]
        if let token = env["E2E_SESSION"] { app.launchArguments += ["-account-session", token] }
        app.launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 25))
        return app
    }

    private func call(_ method: String, _ path: String, token: String? = nil, body: Any? = nil) throws -> (Int, Any?) {
        var request = URLRequest(url: relay.appending(path: "api/\(path)"))
        request.httpMethod = method
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let done = expectation(description: path)
        nonisolated(unsafe) var result: (Int, Data?) = (0, nil)
        URLSession.shared.dataTask(with: request) { data, response, _ in
            result = ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
            done.fulfill()
        }.resume()
        wait(for: [done], timeout: 30)
        return (result.0, result.1.flatMap { try? JSONSerialization.jsonObject(with: $0) })
    }

    private func relayedEvents(_ token: String) -> [[String: Any]] {
        var components = URLComponents(url: relay.appending(path: "api/sync/socket"), resolvingAgainstBaseURL: false)!
        components.scheme = "ws"
        var request = URLRequest(url: components.url!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let socket = URLSession.shared.webSocketTask(with: request)
        socket.resume()
        defer { socket.cancel(with: .goingAway, reason: nil) }
        socket.send(.string(#"{"type":"hello","ledgers":[],"chatCursor":0}"#)) { _ in }
        var events: [[String: Any]] = []
        while true {
            let received = expectation(description: "frame")
            nonisolated(unsafe) var message: URLSessionWebSocketTask.Message?
            socket.receive { result in
                message = try? result.get()
                received.fulfill()
            }
            wait(for: [received], timeout: 30)
            guard case let .string(text)? = message,
                  let frame = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any],
                  frame["type"] as? String != "ready" else { return events }
            if frame["type"] as? String == "chat" { events += frame["events"] as? [[String: Any]] ?? [] }
        }
    }

    private func newId() -> String {
        String((Int64(Date().timeIntervalSince1970 * 1000) - 1_790_553_600_000) << 22 | Int64.random(in: 0..<(1 << 22)))
    }

    private func peerDevice() throws -> String {
        let (status, body) = try call("POST", "devices", body: ["actorId": newId()])
        XCTAssertEqual(status, 201)
        return try XCTUnwrap(((body as? [String: Any])?["data"] as? [String: Any])?["token"] as? String)
    }

    func testCloudTurnReachesTheOtherDevicesOfTheAccount() throws {
        let peer = try peerDevice()
        let app = launch()
        let question = "In five words, why visit Nara?"
        let field = app.textViews.firstMatch
        field.tap(); field.typeText(question)
        app.buttons["Send to Musubi"].tap()
        XCTAssertTrue(app.staticTexts.matching(identifier: "assistant-bubble").firstMatch.waitForExistence(timeout: 120))
        XCTAssertTrue(app.buttons["Stop"].waitForNonExistence(timeout: 120))
        let deadline = Date().addingTimeInterval(30)
        while Date() < deadline {
            let texts = relayedEvents(peer).flatMap { (($0["payload"] as? [String: Any])?["rows"] as? [String: Any])?["message"] as? [[String: Any]] ?? [] }.compactMap { $0["text"] as? String }
            if texts.contains(question), texts.count >= 2 { return }
            Thread.sleep(forTimeInterval: 1)
        }
        XCTFail("the turn never reached the relay")
    }

    func testTurnFromAnotherDeviceShowsInTheChat() throws {
        let app = launch()
        let peer = try peerDevice()
        let stamp: String = {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(identifier: "UTC")
            formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
            return formatter.string(from: Date())
        }()
        let (turn, run, reply) = (newId(), newId(), newId())
        let answer = "Deer roam the park freely."
        let rows: [String: Any] = [
            "message": [
                ["id": turn, "role": "user", "text": "Why visit Nara?", "status": "complete", "createdAt": stamp, "updatedAt": stamp, "kind": "text", "agentRunId": run, "agentMessageId": turn],
                ["id": reply, "role": "assistant", "text": answer, "status": "complete", "createdAt": stamp, "updatedAt": stamp, "kind": "text", "agentRunId": run, "agentMessageId": run + ":1"],
            ],
            "agentRun": [["id": run, "userMessageId": turn, "status": "complete", "createdAt": stamp, "updatedAt": stamp]],
            "agentTranscript": [
                ["id": turn, "sequence": "1", "runId": run, "formatVersion": "1", "payload": #"{"content":"Why visit Nara?","role":"user","timestamp":1}"#],
                ["id": run + ":1", "sequence": "2", "runId": run, "formatVersion": "1",
                 "payload": #"{"api":"openai-completions","content":[{"text":"Deer roam the park freely.","type":"text"}],"model":"peer","provider":"peer","role":"assistant","stopReason":"stop","timestamp":2,"usage":{"cacheRead":0,"cacheWrite":0,"cost":{"cacheRead":0,"cacheWrite":0,"input":0,"output":0,"total":0},"input":0,"output":0,"totalTokens":0}}"#],
            ],
        ]
        let (status, _) = try call("POST", "chat/events", token: peer, body: ["conversation": "home", "turnId": turn, "payload": ["rows": rows]])
        XCTAssertEqual(status, 200)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", answer)).firstMatch.waitForExistence(timeout: 30))
    }
}
