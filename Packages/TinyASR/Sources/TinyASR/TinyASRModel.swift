import CTinyASR
import Foundation

public struct TinyASRError: Error, CustomStringConvertible, Sendable {
    public let description: String
}

// About 120 MB in memory once loaded.
public final class TinyASRModel: @unchecked Sendable {
    let raw: OpaquePointer
    // Codes as the model file names them: "zh-Hans", "ja-Hira", …
    public let languages: [String]

    public static var libraryVersion: UInt32 { tinyasr_version() }

    public init(model: URL, vad: URL, threads: Int = 1) throws {
        var message = [CChar](repeating: 0, count: 512)
        guard let raw = tinyasr_load_file(model.path, vad.path, &message, message.count) else {
            throw TinyASRError(description: Self.string(message))
        }
        if threads > 1 { tinyasr_set_threads(raw, UInt32(threads)) }
        self.raw = raw
        languages = (0..<tinyasr_lang_count(raw)).compactMap { index in tinyasr_lang(raw, index).map { String(cString: $0) } }
    }

    deinit { tinyasr_free(raw) }

    static func string(_ buffer: [CChar]) -> String {
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }
}

// Not thread-safe: every call goes through one serial queue.
public final class TinyASRSession: @unchecked Sendable {
    private let model: TinyASRModel
    private let raw: OpaquePointer

    public init(model: TinyASRModel, language: String) throws {
        var message = [CChar](repeating: 0, count: 512)
        guard let raw = tinyasr_session_new(model.raw, language, nil, 0, 0, &message, message.count) else {
            throw TinyASRError(description: TinyASRModel.string(message))
        }
        self.model = model
        self.raw = raw
    }

    deinit { tinyasr_session_free(raw) }

    // Mono 16 kHz samples in [-1, 1].
    public func push(_ samples: UnsafeBufferPointer<Float>) -> [TinyASREvent] {
        guard let base = samples.baseAddress, !samples.isEmpty else { return [] }
        return Self.events(tinyasr_session_push(raw, base, samples.count))
    }

    public func push(_ samples: [Float]) -> [TinyASREvent] {
        samples.withUnsafeBufferPointer { push($0) }
    }

    public func finish() -> [TinyASREvent] {
        Self.events(tinyasr_session_finish(raw))
    }

    private static func events(_ json: UnsafePointer<CChar>?) -> [TinyASREvent] {
        guard let json else { return [] }
        return TinyASREvent.parse(String(cString: json))
    }
}
