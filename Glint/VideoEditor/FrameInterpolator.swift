import AVFoundation
import CoreImage
import VideoToolbox

/// Frames in between two video frames, made by Apple's frame-rate conversion (VideoToolbox, macOS 15.4 and later):
/// it follows the motion between them, so a 30 fps recording exported at 60 plays smoothly instead of repeating frames.
/// The processor works on half-float RGBA frames; the export's frames are BGRA, so each is converted on the way in and
/// out (on the GPU).
nonisolated final class FrameInterpolator: @unchecked Sendable {
    static var isAvailable: Bool {
        guard #available(macOS 15.4, *) else { return false }
        return VTFrameRateConversionConfiguration.isSupported
    }

    private let processor: AnyObject
    private let configuration: AnyObject
    private let width: Int, height: Int
    private let context = CIContext(options: [.cacheIntermediates: false])
    private var sourcePool: CVPixelBufferPool?
    private var destinationPool: CVPixelBufferPool?
    private var outputPool: CVPixelBufferPool?
    /// The last frame handed in, already converted (it's the first frame of the next pair).
    private var last: (input: CVPixelBuffer, converted: CVPixelBuffer)?

    init?(width: Int, height: Int) {
        guard #available(macOS 15.4, *), Self.isAvailable,
              let config = VTFrameRateConversionConfiguration(frameWidth: width, frameHeight: height, usePrecomputedFlow: false,
                                                              qualityPrioritization: .normal,
                                                              revision: VTFrameRateConversionConfiguration.defaultRevision)
        else { return nil }
        let processor = VTFrameProcessor()
        do { try processor.startSession(configuration: config) } catch { glintLog("interpolation: \(error)"); return nil }
        self.processor = processor
        configuration = config
        self.width = width
        self.height = height
        sourcePool = Self.pool(config.sourcePixelBufferAttributes, width: width, height: height)
        destinationPool = Self.pool(config.destinationPixelBufferAttributes, width: width, height: height)
        outputPool = Self.pool([kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                                kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]], width: width, height: height)
    }

    deinit {
        if #available(macOS 15.4, *) { (processor as? VTFrameProcessor)?.endSession() }
    }

    /// Frames between `a` and `b` at `phases` (0…1, from `a` to `b`), as BGRA buffers.
    func frames(between a: CVPixelBuffer, and b: CVPixelBuffer, at phases: [Float]) async throws -> [CVPixelBuffer] {
        guard #available(macOS 15.4, *), let processor = processor as? VTFrameProcessor, !phases.isEmpty else { return [] }
        let first = last?.input === a ? last!.converted : try convert(a, pool: sourcePool)
        let second = try convert(b, pool: sourcePool)
        last = (b, second)
        let destinations = try phases.map { _ in try buffer(from: destinationPool) }
        guard let source = VTFrameProcessorFrame(buffer: first, presentationTimeStamp: .zero),
              let next = VTFrameProcessorFrame(buffer: second, presentationTimeStamp: CMTime(value: 1, timescale: 1)),
              let params = VTFrameRateConversionParameters(
                sourceFrame: source, nextFrame: next, opticalFlow: nil, interpolationPhase: phases, submissionMode: .sequential,
                destinationFrames: try destinations.enumerated().map { i, d in
                    guard let f = VTFrameProcessorFrame(buffer: d, presentationTimeStamp: CMTime(seconds: Double(phases[i]), preferredTimescale: 6000))
                    else { throw CocoaError(.featureUnsupported) }
                    return f
                })
        else { throw CocoaError(.featureUnsupported) }
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            processor.process(parameters: params) { _, error in if let error { done.resume(throwing: error) } else { done.resume() } }
        }
        return try destinations.map { try convert($0, pool: outputPool) }
    }

    private func convert(_ input: CVPixelBuffer, pool: CVPixelBufferPool?) throws -> CVPixelBuffer {
        let out = try buffer(from: pool)
        context.render(CIImage(cvPixelBuffer: input), to: out)
        return out
    }

    private func buffer(from pool: CVPixelBufferPool?) throws -> CVPixelBuffer {
        var b: CVPixelBuffer?
        guard let pool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &b) == kCVReturnSuccess, let b else { throw CocoaError(.fileWriteOutOfSpace) }
        return b
    }

    private static func pool(_ attributes: [String: Any], width: Int, height: Int) -> CVPixelBufferPool? {
        var attrs = attributes
        attrs[kCVPixelBufferWidthKey as String] = width
        attrs[kCVPixelBufferHeightKey as String] = height
        if let formats = attrs[kCVPixelBufferPixelFormatTypeKey as String] as? [NSNumber], let first = formats.first {
            attrs[kCVPixelBufferPixelFormatTypeKey as String] = first
        }
        attrs[kCVPixelBufferIOSurfacePropertiesKey as String] = attrs[kCVPixelBufferIOSurfacePropertiesKey as String] ?? [:] as [String: Any]
        var pool: CVPixelBufferPool?
        CVPixelBufferPoolCreate(nil, nil, attrs as CFDictionary, &pool)
        return pool
    }
}
