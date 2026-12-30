import XCTest
@testable import Nyatabi

@MainActor
private final class FakeDictation: ComposerDictating {
    var language: String?
    var starts = 0
    var stops = 0
    var emit: (@MainActor (DictationEvent) -> Void)?

    func start(language: String?, onEvent: @escaping @MainActor (DictationEvent) -> Void) {
        starts += 1
        self.language = language
        emit = onEvent
    }

    func stop() { stops += 1 }
}

private struct SampleFailure: Error {}

@MainActor
final class ComposerDictationTests: XCTestCase {
    private func makeComposer() -> (ChatComposerView, FakeDictation) {
        let composer = ChatComposerView()
        let dictation = FakeDictation()
        composer.dictation = dictation
        return (composer, dictation)
    }

    func testEmptyComposerOffersDictationInsteadOfSending() {
        let (composer, dictation) = makeComposer()
        var sent: [String] = []
        composer.onSend = { sent.append($0) }
        XCTAssertTrue(composer.send.isEnabled)
        XCTAssertEqual(composer.send.accessibilityLabel, "Dictate")
        composer.submit()
        XCTAssertEqual(dictation.starts, 1)
        XCTAssertTrue(sent.isEmpty)
    }

    func testComposerWithoutAnEngineKeepsTheSendButtonDisabledWhenEmpty() {
        let composer = ChatComposerView()
        composer.dictation = nil
        XCTAssertFalse(composer.send.isEnabled)
        XCTAssertEqual(composer.send.accessibilityLabel, composer.sendLabel)
    }

    func testTypedTextSendsInsteadOfDictating() {
        let (composer, dictation) = makeComposer()
        var sent: [String] = []
        composer.onSend = { sent.append($0) }
        composer.text = "Ramen 1200"
        XCTAssertEqual(composer.send.accessibilityLabel, composer.sendLabel)
        composer.submit()
        XCTAssertEqual(sent, ["Ramen 1200"])
        XCTAssertEqual(dictation.starts, 0)
    }

    func testVolatileResultsReplaceEachOtherAndFinalResultsAccumulate() {
        let (composer, dictation) = makeComposer()
        var changes: [String] = []
        composer.onTextChange = { changes.append($0) }
        composer.submit()
        dictation.emit?(.listening)
        dictation.emit?(.text("Lunch", isFinal: false))
        dictation.emit?(.text("Lunch with", isFinal: false))
        XCTAssertEqual(composer.text, "Lunch with")
        dictation.emit?(.text("Lunch with Nana. ", isFinal: true))
        dictation.emit?(.text("Paid", isFinal: false))
        XCTAssertEqual(composer.text, "Lunch with Nana. Paid")
        XCTAssertEqual(changes.last, "Lunch with Nana. Paid")
    }

    func testFinishedDictationIsAlignedToTheLedgerAndTypedTextStays() {
        let (composer, dictation) = makeComposer()
        composer.dictationRules = { LedgerDictationRules(members: ["innei", "nuka", "razumi"], names: []) }
        composer.text = "李祖母："
        composer.input.selectedRange = NSRange(location: 4, length: 0)
        composer.startDictation()
        dictation.emit?(.text("门票3600李祖母先垫了", isFinal: true))
        XCTAssertEqual(composer.text, "李祖母：门票3600李祖母先垫了")
        dictation.emit?(.ended(nil))
        XCTAssertEqual(composer.text, "李祖母：门票3600razumi先垫了")
        XCTAssertEqual(composer.input.selectedRange, NSRange(location: 19, length: 0))
    }

    func testDictationLandsAtTheCaretAndKeepsTheTextAroundIt() {
        let (composer, dictation) = makeComposer()
        composer.text = "今天午饭"
        composer.input.selectedRange = NSRange(location: 2, length: 0)
        composer.startDictation()
        dictation.emit?(.text("和娜娜", isFinal: false))
        XCTAssertEqual(composer.text, "今天和娜娜午饭")
        XCTAssertEqual(composer.input.selectedRange, NSRange(location: 5, length: 0))
    }

    func testSubmittingWhileListeningStopsWithoutSending() {
        let (composer, dictation) = makeComposer()
        var sent: [String] = []
        composer.onSend = { sent.append($0) }
        composer.submit()
        dictation.emit?(.listening)
        dictation.emit?(.text("Taxi 30", isFinal: false))
        XCTAssertEqual(composer.send.accessibilityLabel, "Stop Dictation")
        composer.submit()
        XCTAssertEqual(dictation.stops, 1)
        XCTAssertTrue(sent.isEmpty)
        dictation.emit?(.text("Taxi 30.", isFinal: true))
        dictation.emit?(.ended(nil))
        XCTAssertEqual(composer.send.accessibilityLabel, composer.sendLabel)
        composer.submit()
        XCTAssertEqual(sent, ["Taxi 30."])
    }

    func testTypingDuringDictationEndsItAndLaterResultsAreIgnored() {
        let (composer, dictation) = makeComposer()
        composer.submit()
        dictation.emit?(.text("Coffee", isFinal: false))
        composer.input.text = "Coffee 5"
        composer.textViewDidChange(composer.input)
        XCTAssertEqual(dictation.stops, 1)
        dictation.emit?(.text("Coffee shop", isFinal: true))
        XCTAssertEqual(composer.text, "Coffee 5")
    }

    func testAFailedSessionReturnsTheButtonToDictate() {
        let (composer, dictation) = makeComposer()
        composer.submit()
        dictation.emit?(.ended(SampleFailure()))
        XCTAssertEqual(composer.send.accessibilityLabel, "Dictate")
        composer.submit()
        XCTAssertEqual(dictation.starts, 2)
    }

    func testClearingTheComposerEndsDictation() {
        let (composer, dictation) = makeComposer()
        composer.submit()
        dictation.emit?(.text("Dinner", isFinal: false))
        composer.clear()
        XCTAssertEqual(dictation.stops, 1)
        dictation.emit?(.text("Dinner 80", isFinal: true))
        XCTAssertEqual(composer.text, "")
    }

    func testADisabledComposerDoesNotDictate() {
        let (composer, dictation) = makeComposer()
        composer.isEnabled = false
        XCTAssertFalse(composer.send.isEnabled)
        composer.submit()
        XCTAssertEqual(dictation.starts, 0)
    }

    func testDictatedLatinWordsGetASpaceAfterTypedOnes() {
        var draft = DictationText(prefix: "Lunch", suffix: "")
        draft.apply("with Nana", isFinal: false)
        XCTAssertEqual(draft.text, "Lunch with Nana")
        var cjk = DictationText(prefix: "午饭", suffix: "")
        cjk.apply("拉面", isFinal: false)
        XCTAssertEqual(cjk.text, "午饭拉面")
    }

    func testDictationLanguageFollowsTheKeyboardAndSkipsNonLanguages() {
        XCTAssertEqual(ComposerDictationLanguage.resolve(keyboard: "ja-JP", preferred: ["en-US"]), "ja-JP")
        XCTAssertEqual(ComposerDictationLanguage.resolve(keyboard: "emoji", preferred: ["zh-Hans-CN"]), "zh-Hans-CN")
        XCTAssertEqual(ComposerDictationLanguage.resolve(keyboard: nil, preferred: ["en-US"]), "en-US")
    }
}
