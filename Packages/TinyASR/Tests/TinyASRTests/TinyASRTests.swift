import AVFoundation
import Foundation
import Testing
@testable import TinyASR

@Test func parsesEachEventType() {
    let json = #"[{"type":"commit","words":[{"text":"Lunch","start":0.5,"end":0.9},{"text":",","start":0.9,"end":0.9,"join":true}]},"#
        + #"{"type":"partial","open":[{"text":"ramen","start":1,"end":1.2}],"tail":[{"text":"2400","start":1.3,"end":1.6}]},"#
        + #"{"type":"eou","at":3.1,"p":0.93},{"type":"later","x":1}]"#
    #expect(TinyASREvent.parse(json) == [
        .commit([TinyASRWord("Lunch", start: 0.5, end: 0.9), TinyASRWord(",", start: 0.9, end: 0.9, join: true)]),
        .partial([TinyASRWord("ramen", start: 1, end: 1.2), TinyASRWord("2400", start: 1.3, end: 1.6)]),
        .endOfTurn(at: 3.1, probability: 0.93),
    ])
}

@Test func malformedJSONGivesNoEvents() {
    #expect(TinyASREvent.parse("not json").isEmpty)
    #expect(TinyASREvent.parse("[]").isEmpty)
}

@Test func transcriptSpacesWordsAndAppendsCommits() {
    var transcript = TinyASRTranscript()
    #expect(transcript.apply([.partial([TinyASRWord("Lunch"), TinyASRWord("with")])]) == [.live("Lunch with")])
    #expect(transcript.apply([.commit([TinyASRWord("Lunch"), TinyASRWord("with"), TinyASRWord("Nana"), TinyASRWord(".", join: true)]), .partial([])])
        == [.final("Lunch with Nana."), .live("")])
    #expect(transcript.apply([.partial([TinyASRWord("Ramen")])]) == [.live(" Ramen")])
    #expect(transcript.committed == "Lunch with Nana.")
}

@Test func transcriptWritesChineseAndJapaneseWithoutSpaces() {
    var transcript = TinyASRTranscript()
    _ = transcript.apply([.commit([TinyASRWord("午饭"), TinyASRWord("拉面"), TinyASRWord("。", join: true)])])
    #expect(transcript.apply([.commit([TinyASRWord("ラーメン"), TinyASRWord("2400"), TinyASRWord("円")])]) == [.final("ラーメン2400円")])
    #expect(transcript.committed == "午饭拉面。ラーメン2400円")
}

// At a pause the Japanese model ends a sentence with "。." (seen with ja.tzf on spoken clips).
@Test func aJapaneseSentenceEndKeepsNoStrayPeriodOrSpace() {
    var transcript = TinyASRTranscript()
    _ = transcript.apply([.commit([TinyASRWord("お昼はおにぎりを買いました。"), TinyASRWord(".", join: true)])])
    #expect(transcript.apply([.partial([TinyASRWord("300円")])]) == [.live("300円")])
    _ = transcript.apply([.commit([TinyASRWord("300円でした。."), TinyASRWord("IPhoneで払いました。")])])
    #expect(transcript.committed == "お昼はおにぎりを買いました。300円でした。IPhoneで払いました。")
}

@Test func aMissingModelFileIsAnErrorNotACrash() {
    #expect(throws: TinyASRError.self) {
        try TinyASRModel(model: URL(filePath: "/nonexistent.tzf"), vad: URL(filePath: "/nonexistent.onnx"))
    }
}

// Opt-in: TINYASR_MODEL_DIR holds <model>.tzf and silero_vad.onnx; TINYASR_CLIP is any audio file; TINYASR_EXPECT a phrase it contains.
@Test(.enabled(if: ProcessInfo.processInfo.environment["TINYASR_MODEL_DIR"] != nil))
func transcribesARecordedClip() throws {
    let env = ProcessInfo.processInfo.environment
    let dir = URL(filePath: try #require(env["TINYASR_MODEL_DIR"]))
    let model = try TinyASRModel(model: dir.appending(path: env["TINYASR_MODEL"] ?? "zh.tzf"), vad: dir.appending(path: "silero_vad.onnx"), threads: 4)
    let language = env["TINYASR_LANG"] ?? model.languages[0]
    let session = try TinyASRSession(model: model, language: language)
    var transcript = TinyASRTranscript()
    var live = ""
    let samples = try readMono16k(URL(filePath: try #require(env["TINYASR_CLIP"])))
    for chunk in stride(from: 0, to: samples.count, by: 1600) {
        for update in transcript.apply(session.push(Array(samples[chunk..<min(chunk + 1600, samples.count)]))) {
            if case .live(let text) = update { live = text }
        }
    }
    _ = transcript.apply(session.finish())
    print("tinyasr languages=\(model.languages) live=\(live) final=\(transcript.committed)")
    #expect(transcript.committed.contains(env["TINYASR_EXPECT"] ?? ""))
}

private func readMono16k(_ url: URL) throws -> [Float] {
    let file = try AVAudioFile(forReading: url)
    let target = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false))
    let converter = try #require(AVAudioConverter(from: file.processingFormat, to: target))
    let input = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
    try file.read(into: input)
    let capacity = AVAudioFrameCount(Double(file.length) * 16000 / file.processingFormat.sampleRate) + 1024
    let output = try #require(AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity))
    nonisolated(unsafe) var fed = false
    _ = converter.convert(to: output, error: nil) { _, status in
        if fed { status.pointee = .endOfStream; return nil }
        fed = true
        status.pointee = .haveData
        return input
    }
    let channels = try #require(output.floatChannelData)
    return Array(UnsafeBufferPointer(start: channels[0], count: Int(output.frameLength)))
}
