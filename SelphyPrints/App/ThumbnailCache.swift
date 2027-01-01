import CoreGraphics
import Foundation
import ImageIO
import SelphyCore
import UniformTypeIdentifiers

/// Small pictures for lists, the only copies the app keeps. macOS may delete them at any time.
nonisolated struct ThumbnailCache: Sendable {
    static let longSide = 640
    let folder: URL

    init(folder: URL) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func file(_ photo: Photo) -> URL {
        folder.appending(path: "\(photo.id.uuidString)-\(photo.fileSize)-\(Int(photo.fileDate.timeIntervalSince1970)).jpg")
    }

    /// From the cache, else made from the original; nil when both are missing.
    func picture(of photo: Photo, at url: URL?) -> CGImage? {
        let file = file(photo)
        if let source = CGImageSourceCreateWithURL(file as CFURL, nil),
           let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) { return image }
        guard let url, let image = try? PhotoReader.thumbnail(of: url, longSide: Self.longSide) else { return nil }
        if let destination = CGImageDestinationCreateWithURL(file as CFURL, UTType.jpeg.identifier as CFString, 1, nil) {
            CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
            CGImageDestinationFinalize(destination)
        }
        return image
    }
}
