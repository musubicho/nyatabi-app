import Foundation
import LedgerDomain
import Observation
import Synchronization

public final class SyncInspector: Sendable {
    public struct Entry: Identifiable, Hashable, Sendable {
        public enum Kind: String, Sendable { case sent, received, event, http }

        public let id: Int
        public let kind: Kind
        public let type: String
        public let date: Date
        public let epoch: Int
        public internal(set) var summary: String
        public internal(set) var size: Int?
        public internal(set) var text: String?
        public internal(set) var isError = false
        public internal(set) var screen: String?
        public internal(set) var reply: Int?
        public internal(set) var request: Int?
        public internal(set) var milliseconds: Int?
    }

    public enum Phase: Sendable { case offline, connecting, handshaking, online, identityLost, upgradeRequired }

    public struct Status: Equatable, Sendable {
        public var phase = Phase.offline
        public var epoch = 0
        public var since: Date?
        public var cooldown = false
        public var url: String?
    }

    public struct Counts: Equatable, Sendable {
        public var sent = 0
        public var received = 0
        public var http = 0
    }

    struct State {
        var entries: [Entry] = []
        var nextId = 1
        var status = Status()
        var counts = Counts()
        var awaiting: [String: Int] = [:]
        var streams: [String: (entry: Int, frames: Int, bytes: Int)] = [:]
        var revision = 0
        var publishing = false
    }

    struct Hooks {
        var screen: (@MainActor @Sendable () -> String?)?
        var ledgerName: (@Sendable (EntityID) -> String?)?
    }

    public static let shared = SyncInspector()
    static let textLimit = 64 * 1024

    public let feed = SyncInspectorFeed()
    let capacity: Int
    private let enabled = Atomic(false)
    private let paused = Atomic(false)
    let state = Mutex(State())
    private let hooks = Mutex(Hooks())

    init(capacity: Int = 1000) {
        self.capacity = capacity
    }

    public var isEnabled: Bool {
        get { enabled.load(ordering: .relaxed) }
        set {
            enabled.store(newValue, ordering: .relaxed)
            if !newValue { clear() }
        }
    }

    public var isPaused: Bool {
        get { paused.load(ordering: .relaxed) }
        set {
            paused.store(newValue, ordering: .relaxed)
            schedulePublish()
        }
    }

    var isActive: Bool { isEnabled && !isPaused }

    public func configure(screen: @escaping @MainActor @Sendable () -> String?, ledgerName: @escaping @Sendable (EntityID) -> String?) {
        hooks.withLock { $0 = Hooks(screen: screen, ledgerName: ledgerName) }
    }

    public func clear() {
        state.withLock {
            $0.entries = []
            $0.counts = Counts()
            $0.awaiting = [:]
            $0.streams = [:]
            $0.revision += 1
        }
        schedulePublish()
    }

    public func entries() -> [Entry] { state.withLock { $0.entries } }

    func encode(_ message: SyncOutbound) throws -> String {
        let text = try message.encoded()
        if isActive { record(.sent, message.type, text: text, summary: summary(message), awaits: message.replyKey) }
        return text
    }

    func decode(_ text: String) throws -> SyncInbound? {
        guard isActive else { return try SyncInbound.decode(text) }
        do {
            let inbound = try SyncInbound.decode(text)
            if case let .agentEvent(streamId, _, kind) = inbound {
                stream(streamId, kind: kind, bytes: text.utf8.count, answers: inbound?.replyKey)
                return inbound
            }
            let type = inbound?.type ?? Self.frameType(text) ?? "unknown"
            record(.received, type, text: text, summary: inbound.map(summary) ?? "ignored", answers: inbound?.replyKey)
            return inbound
        } catch {
            record(.received, Self.frameType(text) ?? "invalid", text: text, summary: String(describing: error), isError: true)
            throw error
        }
    }

    func http(_ request: URLRequest, _ load: () async throws -> (Data, URLResponse)) async throws -> (Data, URLResponse) {
        guard isActive else { return try await load() }
        let start = ContinuousClock.now
        let path = request.url.map { url in url.path + (url.query.map { "?\($0)" } ?? "") } ?? ""
        let type = "\(request.httpMethod ?? "GET") \(path)"
        do {
            let (data, response) = try await load()
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            record(.http, type, summary: "\(status) · \(Self.ms(since: start)) ms", size: data.count, isError: status >= 400, milliseconds: Self.ms(since: start))
            return (data, response)
        } catch {
            record(.http, type, summary: "\(String(describing: error)) · \(Self.ms(since: start)) ms", isError: true, milliseconds: Self.ms(since: start))
            throw error
        }
    }

    // A reply streams hundreds of token frames; they are folded into one entry per stream so they do not push sync frames out.
    private func stream(_ streamId: String, kind: String, bytes: Int, answers: String?) {
        let terminal = kind == "done" || kind == "error"
        let summary = { (frames: Int) in "\(streamId.prefix(8)) · \(Self.count(frames, "frame"))" + (terminal ? " · \(kind)" : "") }
        let folded = state.withLock { state -> Bool in
            guard var progress = state.streams[streamId] else { return false }
            progress.frames += 1
            progress.bytes += bytes
            if let index = state.entries.lastIndex(where: { $0.id == progress.entry }) {
                state.entries[index].summary = summary(progress.frames)
                state.entries[index].size = progress.bytes
            }
            state.streams[streamId] = terminal ? nil : progress
            state.revision += 1
            return true
        }
        if folded { return schedulePublish() }
        let entry = record(.received, "agent.stream", summary: summary(1), size: bytes, answers: answers)
        if !terminal { state.withLock { $0.streams[streamId] = (entry, 1, bytes) } }
    }

