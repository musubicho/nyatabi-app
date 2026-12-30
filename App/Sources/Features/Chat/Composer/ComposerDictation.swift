import UIKit

enum DictationEvent {
    case listening
    // A model download before listening, 0…1.
    case downloading(Double)
    case text(String, isFinal: Bool)
    case ended(Error?)
}

@MainActor
protocol ComposerDictating: AnyObject {
    func start(language: String?, onEvent: @escaping @MainActor (DictationEvent) -> Void)
    func stop()
}

struct DictationText {
    let prefix: String
    let suffix: String
    private var finalized = ""
    private var volatile = ""

    init(prefix: String, suffix: String) {
        self.prefix = prefix
        self.suffix = suffix
    }

    mutating func apply(_ text: String, isFinal: Bool) {
        if isFinal {
            finalized += text
            volatile = ""
        } else {
            volatile = text
        }
    }

    private var inserted: String {
        let spoken = finalized + volatile
        guard let last = prefix.unicodeScalars.last, let first = spoken.unicodeScalars.first,
              last.isASCII, first.isASCII, !last.properties.isWhitespace,
              CharacterSet.alphanumerics.contains(first) else { return spoken }
        return " " + spoken
    }

    var text: String { prefix + inserted + suffix }
    var caret: Int { (prefix + inserted).utf16.count }

    // Once dictation has ended: the dictated part through `fix`; what was typed around it stays.
    mutating func finish(_ fix: (String) -> String) {
        finalized = fix(finalized + volatile)
        volatile = ""
    }
}

enum ComposerDictationLanguage {
    static func resolve(keyboard: String?, preferred: [String]) -> String? {
        if let keyboard, Locale.Language(identifier: keyboard).languageCode?.isISOLanguage == true { return keyboard }
        return preferred.first
    }
}

@MainActor
final class ComposerDictator {
    enum State {
        case idle, preparing, listening, finishing
    }

    static var defaultEngine: ComposerDictating? {
        #if DEBUG
        if let fake = DebugDictation.launched { return fake }
        #endif
        return RoutedDictation.shared
    }

    weak var composer: ChatComposerView?
    var engine: ComposerDictating? = ComposerDictator.defaultEngine
    private(set) var state = State.idle
    private(set) var download: Double?
    private var draft: DictationText?
    private var rules: LedgerDictationRules?
    private var session = 0
    private let feedback = UIImpactFeedbackGenerator(style: .light)

    init(composer: ChatComposerView) {
        self.composer = composer
    }

    var isOffered: Bool {
        guard let composer, engine != nil, state == .idle else { return false }
        return composer.attachmentCount == 0 && composer.input.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func submit() -> Bool {
        guard let composer, composer.isEnabled else { return false }
        if state != .idle {
            stop()
            return true
        }
        guard isOffered else { return false }
        start()
        return true
    }

    func start() {
        guard let composer, let engine, state == .idle, composer.isEnabled else { return }
        let input = composer.input
        let text = input.text as NSString
        let selection = input.selectedRange
        draft = DictationText(prefix: text.substring(to: selection.location), suffix: text.substring(from: NSMaxRange(selection)))
        rules = composer.dictationRules?() ?? (composer.dictationLedgerId ?? composer.placeLedgerId)?().flatMap(LedgerDictationVocabulary.rules)
        session += 1
        let current = session
        state = .preparing
        feedback.impactOccurred()
        composer.update()
        let language = ComposerDictationLanguage.resolve(keyboard: input.textInputMode?.primaryLanguage, preferred: Locale.preferredLanguages)
        engine.start(language: language) { [weak self] event in
            guard let self, session == current else { return }
            handle(event)
        }
    }

    func stop() {
        guard state == .preparing || state == .listening else { return }
        state = .finishing
        engine?.stop()
        composer?.update()
    }

    func cancel() {
        guard state != .idle else { return }
        session += 1
        state = .idle
        draft = nil
        rules = nil
        download = nil
        engine?.stop()
        composer?.update()
    }

    private func show(_ draft: DictationText, in composer: ChatComposerView) {
        self.draft = draft
        composer.input.text = draft.text
        let caret = NSRange(location: draft.caret, length: 0)
        composer.input.selectedRange = caret
        composer.update()
        composer.input.scrollRangeToVisible(caret)
        composer.onTextChange?(composer.input.text)
    }

    private func handle(_ event: DictationEvent) {
        guard let composer else { return }
        switch event {
        case .listening:
            if state == .preparing { state = .listening }
            download = nil
            composer.update()
        case .downloading(let fraction):
            guard state == .preparing else { return }
            download = fraction
            composer.update()
        case .text(let text, let isFinal):
            guard var draft else { return }
            draft.apply(text, isFinal: isFinal)
            show(draft, in: composer)
        case .ended(let error):
            if var draft, let rules {
                let heard = draft.text
                draft.finish { rules.apply($0).text }
                if draft.text != heard { show(draft, in: composer) }
            }
            state = .idle
            draft = nil
            rules = nil
            download = nil
            composer.update()
            guard let error else { return }
            Toast.show((error as? DictationError)?.errorDescription ?? String(localized: "Dictation couldn't start. Try again."), style: .failure)
        }
    }
}

extension ChatComposerView {
    var dictation: ComposerDictating? {
        get { dictator.engine }
        set {
            dictator.cancel()
            dictator.engine = newValue
            update()
        }
    }

    func startDictation() { dictator.start() }

    func updateSendButton() {
        let hasContent = !input.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let canSubmit = canSend && !hasUnresolvedPlaces && (hasContent || attachmentCount > 0)
        let mode: ChatComposerActionMode
        var enabled = isEnabled
        switch dictator.state {
        case _ where isStreaming:
            mode = .stop
            send.accessibilityLabel = String(localized: "Stop")
        case .listening:
            mode = .stop
            send.accessibilityLabel = String(localized: "Stop Dictation")
        case .preparing, .finishing:
            mode = .loading
            enabled = isEnabled && dictator.state == .preparing
            send.accessibilityLabel = String(localized: "Stop Dictation")
        case .idle where dictator.isOffered:
            mode = .dictate
            send.accessibilityLabel = String(localized: "Dictate")
        case .idle:
            mode = .send
            enabled = isEnabled && canSubmit
            send.accessibilityLabel = sendLabel
        }
        send.isEnabled = enabled
        if enabled && mode == .send { sendFeedback.prepare() }
        sendVisual.render(mode, dimmed: !enabled, progress: dictator.download)
    }
}
