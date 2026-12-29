import XCTest
@testable import Nyatabi

@MainActor
final class DictationModelStoreTests: XCTestCase {
    private static let hello: [UInt8] = [
        0x1f, 0x8b, 0x08, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x03, 0xcb, 0x48,
        0xcd, 0xc9, 0xc9, 0x57, 0x28, 0xc9, 0xcc, 0xab, 0x4c, 0x2c, 0x2e, 0xe2,
        0x02, 0x00, 0x70, 0xb7, 0x91, 0x70, 0x0e, 0x00, 0x00, 0x00,
    ]
    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appending(path: "dictation-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func writeGzip() throws -> URL {
        let url = root.appending(path: "download-\(UUID().uuidString).gz")
        try Data(Self.hello).write(to: url)
        return url
    }

    func testKeyboardLanguagesPickTheirModel() {
        let stem = { (language: String) in DictationModelCatalog.model(for: language)?.stem }
        XCTAssertEqual(stem("zh-Hans"), "zh")
        XCTAssertEqual(stem("zh-Hant"), "zh")
        XCTAssertEqual(stem("ja-JP"), "ja")
        XCTAssertEqual(stem("en-US"), "en-ru-uk")
        XCTAssertEqual(stem("es-ES"), "en-es-it-pt")
        XCTAssertEqual(stem("fa"), "fa")
        XCTAssertEqual(stem("bn-IN"), "bn")
        XCTAssertEqual(stem("km"), "en-km")
        XCTAssertEqual(stem("nb-NO"), "nl-sv-no-da-is-af")
        XCTAssertEqual(stem("yue-Hant"), "yue")
        XCTAssertNil(stem("xx"))
    }

    func testEveryModelNotYetDownloadedIsListedByLanguageName() {
        let english = Locale(identifier: "en")
        let installed: Set<DictationAsset> = Set(DictationModelCatalog.models.filter { $0.stem == "zh" || $0.stem == "ja" })
        let available = DictationModelCatalog.available(excluding: installed, locale: english)
        XCTAssertFalse(available.contains { $0.stem == "zh" || $0.stem == "ja" })
        // en-fa is never picked: English uses en-ru-uk and Persian its own model.
        XCTAssertFalse(available.contains { $0.stem == "en-fa" })
        XCTAssertEqual(available.count, DictationModelCatalog.models.count - 3)
        let names = available.map { DictationModelCatalog.displayName($0, locale: english) }
        XCTAssertEqual(names, names.sorted { $0.localizedStandardCompare($1) == .orderedAscending })
        XCTAssertEqual(names.first, "Amharic")
        XCTAssertTrue(names.contains("English, Russian, and Ukrainian"))
        XCTAssertTrue(names.contains("Spanish, Italian, and Portuguese"))
        XCTAssertTrue(names.contains("Khmer"))
    }

    func testSessionLanguageFollowsScriptAndRegion() {
        let chinese = ["zh-Hans", "zh-Hant"]
        XCTAssertEqual(DictationModelCatalog.sessionLanguage(for: "zh-Hans", among: chinese), "zh-Hans")
        XCTAssertEqual(DictationModelCatalog.sessionLanguage(for: "zh-Hant", among: chinese), "zh-Hant")
        XCTAssertEqual(DictationModelCatalog.sessionLanguage(for: "zh-TW", among: chinese), "zh-Hant")
        XCTAssertEqual(DictationModelCatalog.sessionLanguage(for: "zh-CN", among: chinese), "zh-Hans")
        XCTAssertEqual(DictationModelCatalog.sessionLanguage(for: "ja-JP", among: ["ja", "ja-Hira", "ja-Kana"]), "ja")
        XCTAssertEqual(DictationModelCatalog.sessionLanguage(for: "en-US", among: ["en", "ru", "uk"]), "en")
        XCTAssertNil(DictationModelCatalog.sessionLanguage(for: "de-DE", among: ["en", "ru", "uk"]))
    }

    func testUnpacksAGzipFile() throws {
        let target = root.appending(path: "hello.txt")
        try DictationModelStore.gunzip(try writeGzip(), to: target)
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "hello tinyasr\n")
    }

    func testATruncatedGzipIsRejected() throws {
        let url = root.appending(path: "cut.gz")
        try Data(Self.hello.prefix(20)).write(to: url)
        XCTAssertThrowsError(try DictationModelStore.gunzip(url, to: root.appending(path: "cut.txt")))
    }

    func testAFileWithTheWrongHashIsNotInstalled() async throws {
        let asset = DictationAsset(name: "zh.tzf", bytes: 34, sha256: String(repeating: "0", count: 64))
        let target = root.appending(path: "zh.tzf")
        do {
            try await DictationModelStore.install(try writeGzip(), as: asset, at: target)
            XCTFail("installed a file whose hash does not match")
        } catch {
            XCTAssertEqual(error as? DictationError, .modelDamaged)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.appendingPathExtension("part").path))
    }

    func testDownloadInstallsTheModelWithItsVADAndDeleteRemovesThem() async throws {
        let hash = try DictationModelStore.sha256(of: try writeGzip())
        let model = DictationAsset(name: "zh.tzf", bytes: 34, sha256: hash)
        let vad = DictationModelCatalog.vad
        let fixture = try writeGzip()
        let fetched = LockedList()
        let store = DictationModelStore(directory: root.appending(path: "Dictation")) { url, progress in
            fetched.append(url.lastPathComponent)
            progress(1)
            let copy = fixture.deletingLastPathComponent().appending(path: UUID().uuidString)
            try FileManager.default.copyItem(at: fixture, to: copy)
            return copy
        }
        // The fixture stands in for both files, so the VAD needs the fixture's hash too.
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        try Data("vad".utf8).write(to: store.location(of: vad))
        var reported: [Double] = []
        try await store.download(model) { reported.append($0) }
        XCTAssertEqual(fetched.items, ["zh.tzf.gz"])
        XCTAssertTrue(store.isInstalled(model))
        XCTAssertEqual(reported.last, 1)
        XCTAssertEqual(try String(contentsOf: store.location(of: model), encoding: .utf8), "hello tinyasr\n")
        let excluded = try store.directory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
        XCTAssertEqual(excluded, true)

        store.delete(model)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.location(of: model).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.location(of: vad).path))
    }

    func testAFailedFetchLeavesNothingInstalled() async throws {
        let model = DictationAsset(name: "ja.tzf", bytes: 34, sha256: "x")
        let store = DictationModelStore(directory: root.appending(path: "Dictation")) { _, _ in throw DictationError.modelDownloadFailed }
        do {
            try await store.download(model) { _ in }
            XCTFail("download succeeded without a file")
        } catch {
            XCTAssertEqual(error as? DictationError, .modelDownloadFailed)
        }
        XCTAssertFalse(store.isInstalled(model))
    }
}

private final class LockedList: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String] = []
    var items: [String] { lock.withLock { values } }
    func append(_ value: String) { lock.withLock { values.append(value) } }
}