    func connection(_ connection: SyncEngine.Connection, epoch: Int) {
        let phase: Phase = switch connection {
        case .disconnected: .offline
        case .connecting: .connecting
        case .handshaking: .handshaking
        case .online: .online
        case .identityLost: .identityLost
        case .upgradeRequired: .upgradeRequired
        }
        update { status in
            if phase == .online, status.phase != .online { status.since = Date() }
            if phase != .online, phase != .handshaking { status.since = nil }
            status.phase = phase
            status.epoch = epoch
        }
        switch connection {
        case .connecting: event("connecting", "epoch \(epoch)")
        case .identityLost: event("identity lost", "device token rejected", isError: true)
        case .upgradeRequired: event("update required", "app version no longer supported", isError: true)
        default: break
        }
    }

    func cooldown(_ on: Bool) {
        update { $0.cooldown = on }
        event(on ? "cooldown" : "cooldown end", on ? "rate limited" : "sending again")
    }

    func opened(_ url: URL?) {
        update { $0.url = url?.absoluteString }
        event("open", url?.absoluteString ?? "")
    }

    func closed(_ reason: String, isError: Bool) {
        event("closed", reason, isError: isError)
    }

    private func event(_ type: String, _ summary: @autoclosure () -> String, isError: Bool = false) {
        guard isActive else { return }
        record(.event, type, summary: summary(), isError: isError)
    }

    private func update(_ change: (inout Status) -> Void) {
        state.withLock { change(&$0.status) }
        schedulePublish()
    }

    @discardableResult
    private func record(_ kind: Entry.Kind, _ type: String, text: String? = nil, summary: String, size: Int? = nil, isError: Bool = false,
                        milliseconds: Int? = nil, awaits: String? = nil, answers: String? = nil) -> Int {
        let date = Date()
        let size = size ?? text?.utf8.count
        let text = text.map(Self.truncated)
        let id = state.withLock { state in
            var entry = Entry(id: state.nextId, kind: kind, type: type, date: date, epoch: state.status.epoch, summary: summary,
                              size: size, text: text, isError: isError, milliseconds: milliseconds)
            state.nextId += 1
            switch kind {
            case .sent: state.counts.sent += 1
            case .received: state.counts.received += 1
            case .http: state.counts.http += 1
            case .event: break
            }
            if let awaits { state.awaiting[awaits] = entry.id }
            if let answers, let request = state.awaiting.removeValue(forKey: answers),
               let index = state.entries.lastIndex(where: { $0.id == request }) {
                state.entries[index].reply = entry.id
                entry.request = request
                entry.milliseconds = Int(date.timeIntervalSince(state.entries[index].date) * 1000)
            }
            state.entries.append(entry)
            if state.entries.count > capacity { state.entries.removeFirst(state.entries.count - capacity) }
            state.revision += 1
            return entry.id
        }
        schedulePublish()
        return id
    }

    private func schedulePublish() {
        let start = state.withLock { state in
            defer { state.publishing = true }
            return !state.publishing
        }
        if start { Task { @MainActor in self.publish() } }
    }

    @MainActor func publish() {
        let screen = hooks.withLock { $0.screen }?()
        let known = feed.revision
        let (revision, entries, status, counts) = state.withLock { state in
            state.publishing = false
            if let screen {
                for index in state.entries.indices.reversed() {
                    guard state.entries[index].screen == nil else { break }
                    state.entries[index].screen = screen
                }
            }
            return (state.revision, state.revision == known ? nil : state.entries, state.status, state.counts)
        }
        feed.apply(revision: revision, entries: entries, status: status, counts: counts, paused: isPaused)
    }

    func name(of ledgerId: EntityID) -> String {
        hooks.withLock { $0.ledgerName }?(ledgerId) ?? "ledger …\(ledgerId.description.suffix(6))"
    }

    static func truncated(_ text: String) -> String {
        let bytes = text.utf8
        guard bytes.count > textLimit else { return text }
        return String(decoding: bytes.prefix(textLimit), as: UTF8.self) + "\n… [truncated \(bytes.count - textLimit) bytes]"
    }

    private static func frameType(_ text: String) -> String? {
        ((try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any])?["type"] as? String
    }

    private static func ms(since start: ContinuousClock.Instant) -> Int {
        let elapsed = ContinuousClock.now - start
        return Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
    }
}

@MainActor @Observable
public final class SyncInspectorFeed {
    public private(set) var entries: [SyncInspector.Entry] = []
    public private(set) var status = SyncInspector.Status()
    public private(set) var counts = SyncInspector.Counts()
    public private(set) var isPaused = false
    @ObservationIgnored private(set) var revision = 0

    nonisolated init() {}

    func apply(revision: Int, entries: [SyncInspector.Entry]?, status: SyncInspector.Status, counts: SyncInspector.Counts, paused: Bool) {
        self.revision = revision
        if let entries { self.entries = entries }
        if self.status != status { self.status = status }
        if self.counts != counts { self.counts = counts }
        if isPaused != paused { isPaused = paused }
    }
}
