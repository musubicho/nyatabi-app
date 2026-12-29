import XCTest
@testable import Nyatabi

final class DictationRouterTests: XCTestCase {
    private let model = DictationAsset(name: "zh.tzf", bytes: 37_238_405, sha256: "")

    private func plan(_ choice: DictationEngineChoice?, model: DictationAsset? = nil, installed: Bool = false, system: Bool = true) -> DictationPlan {
        DictationRouter.plan(choice: choice, model: model, installed: installed, systemWorks: system)
    }

    func testFirstUseAsksWhetherToDownloadEvenWhenSystemDictationWorks() {
        XCTAssertEqual(plan(nil, model: model), .choose(model, systemWorks: true))
        XCTAssertEqual(plan(nil, model: model, system: false), .choose(model, systemWorks: false))
    }

    func testChoosingSystemKeepsUsingItWithoutAsking() {
        XCTAssertEqual(plan(.system, model: model), .system)
    }

    func testChoosingSystemStillOffersTheModelWhereSystemDictationCannotHelp() {
        XCTAssertEqual(plan(.system, model: model, system: false), .download(model, systemWorks: false))
    }

    func testOnDeviceAsksBeforeDownloadingANewLanguage() {
        XCTAssertEqual(plan(.onDevice, model: model), .download(model, systemWorks: true))
    }

    func testAnInstalledModelIsUsedUnlessSystemWasChosen() {
        XCTAssertEqual(plan(.onDevice, model: model, installed: true), .onDevice(model))
        XCTAssertEqual(plan(nil, model: model, installed: true), .onDevice(model))
        XCTAssertEqual(plan(.system, model: model, installed: true), .system)
        XCTAssertEqual(plan(.system, model: model, installed: true, system: false), .onDevice(model))
    }

    func testLanguagesWithoutAModelUseSystemDictationOrNothing() {
        XCTAssertEqual(plan(.onDevice), .system)
        XCTAssertEqual(plan(nil, system: false), .unavailable)
    }

    func testPreferenceRoundTrips() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "dictation-\(UUID().uuidString)"))
        XCTAssertNil(DictationEnginePreference.load(defaults))
        DictationEnginePreference.save(.onDevice, defaults)
        XCTAssertEqual(DictationEnginePreference.load(defaults), .onDevice)
        DictationEnginePreference.save(nil, defaults)
        XCTAssertNil(DictationEnginePreference.load(defaults))
    }
}
