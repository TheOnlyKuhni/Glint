import AppKit
import CoreImage
import VideoToolbox

/// Enlarging an image with Apple's super-resolution model (VideoToolbox, macOS 26 and later): it adds plausible detail
/// instead of blurring like ordinary scaling. The model works on tiles of at most 1920 × 1920 pixels at 4×, so a big
/// screenshot is enhanced tile by tile (overlapping, so no seams show), each tile scaled straight to the target size.
/// The model ships with macOS but may have to be downloaded once (by the system, from Apple).
enum SuperResolution {
    /// The model's only scale factor.
    private static let factor = 4
    /// Tile size in source pixels, and the overlap each side cuts off.
    private static let tile = 512, overlap = 16

    static var isAvailable: Bool {
        guard #available(macOS 26.0, *) else { return false }
        return VTSuperResolutionScalerConfiguration.isSupported && VTSuperResolutionScalerConfiguration.supportedScaleFactors.contains(factor)
    }

    enum Failure: Error { case unavailable, setup, frame }

    /// `image` enlarged to `size` pixels. `progress` gets 0…1 (the model's download, then the tiles).
    static func upscale(_ image: CGImage, to size: CGSize, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> CGImage {
        guard #available(macOS 26.0, *), isAvailable else { throw Failure.unavailable }
        // Cancelling the caller stops the tiles too.
        let work = Task.detached(priority: .userInitiated) { try await run(image, size: size, progress: progress) }
        return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
    }

    @available(macOS 26.0, *)
    nonisolated private static func run(_ image: CGImage, size: CGSize, progress: @escaping @Sendable (Double) -> Void) async throws -> CGImage {
        let w = image.width, h = image.height
        let tw = min(tile, w), th = min(tile, h)
        guard let config = VTSuperResolutionScalerConfiguration(frameWidth: tw, frameHeight: th, scaleFactor: factor, inputType: .image,
                                                                usePrecomputedFlow: false, qualityPrioritization: .normal,
                                                                revision: VTSuperResolutionScalerConfiguration.defaultRevision)
        else { throw Failure.setup }
        if config.configurationModelStatus != .ready {
            try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
                config.downloadConfigurationModel { error in if let error { done.resume(throwing: error) } else { done.resume() } }
            }
        }
        let processor = VTFrameProcessor()
        try processor.startSession(configuration: config)
        defer { processor.endSession() }

        let space = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CIContext(options: [.workingColorSpace: space, .cacheIntermediates: false])
        let source = CIImage(cgImage: image).clampedToExtent()
        let outW = Int(size.width.rounded()), outH = Int(size.height.rounded())
        guard let out = ImageProcessing.context(width: outW, height: outH, colorSpace: space) else { throw Failure.setup }
        out.interpolationQuality = .high
        let sx = CGFloat(outW) / CGFloat(w), sy = CGFloat(outH) / CGFloat(h)

        // Tiles step by the tile minus both overlaps; each keeps only its middle (the whole tile at the image's edges).
        let stepX = max(tw - 2 * overlap, 1), stepY = max(th - 2 * overlap, 1)
        let columns = w <= tw ? 1 : Int((Double(w - 2 * overlap) / Double(stepX)).rounded(.up))
        let rows = h <= th ? 1 : Int((Double(h - 2 * overlap) / Double(stepY)).rounded(.up))
        let total = Double(columns * rows)
        var done = 0.0

        for row in 0..<rows {
            for column in 0..<columns {
                // The tile in image pixels (top-left origin), kept inside the image.
                let x0 = min(column * stepX, max(w - tw, 0)), y0 = min(row * stepY, max(h - th, 0))
                // The part of it this tile is responsible for.
                let keepX0 = column == 0 ? 0 : x0 + overlap, keepY0 = row == 0 ? 0 : y0 + overlap
                let keepX1 = column == columns - 1 ? w : min(x0 + tw - overlap, w), keepY1 = row == rows - 1 ? h : min(y0 + th - overlap, h)
                guard keepX1 > keepX0, keepY1 > keepY0 else { continue }

                guard let input = pixelBuffer(width: tw, height: th, attributes: config.sourcePixelBufferAttributes),
                      let output = pixelBuffer(width: tw * factor, height: th * factor, attributes: config.destinationPixelBufferAttributes)
                else { throw Failure.frame }
                // Core Image has a bottom-left origin.
                let ciY = CGFloat(h - y0 - th)
                let crop = source.transformed(by: CGAffineTransform(translationX: CGFloat(-x0), y: -ciY))
                    .cropped(to: CGRect(x: 0, y: 0, width: tw, height: th))
                context.render(crop, to: input, bounds: CGRect(x: 0, y: 0, width: tw, height: th), colorSpace: space)

                guard let src = VTFrameProcessorFrame(buffer: input, presentationTimeStamp: .zero),
                      let dst = VTFrameProcessorFrame(buffer: output, presentationTimeStamp: .zero),
                      let params = VTSuperResolutionScalerParameters(sourceFrame: src, previousFrame: nil, previousOutputFrame: nil,
                                                                     opticalFlow: nil, submissionMode: .random, destinationFrame: dst)
                else { throw Failure.frame }
                try await withCheckedThrowingContinuation { (finished: CheckedContinuation<Void, Error>) in
                    processor.process(parameters: params) { _, error in
                        if let error { finished.resume(throwing: error) } else { finished.resume() }
                    }
                }

                // The kept part of the enlarged tile, drawn at its place in the target.
                let big = CIImage(cvPixelBuffer: output)
                let f = CGFloat(factor)
                let keep = CGRect(x: CGFloat(keepX0 - x0) * f, y: CGFloat(y0 + th - keepY1) * f,
                                  width: CGFloat(keepX1 - keepX0) * f, height: CGFloat(keepY1 - keepY0) * f)
                guard let piece = context.createCGImage(big, from: keep, format: .RGBA8, colorSpace: space) else { throw Failure.frame }
                // Target rect in the output context (bottom-left origin), on whole pixels so tiles meet exactly.
                let left = (CGFloat(keepX0) * sx).rounded(), right = (CGFloat(keepX1) * sx).rounded()
                let top = (CGFloat(keepY0) * sy).rounded(), bottom = (CGFloat(keepY1) * sy).rounded()
                out.draw(piece, in: CGRect(x: left, y: CGFloat(outH) - bottom, width: right - left, height: bottom - top))
                done += 1
                progress(done / total)
                try Task.checkCancellation()
            }
        }
        guard let result = out.makeImage() else { throw Failure.frame }
        return result
    }

    nonisolated private static func pixelBuffer(width: Int, height: Int, attributes: [String: Any]) -> CVPixelBuffer? {
        var attrs = attributes
        attrs[kCVPixelBufferWidthKey as String] = width
        attrs[kCVPixelBufferHeightKey as String] = height
        attrs[kCVPixelBufferIOSurfacePropertiesKey as String] = attrs[kCVPixelBufferIOSurfacePropertiesKey as String] ?? [:]
        let format = (attrs[kCVPixelBufferPixelFormatTypeKey as String] as? NSNumber)?.uint32Value
            ?? (attrs[kCVPixelBufferPixelFormatTypeKey as String] as? [NSNumber])?.first?.uint32Value ?? kCVPixelFormatType_32BGRA
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, format, attrs as CFDictionary, &buffer)
        return buffer
    }
}
