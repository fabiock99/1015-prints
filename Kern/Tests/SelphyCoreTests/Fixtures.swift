import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
@testable import SelphyCore

/// Made-up pictures in a folder of their own: tests never touch real photos.
final class Fixtures {
    let folder: URL
    init() {
        folder = FileManager.default.temporaryDirectory.appending(path: "selphy-tests-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: folder) }

    static func space(_ name: CFString) -> CGColorSpace { CGColorSpace(name: name)! }

    /// `color` gives R, G, B from 0 to 255 for a dot counted from the top left.
    static func image(_ width: Int, _ height: Int, space: CGColorSpace = space(CGColorSpace.sRGB), color: (Int, Int) -> (UInt8, UInt8, UInt8)) -> CGImage {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height { for x in 0..<width {
            let (r, g, b) = color(x, y), i = (y * width + x) * 4
            bytes[i] = r; bytes[i + 1] = g; bytes[i + 2] = b
        } }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: CGDataProvider(data: Data(bytes) as CFData)!,
                       decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }

    func save(_ image: CGImage, as type: UTType = .png, orientation: Int = 1, extra: [CFString: Any] = [:]) -> URL {
        let url = folder.appending(path: "\(UUID().uuidString).\(type.preferredFilenameExtension!)")
        let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)!
        var properties: [CFString: Any] = [kCGImagePropertyOrientation: orientation, kCGImageDestinationLossyCompressionQuality: 1.0]
        properties.merge(extra) { $1 }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        precondition(CGImageDestinationFinalize(destination))
        return url
    }

    /// A PNG without its profile.
    func withoutProfile(_ url: URL) -> URL {
        let bytes = [UInt8](try! Data(contentsOf: url))
        var kept = Array(bytes[0..<8]), i = 8
        while i < bytes.count {
            let length = bytes[i..<i + 4].reduce(0) { $0 << 8 + Int($1) }
            let name = String(decoding: bytes[i + 4..<i + 8], as: UTF8.self)
            if !["iCCP", "sRGB", "gAMA", "cHRM", "cICP", "eXIf"].contains(name) { kept += bytes[i..<i + 12 + length] }
            i += 12 + length
        }
        let bare = folder.appending(path: "\(UUID().uuidString).png")
        try! Data(kept).write(to: bare)
        return bare
    }
}

func paper(_ url: URL, _ layout: LayoutKind = .borderless, _ orientation: CardOrientation = .portrait, margins: Margins = .standard,
           fit: FitMode = .fill, crop: Crop? = nil) throws -> Bitmap {
    let id = UUID()
    return try SheetRenderer.paper(Card(layout: layout, orientation: orientation, margins: margins, fit: fit, slots: [Slot(photoID: id, crop: crop)])) { _ in .init(url: url) }
}

/// The largest difference of any channel.
func distance(_ a: [Int], _ b: [Int]) -> Int { zip(a, b).map { abs($0 - $1) }.max()! }

func worst(_ a: Bitmap, _ b: Bitmap) -> Int {
    precondition(a.size == b.size)
    var worst = 0
    a.pixels.withUnsafeBufferPointer { a in b.pixels.withUnsafeBufferPointer { b in
        for i in a.indices where i % 4 != 3 { worst = max(worst, abs(Int(a[i]) - Int(b[i]))) }
    } }
    return worst
}
