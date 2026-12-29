import XCTest
@testable import Nyatabi

@MainActor
private final class RecordingEngine: ComposerDictating {
    var starts: [String?] = []
    var stops = 0

    func start(language: String?, onEvent: @escaping @MainActor (DictationEvent) -> Void) {
        starts.append(language)
        onEvent(.listening)
    }

    func stop() { stops += 1 }
}

@MainActor
private final class ScriptedPrompt: DictationPrompting {
    var answer = DictationPromptAnswer.download
    var asked: [String] = []
    var failures = 0

    func choose(_ model: DictationAsset, language: String, systemWorks: Bool) async -> DictationPromptAnswer {
        asked.append("choose \(model.stem) system=\(systemWorks)")
        return answer
    }

    func confirmDownload(_ model: DictationAsset, language: String, systemWorks: Bool) async -> DictationPromptAnswer {
        asked.append("download \(model.stem) system=\(systemWorks)")
        return answer
    }

    func downloadFailed() { failures += 1 }
}

private enum Events {
    static func describe(_ event: DictationEvent) -> String {
        switch event {
        case .listening: "listening"
        case .downloading(let fraction): "downloading \(fraction)"
        case .text(let text, let isFinal): "text \(text) \(isFinal)"
        case .ended(let error): "ended \((error as? DictationError).map { "\($0)" } ?? (error == nil ? "nil" : "other"))"
        }
    }
}

