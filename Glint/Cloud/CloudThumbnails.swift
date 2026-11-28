import AppKit
import QuickLookThumbnailing

/// Thumbnails for the library window, kept in ~/Library/Caches. They come from the capture while it's still in the
/// History, else from the file on Glint Cloud (images up to 25 MB; videos only from a local file).
enum CloudThumbnails {
    private static var memory: [String: NSImage] = [:]

    private static let folder: URL = {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let folder = caches.appendingPathComponent(Bundle.main.bundleIdentifier ?? "Glint").appendingPathComponent("CloudThumbnails")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    static func thumbnail(for upload: GlintCloud.RemoteUpload, localFile: URL?) async -> NSImage? {
        if let image = memory[upload.id] { return image }
        let cached = folder.appendingPathComponent("\(upload.id).png")
        if let image = NSImage(contentsOf: cached) {
            memory[upload.id] = image
            return image
        }
        var source = localFile.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
        var temporary: URL?
        if source == nil, upload.isImage, upload.size < 25_000_000, let data = try? await GlintCloud.fileData(uploadID: upload.id) {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("glint-thumb-\(upload.id).\(upload.fileURL.pathExtension)")
            if (try? data.write(to: file)) != nil { source = file; temporary = file }
        }
        defer { if let temporary { try? FileManager.default.removeItem(at: temporary) } }
        guard let source else { return nil }
        let request = QLThumbnailGenerator.Request(fileAt: source, size: CGSize(width: 360, height: 270), scale: 2, representationTypes: .thumbnail)
        guard let image = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage else { return nil }
        if let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            try? png.write(to: cached)
        }
        memory[upload.id] = image
        return image
    }

    /// A deleted upload's thumbnail goes too.
    static func forget(_ uploadID: String) {
        memory[uploadID] = nil
        try? FileManager.default.removeItem(at: folder.appendingPathComponent("\(uploadID).png"))
    }
}

extension GlintCloud.RemoteUpload {
    var isVideo: Bool { ["mp4", "mov", "m4v"].contains(fileURL.pathExtension.lowercased()) }
    var isImage: Bool { ["png", "jpg", "jpeg", "gif", "heic", "tiff"].contains(fileURL.pathExtension.lowercased()) }
}
