import AppKit
import CoreImage
import CoreML

/// Enlarging an image with Real-ESRGAN (the small general model, realesr-general-x4v3, BSD-3-Clause; converted to Core
/// ML and bundled): it adds plausible detail instead of blurring like ordinary scaling, on every macOS Glint runs on.
/// The model enlarges 256 × 256 tiles 4×; a picture is done tile by tile (overlapping, so no seams show), each tile
/// scaled straight to the target size. It runs on the Mac (Neural Engine or GPU).
enum SuperResolution {
    static let factor = 4
    /// Tile size in source pixels (the model's input), and the overlap each side cuts off.
    nonisolated static let tile = 256, overlap = 12

    /// The model ships with the app (loading it happens on first use, off the main thread).
    static var isAvailable: Bool { Bundle.main.url(forResource: "RealESRGANx4", withExtension: "mlmodelc") != nil }

    enum Failure: Error { case unavailable, frame }

    /// `image` enlarged to `size` pixels. `progress` gets 0…1 (tiles done).
    static func upscale(_ image: CGImage, to size: CGSize, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> CGImage {
        // Cancelling the caller stops the tiles too.
        let work = Task.detached(priority: .userInitiated) {
            guard let model = Model.shared else { throw Failure.unavailable }
            return try model.upscale(image, to: size, progress: progress)
        }
        return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
    }

    /// The loaded model, shared (loading it takes a moment; predictions may run from any thread).
    nonisolated final class Model: @unchecked Sendable {
        static let shared: Model? = Model()
        private let model: MLModel
        private let context = CIContext(options: [.cacheIntermediates: false])
        private var inputPool: CVPixelBufferPool?

        private init?() {
            guard let url = Bundle.main.url(forResource: "RealESRGANx4", withExtension: "mlmodelc") else {
                glintLog("super resolution: model missing"); return nil
            }
            let config = MLModelConfiguration()
            config.computeUnits = .all
            do { model = try MLModel(contentsOf: url, configuration: config) } catch { glintLog("super resolution: \(error)"); return nil }
            let attrs: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                                        kCVPixelBufferWidthKey as String: SuperResolution.tile, kCVPixelBufferHeightKey as String: SuperResolution.tile,
                                        kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]]
            CVPixelBufferPoolCreate(nil, nil, attrs as CFDictionary, &inputPool)
        }

        /// The enlarged picture as a Core Image image of `size` (for the video, which keeps working in Core Image).
        func upscale(_ source: CIImage, to size: CGSize, progress: ((Double) -> Void)? = nil) throws -> CIImage {
            let extent = source.extent.integral
            let w = Int(extent.width), h = Int(extent.height), t = SuperResolution.tile, o = SuperResolution.overlap
            let clamped = source.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY)).clampedToExtent()
            let sx = size.width / CGFloat(w), sy = size.height / CGFloat(h)
            let step = t - 2 * o
            let columns = w <= t ? 1 : Int((Double(w - 2 * o) / Double(step)).rounded(.up))
            let rows = h <= t ? 1 : Int((Double(h - 2 * o) / Double(step)).rounded(.up))

            // Tiles in Core Image's bottom-left coordinates.
            var jobs: [(x0: Int, y0: Int, keep: CGRect)] = []
            for row in 0..<rows {
                for column in 0..<columns {
                    let x0 = min(column * step, max(w - t, 0)), y0 = min(row * step, max(h - t, 0))
                    let keepX0 = column == 0 ? 0 : x0 + o, keepY0 = row == 0 ? 0 : y0 + o
                    let keepX1 = column == columns - 1 ? w : min(x0 + t - o, w), keepY1 = row == rows - 1 ? h : min(y0 + t - o, h)
                    guard keepX1 > keepX0, keepY1 > keepY0 else { continue }
                    jobs.append((x0, y0, CGRect(x: keepX0, y: keepY0, width: keepX1 - keepX0, height: keepY1 - keepY0)))
                }
            }
            var result = CIImage.empty()
            let batch = 8
            var done = 0
            for start in stride(from: 0, to: jobs.count, by: batch) {
                if Task.isCancelled { throw CancellationError() }
                let part = Array(jobs[start..<min(start + batch, jobs.count)])
                let inputs: [MLFeatureProvider] = try part.map { job in
                    var buffer: CVPixelBuffer?
                    guard let inputPool, CVPixelBufferPoolCreatePixelBuffer(nil, inputPool, &buffer) == kCVReturnSuccess, let buffer else { throw Failure.frame }
                    let crop = clamped.transformed(by: CGAffineTransform(translationX: CGFloat(-job.x0), y: CGFloat(-job.y0)))
                        .cropped(to: CGRect(x: 0, y: 0, width: t, height: t))
                    context.render(crop, to: buffer)
                    return try MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: buffer)])
                }
                let outputs = try model.predictions(fromBatch: MLArrayBatchProvider(array: inputs))
                for (i, job) in part.enumerated() {
                    guard let big = outputs.features(at: i).featureValue(for: "upscaled")?.imageBufferValue else { throw Failure.frame }
                    let f = CGFloat(SuperResolution.factor)
                    // The kept part of the enlarged tile, moved and scaled to its place in the target.
                    let keepInTile = CGRect(x: (job.keep.minX - CGFloat(job.x0)) * f, y: (job.keep.minY - CGFloat(job.y0)) * f,
                                            width: job.keep.width * f, height: job.keep.height * f)
                    // Target rect on whole pixels, so tiles meet exactly.
                    let left = (job.keep.minX * sx).rounded(), right = (job.keep.maxX * sx).rounded()
                    let bottom = (job.keep.minY * sy).rounded(), top = (job.keep.maxY * sy).rounded()
                    let piece = CIImage(cvPixelBuffer: big).cropped(to: keepInTile)
                        .transformed(by: CGAffineTransform(translationX: -keepInTile.minX, y: -keepInTile.minY))
                        .transformed(by: CGAffineTransform(scaleX: (right - left) / keepInTile.width, y: (top - bottom) / keepInTile.height))
                        .transformed(by: CGAffineTransform(translationX: left, y: bottom))
                        .cropped(to: CGRect(x: left, y: bottom, width: right - left, height: top - bottom))
                    // Rendered now: the tile's buffer goes back to the model's pool.
                    guard let pixels = context.createCGImage(piece, from: piece.extent) else { throw Failure.frame }
                    result = CIImage(cgImage: pixels).transformed(by: CGAffineTransform(translationX: left, y: bottom)).composited(over: result)
                }
                done += part.count
                progress?(Double(done) / Double(jobs.count))
            }
            return result.cropped(to: CGRect(x: 0, y: 0, width: size.width.rounded(), height: size.height.rounded()))
        }

        func upscale(_ image: CGImage, to size: CGSize, progress: @escaping (Double) -> Void) throws -> CGImage {
            let space = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
            let start = Date()
            defer { glintLog("super resolution: \(image.width)×\(image.height) → \(Int(size.width))×\(Int(size.height)) in \(String(format: "%.1f", Date().timeIntervalSince(start))) s") }
            let big = try upscale(CIImage(cgImage: image), to: size, progress: progress)
            guard let result = context.createCGImage(big, from: CGRect(x: 0, y: 0, width: size.width.rounded(), height: size.height.rounded()),
                                                     format: .RGBA8, colorSpace: space) else { throw Failure.frame }
            return result
        }
    }
}
