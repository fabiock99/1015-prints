import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// What the numbers of a photo mean.
public enum PhotoColour: Codable, Equatable, Sendable {
    case sRGB
    /// No profile in the file: taken as sRGB.
    case missing
    /// Any other profile, by its name. Converted when printing.
    case other(String)
}

public struct PhotoInfo: Codable, Equatable, Sendable {
    /// Upright, as the photo is looked at.
    public var pixels: PixelSize
    public var colour: PhotoColour
    public var taken: Date?
    /// Only what the file says (IPTC): never looked up from GPS.
    public var place: String?
    public init(pixels: PixelSize, colour: PhotoColour, taken: Date? = nil, place: String? = nil) {
        self.pixels = pixels; self.colour = colour; self.taken = taken; self.place = place
    }
}

/// Reads photos. Originals are only ever opened for reading.
public enum PhotoReader {
    public static let types: [UTType] = [.jpeg, .png, .tiff, .heic, .heif]

    private static func source(_ url: URL) throws -> CGImageSource {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let name = CGImageSourceGetType(source) as String? else { throw ImagingError.unreadable }
        guard let type = UTType(name), types.contains(where: type.conforms) else { throw ImagingError.unsupportedFormat }
        return source
    }

    public static func info(of url: URL) throws -> PhotoInfo {
        let source = try source(url)
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int,
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary) else { throw ImagingError.unreadable }
        let size = PixelSize(width: width, height: height)
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
        let iptc = properties[kCGImagePropertyIPTCDictionary] as? [CFString: Any]
        return PhotoInfo(pixels: orientation(properties).swapsSides ? size.turned : size,
                         colour: isUnmarkedJPEG(url, source: source, exif: exif) ? .missing : colour(of: image, properties: properties),
                         taken: (exif?[kCGImagePropertyExifDateTimeOriginal] as? String).flatMap(date),
                         place: iptc?[kCGImagePropertyIPTCCity] as? String)
    }

    /// A small upright picture for lists, in sRGB.
    public static func thumbnail(of url: URL, longSide: Int) throws -> CGImage {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: longSide, kCGImageSourceShouldCacheImmediately: true]
        guard let image = CGImageSourceCreateThumbnailAtIndex(try source(url), 0, options as CFDictionary) else { throw ImagingError.unreadable }
        return image
    }

    /// The photo as stored, with the meaning of its numbers settled, and how it must be turned.
    static func image(at url: URL) throws -> (image: CGImage, orientation: CGImagePropertyOrientation) {
        let source = try source(url)
        guard let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { throw ImagingError.unreadable }
        let known = colour(of: image, properties: properties) == .missing && image.colorSpace?.model == .rgb
            ? image.copy(colorSpace: Bitmap.Space.sRGB.cgSpace) ?? image : image
        return (known, orientation(properties))
    }

    private static func orientation(_ properties: [CFString: Any]) -> CGImagePropertyOrientation {
        (properties[kCGImagePropertyOrientation] as? UInt32).flatMap(CGImagePropertyOrientation.init) ?? .up
    }

    private static func colour(of image: CGImage, properties: [CFString: Any]) -> PhotoColour {
        guard let name = properties[kCGImagePropertyProfileName] as? String, let space = image.colorSpace else { return .missing }
        return isSRGB(space) ? .sRGB : .other(name)
    }

    /// ImageIO calls a JPEG without a profile "sRGB". The camera may still have said so in the EXIF data
    /// (ColorSpace 1); otherwise nobody did, and that is worth telling.
    private static func isUnmarkedJPEG(_ url: URL, source: CGImageSource, exif: [CFString: Any]?) -> Bool {
        guard CGImageSourceGetType(source) as String? == UTType.jpeg.identifier, exif?[kCGImagePropertyExifColorSpace] as? Int != 1,
              let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return false }
        return !SheetJPEG.hasProfile(data)
    }

    /// By what the profile does, not by its name: there are many sRGB profiles with many names.
    static func isSRGB(_ space: CGColorSpace) -> Bool {
        guard space.model == .rgb else { return false }
        let samples: [[CGFloat]] = [[1, 0, 0], [0, 1, 0], [0, 0, 1], [0.5, 0.5, 0.5], [0.2, 0.2, 0.2], [0.8, 0.4, 0.2]]
        let reference = CGColorSpace(name: CGColorSpace.extendedSRGB)!
        return samples.allSatisfy { sample in
            guard let color = CGColor(colorSpace: space, components: sample + [1])?.converted(to: reference, intent: .relativeColorimetric, options: nil),
                  let found = color.components else { return false }
            return zip(sample, found).allSatisfy { abs($0 - $1) < 0.012 }
        }
    }

    private static func date(_ text: String) -> Date? {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return format.date(from: text)
    }
}

extension CGImagePropertyOrientation {
    /// The same, and then a quarter turn clockwise.
    var turnedClockwise: CGImagePropertyOrientation {
        switch self {
        case .up: .right
        case .right: .down
        case .down: .left
        case .left: .up
        case .upMirrored: .rightMirrored
        case .rightMirrored: .downMirrored
        case .downMirrored: .leftMirrored
        case .leftMirrored: .upMirrored
        }
    }

    var swapsSides: Bool { [.left, .leftMirrored, .right, .rightMirrored].contains(self) }

    /// Maps the stored photo, drawn in its own rectangle, to the upright one. Core Graphics coordinates.
    func transform(stored width: CGFloat, _ height: CGFloat) -> CGAffineTransform {
        switch self {
        case .up: .identity
        case .upMirrored: CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: width, ty: 0)
        case .down: CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: width, ty: height)
        case .downMirrored: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: height)
        case .leftMirrored: CGAffineTransform(a: 0, b: -1, c: -1, d: 0, tx: height, ty: width)
        case .right: CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: width)
        case .rightMirrored: CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0)
        case .left: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: height, ty: 0)
        }
    }
}
