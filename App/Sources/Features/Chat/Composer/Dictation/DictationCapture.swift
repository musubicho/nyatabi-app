import AVFoundation

// Receives converted microphone buffers on the audio thread. A class, not a closure: a closure formed in main-actor
// code traps when the audio thread calls it.
protocol DictationSink: AnyObject, Sendable {
    func receive(_ buffer: AVAudioPCMBuffer)
    func finish()
}

final class DictationCapture: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let sink: DictationSink

    init(format: AVAudioFormat, sink: DictationSink) throws {
        self.sink = sink
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: .duckOthers)
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            let source = engine.inputNode.outputFormat(forBus: 0)
            guard source.sampleRate > 0, let converter = DictationConverter(from: source, to: format) else { throw DictationError.noInput }
            engine.inputNode.installTap(onBus: 0, bufferSize: 4096, format: source, block: Self.tap(converter, sink))
            engine.prepare()
            try engine.start()
        } catch {
            stop()
            throw error
        }
    }

    private static func tap(_ converter: DictationConverter, _ sink: DictationSink) -> AVAudioNodeTapBlock {
        { buffer, _ in
            guard let converted = converter.convert(buffer) else { return }
            sink.receive(converted)
        }
    }

    func stop() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        sink.finish()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

private final class DictationConverter: @unchecked Sendable {
    private let converter: AVAudioConverter
    private let format: AVAudioFormat

    init?(from source: AVAudioFormat, to format: AVAudioFormat) {
        guard let converter = AVAudioConverter(from: source, to: format) else { return nil }
        // Priming pads the first buffer, which shifts every later result's audio time.
        converter.primeMethod = .none
        self.converter = converter
        self.format = format
    }

    func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate).rounded(.up))
        guard capacity > 0, let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        nonisolated(unsafe) var consumed = false
        var failure: NSError?
        let status = converter.convert(to: output, error: &failure) { _, inputStatus in
            if consumed {
                inputStatus.pointee = .noDataNow
                return nil
            }
            consumed = true
            inputStatus.pointee = .haveData
            return buffer
        }
        return status == .error || output.frameLength == 0 ? nil : output
    }
}
