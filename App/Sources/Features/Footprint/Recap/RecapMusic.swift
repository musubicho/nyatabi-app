import AVFoundation

enum RecapMusic: String, CaseIterable, Identifiable {
    case aboveTheMap = "above-the-map"
    case windowSeat = "window-seat"

    static let fadeOut: TimeInterval = 1.5

    var id: String { rawValue }

    var title: String {
        switch self {
        case .aboveTheMap: String(localized: "Above the Map")
        case .windowSeat: String(localized: "Window Seat")
        }
    }

    // Head plays once, then loop repeats: loop starts with head's reverb tail, so only that order is seamless.
    // Splicing has to happen on PCM; joining encoded AAC leaves priming gaps at every seam.
    func track(duration: TimeInterval) throws -> AVAudioPCMBuffer {
        guard let headURL = Bundle.main.url(forResource: "\(rawValue).head", withExtension: "caf"),
              let loopURL = Bundle.main.url(forResource: "\(rawValue).loop", withExtension: "caf") else { throw CocoaError(.fileNoSuchFile) }
        let head = try AVAudioFile(forReading: headURL, commonFormat: .pcmFormatFloat32, interleaved: true)
        let loop = try AVAudioFile(forReading: loopURL, commonFormat: .pcmFormatFloat32, interleaved: true)
        let format = head.processingFormat
        let total = AVAudioFrameCount((duration * format.sampleRate).rounded(.up))
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: total),
              let chunk = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 65_536) else { throw CocoaError(.fileReadUnknown) }
        guard let outputSamples = output.floatChannelData?[0], let chunkSamples = chunk.floatChannelData?[0] else { throw CocoaError(.fileReadUnknown) }
        let channels = Int(format.channelCount)
        var file = head
        while output.frameLength < total {
            if file.framePosition >= file.length {
                file = loop
                file.framePosition = 0
            }
            try file.read(into: chunk, frameCount: min(chunk.frameCapacity, total - output.frameLength))
            guard chunk.frameLength > 0 else { break }
            let destination = outputSamples.advanced(by: Int(output.frameLength) * channels)
            destination.update(from: chunkSamples, count: Int(chunk.frameLength) * channels)
            output.frameLength += chunk.frameLength
        }
        let fade = Int(Self.fadeOut * format.sampleRate), frames = Int(output.frameLength)
        let samples = outputSamples
        for frame in max(0, frames - fade)..<frames {
            let gain = Float(frames - frame) / Float(fade)
            for channel in 0..<channels { samples[frame * channels + channel] *= gain }
        }
        return output
    }
}

struct RecapAudioFeed {
    let buffer: AVAudioPCMBuffer
    let input: AVAssetWriterInput
    private(set) var position: AVAudioFramePosition = 0
    private(set) var closed = false
    private let description: CMAudioFormatDescription

    init?(_ buffer: AVAudioPCMBuffer) {
        var description: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: buffer.format.streamDescription, layoutSize: 0, layout: nil, magicCookieSize: 0,
                                       magicCookie: nil, extensions: nil, formatDescriptionOut: &description)
        guard let description else { return nil }
        self.buffer = buffer
        self.description = description
        input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: buffer.format.sampleRate,
            AVNumberOfChannelsKey: buffer.format.channelCount, AVEncoderBitRateKey: 192_000,
        ])
        input.expectsMediaDataInRealTime = false
    }

    var finished: Bool { position >= AVAudioFramePosition(buffer.frameLength) }

    // The writer interleaves tracks, so the audio input has to be closed as soon as it runs out;
    // left open, the video input stops accepting frames while it waits for audio that never comes.
    mutating func feed(until time: TimeInterval) {
        guard !closed else { return }
        let sampleRate = buffer.format.sampleRate
        let limit = min(AVAudioFramePosition(buffer.frameLength), AVAudioFramePosition(time * sampleRate))
        while position < limit, input.isReadyForMoreMediaData {
            let count = Int(min(8_192, limit - position))
            guard let sample = sample(from: Int(position), count: count), input.append(sample) else { return }
            position += AVAudioFramePosition(count)
        }
        if finished {
            input.markAsFinished()
            closed = true
        }
    }

    private func sample(from start: Int, count: Int) -> CMSampleBuffer? {
        let bytesPerFrame = Int(buffer.format.streamDescription.pointee.mBytesPerFrame)
        let length = count * bytesPerFrame
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: length, blockAllocator: nil, customBlockSource: nil,
                                           offsetToData: 0, dataLength: length, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
        guard let block, let channel = buffer.floatChannelData?[0] else { return nil }
        let source = UnsafeRawPointer(channel).advanced(by: start * bytesPerFrame)
        guard CMBlockBufferReplaceDataBytes(with: source, blockBuffer: block, offsetIntoDestination: 0, dataLength: length) == noErr else { return nil }
        var sample: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block, formatDescription: description, sampleCount: count,
                                                             presentationTimeStamp: CMTime(value: CMTimeValue(start), timescale: CMTimeScale(buffer.format.sampleRate)),
                                                             packetDescriptions: nil, sampleBufferOut: &sample)
        return sample
    }
}