@MainActor
final class RoutedDictationTests: XCTestCase {
    private static let gzip: [UInt8] = [
        0x1f, 0x8b, 0x08, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x03, 0xcb, 0x48,
        0xcd, 0xc9, 0xc9, 0x57, 0x28, 0xc9, 0xcc, 0xab, 0x4c, 0x2c, 0x2e, 0xe2,
        0x02, 0x00, 0x70, 0xb7, 0x91, 0x70, 0x0e, 0x00, 0x00, 0x00,
    ]
    private var root: URL!
    private var defaults: UserDefaults!
    private var model: DictationAsset!
    private let system = RecordingEngine()
    private let onDevice = RecordingEngine()
    private let prompt = ScriptedPrompt()
    private var events: [String] = []
    private let script = FetchScript()

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appending(path: "routed-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let fixture = root.appending(path: "fixture.gz")
        try Data(Self.gzip).write(to: fixture)
        model = DictationAsset(name: "zh.tzf", bytes: 34, sha256: try DictationModelStore.sha256(of: fixture))
        defaults = UserDefaults(suiteName: "routed-\(UUID().uuidString)")
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func makeRouter(systemWorks: Bool = true, hasSystem: Bool = true) throws -> (RoutedDictation, DictationModelStore) {
        let fixture = root.appending(path: "fixture.gz")
        let script = script
        let store = DictationModelStore(directory: root.appending(path: "Dictation")) { _, progress in
            let (fails, slow) = script.fetched()
            if slow { try await Task.sleep(for: .seconds(5)) }
            if fails { throw DictationError.modelDownloadFailed }
            progress(1)
            let copy = fixture.deletingLastPathComponent().appending(path: UUID().uuidString)
            try FileManager.default.copyItem(at: fixture, to: copy)
            return copy
        }
        // The VAD is already there, so only the model is fetched.
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        try Data("vad".utf8).write(to: store.location(of: DictationModelCatalog.vad))
        let model = model!
        let router = RoutedDictation(system: hasSystem ? system : nil, onDevice: onDevice, store: store, prompt: prompt, defaults: defaults,
                                     systemSupports: { _ in systemWorks }, catalog: { _ in model })
        return (router, store)
    }

    private func start(_ router: RoutedDictation) {
        router.start(language: "zh-Hans") { [unowned self] event in events.append(Events.describe(event)) }
    }

    private func eventually(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<300 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(condition(), "timed out; events: \(events)", file: file, line: line)
    }

    func testFirstUsePickingSystemRemembersItAndNeverAsksAgain() async throws {
        let (router, _) = try makeRouter()
        prompt.answer = .system
        start(router)
        await eventually { system.starts.count == 1 }
        XCTAssertEqual(prompt.asked, ["choose zh system=true"])
        XCTAssertEqual(DictationEnginePreference.load(defaults), .system)
        router.stop()
        start(router)
        await eventually { system.starts.count == 2 }
        XCTAssertEqual(prompt.asked.count, 1)
        XCTAssertEqual(script.count, 0)
        XCTAssertTrue(onDevice.starts.isEmpty)
    }

    func testFirstUsePickingDownloadFetchesThenDictatesOnDevice() async throws {
        let (router, store) = try makeRouter()
        start(router)
        await eventually { onDevice.starts.count == 1 }
        XCTAssertEqual(DictationEnginePreference.load(defaults), .onDevice)
        XCTAssertTrue(store.isInstalled(model))
        XCTAssertEqual(events.first, "downloading 0.0")
        XCTAssertTrue(events.contains("downloading 1.0"))
        XCTAssertEqual(events.last, "listening")
        router.stop()
        start(router)
        await eventually { onDevice.starts.count == 2 }
        XCTAssertEqual(prompt.asked.count, 1)
        XCTAssertEqual(script.count, 1)
    }

    func testOnDeviceAsksBeforeEachNewLanguageAndCanUseSystemThisTime() async throws {
        DictationEnginePreference.save(.onDevice, defaults)
        let (router, _) = try makeRouter()
        prompt.answer = .system
        start(router)
        await eventually { system.starts.count == 1 }
        XCTAssertEqual(prompt.asked, ["download zh system=true"])
        XCTAssertEqual(DictationEnginePreference.load(defaults), .onDevice)
    }

    func testAFailedDownloadFallsBackToSystemDictation() async throws {
        DictationEnginePreference.save(.onDevice, defaults)
        let (router, store) = try makeRouter()
        script.fails = true
        start(router)
        await eventually { system.starts.count == 1 }
        XCTAssertEqual(prompt.failures, 1)
        XCTAssertFalse(store.isInstalled(model))
    }

    func testAFailedDownloadWithoutSystemDictationEndsWithTheError() async throws {
        let (router, _) = try makeRouter(systemWorks: false)
        script.fails = true
        start(router)
        await eventually { events.last?.hasPrefix("ended") == true }
        XCTAssertEqual(events.last, "ended modelDownloadFailed")
        XCTAssertTrue(system.starts.isEmpty)
    }

    func testStoppingDuringTheDownloadEndsWithoutDictating() async throws {
        let (router, store) = try makeRouter()
        script.slow = true
        start(router)
        await eventually { script.count == 1 }
        router.stop()
        await eventually { events.last?.hasPrefix("ended") == true }
        XCTAssertEqual(events.last, "ended nil")
        XCTAssertTrue(onDevice.starts.isEmpty)
        XCTAssertFalse(store.isInstalled(model))
    }

    func testDownloadingALanguageSystemCannotDoLeavesTheFirstUseChoiceOpen() async throws {
        let (router, _) = try makeRouter(systemWorks: false)
        start(router)
        await eventually { onDevice.starts.count == 1 }
        XCTAssertEqual(prompt.asked, ["choose zh system=false"])
        XCTAssertNil(DictationEnginePreference.load(defaults))
    }

    func testDevicesWithoutSystemDictationStillDictateOnDevice() async throws {
        let (router, _) = try makeRouter(systemWorks: false, hasSystem: false)
        start(router)
        await eventually { onDevice.starts.count == 1 }
        XCTAssertEqual(prompt.asked, ["choose zh system=false"])
        XCTAssertEqual(DictationEnginePreference.load(defaults), .onDevice)
    }

    func testTheDownloadQuestionSaysWhySystemDictationCannotHelp() {
        let model = DictationAsset(name: "hi-mr-ur.tzf", bytes: 31_900_000, sha256: "")
        let unsupported = DictationAlert.downloadMessage(model, language: "hi", systemWorks: false, deviceHasSystem: true)
        XCTAssertTrue(unsupported.hasPrefix("System dictation doesn't support"), unsupported)
        let noSystem = DictationAlert.downloadMessage(model, language: "hi", systemWorks: false, deviceHasSystem: false)
        XCTAssertTrue(noSystem.hasPrefix("System dictation isn't available"), noSystem)
        let plain = DictationAlert.downloadMessage(model, language: "hi", systemWorks: true, deviceHasSystem: true)
        XCTAssertTrue(plain.hasPrefix("Dictating in"), plain)
    }

    func testTheModelIsReleasedOnceASessionThatWasRunningEnds() {
        var residency = DictationModelResidency()
        XCTAssertTrue(residency.memoryPressure(), "idle: release at once")
        residency.sessionStarted()
        XCTAssertFalse(residency.memoryPressure(), "never under a running session")
        XCTAssertTrue(residency.sessionEnded(), "released when that session ends")
        residency.sessionStarted()
        XCTAssertFalse(residency.sessionEnded(), "no pressure since: keep it")
    }

    func testTheComposerShowsDownloadProgressUntilListening() {
        let composer = ChatComposerView()
        let engine = ManualEngine()
        composer.dictation = engine
        composer.submit()
        engine.emit?(.downloading(0.4))
        XCTAssertEqual(composer.dictator.download, 0.4)
        XCTAssertEqual(composer.send.accessibilityLabel, "Stop Dictation")
        engine.emit?(.listening)
        XCTAssertNil(composer.dictator.download)
    }
}

@MainActor
private final class ManualEngine: ComposerDictating {
    var emit: (@MainActor (DictationEvent) -> Void)?
    func start(language: String?, onEvent: @escaping @MainActor (DictationEvent) -> Void) { emit = onEvent }
    func stop() {}
}

private final class FetchScript: @unchecked Sendable {
    private let lock = NSLock()
    private var calls = 0
    private var failing = false
    private var slowly = false

    var count: Int { lock.withLock { calls } }
    var fails: Bool {
        get { lock.withLock { failing } }
        set { lock.withLock { failing = newValue } }
    }
    var slow: Bool {
        get { lock.withLock { slowly } }
        set { lock.withLock { slowly = newValue } }
    }

    func fetched() -> (fails: Bool, slow: Bool) {
        lock.withLock {
            calls += 1
            return (failing, slowly)
        }
    }
}
