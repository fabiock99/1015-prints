import Accelerate
import CoreGraphics
import Foundation

/// Finished dots: 8 bits, sRGB numbers unless said otherwise, four bytes per dot (R, G, B, unused).
public struct Bitmap: Equatable, Sendable {
    public let width: Int, height: Int
    public private(set) var pixels: [UInt8]

    /// Only sheets for the screen are ever anything but sRGB.
    public enum Space: Sendable {
        case sRGB, displayP3
        var cgSpace: CGColorSpace { CGColorSpace(name: self == .sRGB ? CGColorSpace.sRGB : CGColorSpace.displayP3)! }
    }
    public let space: Space

    static let info = CGImageAlphaInfo.noneSkipLast.rawValue

    public init(white width: Int, _ height: Int, space: Space = .sRGB) {
        self.width = width; self.height = height; self.space = space
        pixels = [UInt8](repeating: 255, count: width * height * 4)
    }

    public var size: PixelSize { PixelSize(width: width, height: height) }

    public func color(_ x: Int, _ y: Int) -> [Int] {
        let i = (y * width + x) * 4
        return [Int(pixels[i]), Int(pixels[i + 1]), Int(pixels[i + 2])]
    }

    /// Dot by dot, four bytes each.
    mutating func write(_ body: (UnsafeMutableBufferPointer<UInt8>) -> Void) { pixels.withUnsafeMutableBufferPointer { body($0) } }

    /// Draws with Core Graphics; the origin is at the bottom left, as always there.
    mutating func draw(_ body: (CGContext) throws -> Void) throws {
        let width = self.width, height = self.height, space = self.space.cgSpace
        try pixels.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: space, bitmapInfo: Self.info) else { throw ImagingError.outOfMemory }
            try body(context)
        }
    }

    /// Copies another bitmap dot for dot; what lies outside is left out.
    mutating func paste(_ other: Bitmap, x: Int, y: Int) {
        let x0 = max(0, x), x1 = min(width, x + other.width), y0 = max(0, y), y1 = min(height, y + other.height)
        guard x0 < x1, y0 < y1 else { return }
        let width = self.width
        pixels.withUnsafeMutableBytes { target in
            other.pixels.withUnsafeBytes { source in
                for row in y0..<y1 {
                    memcpy(target.baseAddress! + (row * width + x0) * 4,
                           source.baseAddress! + ((row - y) * other.width + (x0 - x)) * 4, (x1 - x0) * 4)
                }
            }
        }
    }

    mutating func fill(_ rect: PixelRect, grey: UInt8) {
        for y in max(0, rect.y)..<min(height, rect.maxY) { for x in max(0, rect.x)..<min(width, rect.maxX) {
            let i = (y * width + x) * 4
            pixels[i] = grey; pixels[i + 1] = grey; pixels[i + 2] = grey
        } }
    }

    /// Part of the bitmap, dot for dot.
    public func cropped(to rect: PixelRect) -> Bitmap {
        var part = Bitmap(white: rect.width, rect.height, space: space)
        part.paste(self, x: -rect.x, y: -rect.y)
        return part
    }

    /// A quarter turn clockwise, dot for dot.
    public func turnedClockwise() -> Bitmap {
        var turned = Bitmap(white: height, width, space: space)
        let width = self.width, height = self.height
        pixels.withUnsafeBytes { source in
            turned.pixels.withUnsafeMutableBytes { target in
                var from = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: source.baseAddress!), height: vImagePixelCount(height),
                                         width: vImagePixelCount(width), rowBytes: width * 4)
                var to = vImage_Buffer(data: target.baseAddress!, height: vImagePixelCount(width), width: vImagePixelCount(height), rowBytes: height * 4)
                var white: [UInt8] = [255, 255, 255, 255]
                vImageRotate90_ARGB8888(&from, &to, UInt8(kRotate90DegreesClockwise), &white, vImage_Flags(kvImageNoFlags))
            }
        }
        return turned
    }

    /// Repeats the outermost dots of `rect` out to the edges of the bitmap.
    mutating func continueEdges(of rect: PixelRect) {
        let width = self.width, height = self.height
        pixels.withUnsafeMutableBytes { bytes in
            let dots = bytes.bindMemory(to: UInt32.self)
            for y in rect.y..<rect.maxY {
                let row = y * width
                for x in 0..<rect.x { dots[row + x] = dots[row + rect.x] }
                for x in rect.maxX..<width { dots[row + x] = dots[row + rect.maxX - 1] }
            }
            // The rows after the sides, so that the corners are continued too.
            let start = bytes.baseAddress!
            for y in 0..<rect.y { memcpy(start + y * width * 4, start + rect.y * width * 4, width * 4) }
            for y in rect.maxY..<height { memcpy(start + y * width * 4, start + (rect.maxY - 1) * width * 4, width * 4) }
        }
    }

    public func cgImage() throws -> CGImage {
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                                  space: space.cgSpace, bitmapInfo: CGBitmapInfo(rawValue: Self.info), provider: provider,
                                  decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { throw ImagingError.outOfMemory }
        return image
    }
}

public enum ImagingError: Error, Equatable {
    case unreadable, unsupportedFormat, outOfMemory, badJPEG
    /// A photo is to be corrected, but the measured colours of the printer are not there.
    case noPrinterProfile
}
