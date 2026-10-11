import AVFoundation
import UIKit

enum RecapWriter {
    static func write(_ materials: RecapMaterials, to url: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let renderer = RecapRenderer(materials)
        let pixels = materials.options.aspect.pixels
        let width = Int(pixels.width), height = Int(pixels.height)
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 10_000_000, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel],
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(input)
        var audio = try materials.options.music.map { try $0.track(duration: materials.board.duration) }.flatMap(RecapAudioFeed.init)
        if let audio { writer.add(audio.input) }
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        let count = Int((materials.board.duration * Double(RecapVideo.fps)).rounded(.up))
        do {
            for frame in 0..<count {
                try Task.checkCancellation()
                let time = Double(frame) / Double(RecapVideo.fps)
                await renderer.prepare(at: time)
                while !input.isReadyForMoreMediaData {
                    audio?.feed(until: time + 1)
                    try await Task.sleep(for: .milliseconds(5))
                }
                guard let pool = adaptor.pixelBufferPool else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
                var buffer: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
                guard let buffer else { throw CocoaError(.fileWriteOutOfSpace) }
                render(renderer, at: time, into: buffer)
                guard adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: RecapVideo.fps)) else {
                    throw writer.error ?? CocoaError(.fileWriteUnknown)
                }
                audio?.feed(until: time + 1)
                progress(Double(frame + 1) / Double(count))
            }
            while var feed = audio, !feed.closed {
                feed.feed(until: materials.board.duration + 1)
                audio = feed
                if !feed.closed { try await Task.sleep(for: .milliseconds(5)) }
            }
        } catch {
            writer.cancelWriting()
            throw error
        }
        input.markAsFinished()
        await writer.finishWriting()
        if writer.status != .completed { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    }

    static func still(_ materials: RecapMaterials, at time: TimeInterval) async -> UIImage {
        let renderer = RecapRenderer(materials)
        await renderer.prepare(at: time)
        let format = UIGraphicsImageRendererFormat()
        format.scale = RecapVideo.scale
        return UIGraphicsImageRenderer(size: materials.options.aspect.canvas, format: format).image { context in
            renderer.draw(at: time, in: context.cgContext)
        }
    }

    private static func render(_ renderer: RecapRenderer, at time: TimeInterval, into buffer: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer),
                                      bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return }
        context.translateBy(x: 0, y: CGFloat(CVPixelBufferGetHeight(buffer)))
        context.scaleBy(x: RecapVideo.scale, y: -RecapVideo.scale)
        context.interpolationQuality = .medium
        UIGraphicsPushContext(context)
        renderer.draw(at: time, in: context)
        UIGraphicsPopContext()
    }
}
