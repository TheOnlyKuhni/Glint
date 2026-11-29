import AVFoundation
import CoreImage
import CryptoKit

/// What Enhance does to a recording: a sharper picture (Real-ESRGAN, 2×) and/or more frames per second (Apple's frame
/// interpolation). Part of the edit.
nonisolated struct VideoEnhance: Codable, Equatable, Sendable {
    /// Frames per second of the enhanced video; nil keeps the recording's.
    var frameRate: Int?
    /// The picture at twice its size, sharpened.
    var upscale = false

    var isEmpty: Bool { frameRate == nil && !upscale }
    var scale: Int { upscale ? 2 : 1 }

    var summary: String {
        [upscale ? "2× sharper" : nil, frameRate.map { "\($0) fps" }].compactMap { $0 }.joined(separator: ", ")
    }
}

/// Makes the enhanced copy of a recording: every frame read, enlarged (if asked) and the frames in between made (if
/// a higher rate is asked), written as a high-quality HEVC movie (picture only: the sound stays the recording's).
/// Kept in Application Support/Glint/Enhanced, named after the recording and the settings, so it's made once.
nonisolated enum VideoEnhancer {
    static func file(for source: URL, enhance: VideoEnhance) -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Glint/Enhanced", isDirectory: true)
        let key = "\(source.standardizedFileURL.path)|\(enhance.frameRate ?? 0)|\(enhance.scale)"
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined().prefix(24)
        return base.appendingPathComponent("\(digest).mov")
    }

    /// About how long it takes, in seconds (shown before starting): upscaling is the slow part.
    static func estimate(frames: Double, size: CGSize, enhance: VideoEnhance) -> Double {
        var seconds = frames * 0.004
        if enhance.upscale { seconds += frames * Double(size.width * size.height) / 2_000_000 * 0.55 }
        if let rate = enhance.frameRate { seconds += frames * Double(rate) / 60 * 0.02 * Double(enhance.scale * enhance.scale) }
        return seconds
    }

    enum Failure: Error { case setup, unavailable }

    /// Makes the enhanced copy of `asset`'s video at `url`. `sourceRate`: the recording's frame rate.
    static func run(asset: AVAsset, enhance: VideoEnhance, sourceRate: Int, to url: URL,
                    progress: @escaping @Sendable (Double) -> Void) async throws {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let partial = url.deletingPathExtension().appendingPathExtension("partial.mov")
        try? FileManager.default.removeItem(at: partial)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw Failure.setup }
        let (natural, transform) = try await track.load(.naturalSize, .preferredTransform)
        let duration = try await asset.load(.duration).seconds
        let oriented = natural.applying(transform)
        let inSize = CGSize(width: abs(oriented.width), height: abs(oriented.height))
        let k = CGFloat(enhance.scale)
        let outW = Int((inSize.width * k / 2).rounded() * 2), outH = Int((inSize.height * k / 2).rounded() * 2)
        let model = enhance.upscale ? SuperResolution.Model.shared : nil
        if enhance.upscale, model == nil { throw Failure.unavailable }
        let targetRate = enhance.frameRate.flatMap { $0 > sourceRate ? $0 : nil }
        let interpolator = targetRate == nil ? nil : FrameInterpolator(width: outW, height: outH)
        if targetRate != nil, interpolator == nil { throw Failure.unavailable }

        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        let writer = try AVAssetWriter(outputURL: partial, fileType: .mov)
        let rate = Double(targetRate ?? sourceRate)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: outW, AVVideoHeightKey: outH,
            // Generous: this copy is edited and exported again.
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: max(8_000_000, Int(Double(outW * outH) * min(rate, 120) * 0.25))],
        ])
        input.expectsMediaDataInRealTime = false
        input.transform = .identity
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: outW,
            kCVPixelBufferHeightKey as String: outH, kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
        ])
        writer.add(input)
        guard reader.startReading(), writer.startWriting() else { throw reader.error ?? writer.error ?? Failure.setup }
        writer.startSession(atSourceTime: .zero)
        let context = CIContext(options: [.cacheIntermediates: false])
        let space = CGColorSpace(name: CGColorSpace.sRGB)!

        func append(_ buffer: CVPixelBuffer, at time: CMTime) async throws {
            while !input.isReadyForMoreMediaData {
                try Task.checkCancellation()
                try await Task.sleep(for: .milliseconds(2))
            }
            if !adaptor.append(buffer, withPresentationTime: time) { throw writer.error ?? Failure.setup }
        }

        /// The frame upright, enlarged when asked, in a buffer of the output size.
        func processed(_ buffer: CVPixelBuffer) throws -> CVPixelBuffer {
            var picture = CIImage(cvPixelBuffer: buffer)
            if transform != .identity { picture = picture.transformed(by: transform) }
            picture = picture.transformed(by: CGAffineTransform(translationX: -picture.extent.minX, y: -picture.extent.minY))
            if let model { picture = try model.upscale(picture, to: CGSize(width: outW, height: outH)) }
            else if k != 1 { picture = picture.transformed(by: CGAffineTransform(scaleX: k, y: k)) }
            guard let pool = adaptor.pixelBufferPool else { throw Failure.setup }
            var out: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out)
            guard let out else { throw Failure.setup }
            context.render(picture, to: out, bounds: CGRect(x: 0, y: 0, width: outW, height: outH), colorSpace: space)
            return out
        }

        do {
            var previous: (buffer: CVPixelBuffer, time: Double)?
            var index = 0
            while let sample = output.copyNextSampleBuffer() {
                try Task.checkCancellation()
                guard let raw = CMSampleBufferGetImageBuffer(sample) else { continue }
                let pts = CMSampleBufferGetPresentationTimeStamp(sample)
                let t = pts.seconds
                let frame = try processed(raw)
                if let targetRate, let interpolator {
                    // Output times on the new rate's grid: each the recorded frame there or one made in between.
                    if let prev = previous {
                        var phases: [Float] = [], times: [Int] = []
                        while Double(index) / Double(targetRate) < t - 0.0001 {
                            let phase = (Double(index) / Double(targetRate) - prev.time) / max(t - prev.time, 0.0001)
                            if phase < 0.001 { try await append(prev.buffer, at: CMTime(value: CMTimeValue(index), timescale: CMTimeScale(targetRate))) }
                            else { phases.append(Float(phase)); times.append(index) }
                            index += 1
                        }
                        if !phases.isEmpty {
                            let made = try await interpolator.frames(between: prev.buffer, and: frame, at: phases)
                            for (i, n) in times.enumerated() {
                                try await append(i < made.count ? made[i] : prev.buffer, at: CMTime(value: CMTimeValue(n), timescale: CMTimeScale(targetRate)))
                            }
                        }
                    }
                    previous = (frame, t)
                } else {
                    // Same timing as the recording.
                    try await append(frame, at: pts)
                }
                progress(min(t / max(duration, 0.01), 1))
            }
            if let targetRate, let prev = previous {
                while Double(index) / Double(targetRate) < max(duration, prev.time + 0.0001) - 0.0001 {
                    try await append(prev.buffer, at: CMTime(value: CMTimeValue(index), timescale: CMTimeScale(targetRate)))
                    index += 1
                }
            }
        } catch {
            reader.cancelReading()
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: partial)
            throw error
        }
        if reader.status == .failed { writer.cancelWriting(); throw reader.error ?? Failure.setup }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? Failure.setup }
        try? FileManager.default.removeItem(at: url)
        try FileManager.default.moveItem(at: partial, to: url)
    }
}
