import Accelerate
import CoreGraphics
import Foundation

/// From the original to the dots of its frame: converted once from its own profile, scaled once.
///
/// In between the photo is in linear light with floating point numbers, where colours outside sRGB keep their
/// value (below 0 or above 1). Only the last step rounds to 8 bits and cuts off what sRGB cannot hold.
enum PhotoScaler {
    private static let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
    private static let float16 = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue
    private static let float32 = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder32Little.rawValue

    static func render(_ image: CGImage, orientation: CGImagePropertyOrientation, part: PixelRect, to size: PixelSize) throws -> CGImage {
        // 1. The part that is seen, upright, dot for dot, in linear light.
        let halves = try Data.filled(part.width * part.height * 8) { bytes in
            guard let context = CGContext(data: bytes, width: part.width, height: part.height, bitsPerComponent: 16, bytesPerRow: part.width * 8,
                                          space: linear, bitmapInfo: float16) else { throw ImagingError.outOfMemory }
            context.setFillColor(CGColor(colorSpace: linear, components: [1, 1, 1, 1])!)
            context.fill(CGRect(x: 0, y: 0, width: part.width, height: part.height))
            context.interpolationQuality = .none
            context.setRenderingIntent(.relativeColorimetric)
            let uprightHeight = orientation.swapsSides ? image.width : image.height
            context.translateBy(x: CGFloat(-part.x), y: CGFloat(part.maxY - uprightHeight))
            context.concatenate(orientation.transform(stored: CGFloat(image.width), CGFloat(image.height)))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        // 2. Scaled once, Lanczos.
        let scaled = try Data.filled(size.width * size.height * 16) { target in
            try halves.withUnsafeBytes { source in
                var from = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: source.baseAddress!), height: vImagePixelCount(part.height),
                                         width: vImagePixelCount(part.width), rowBytes: part.width * 8)
                var small = try vImage_Buffer(width: size.width, height: size.height, bitsPerPixel: 64)
                defer { small.free() }
                let error = vImageScale_ARGB16F(&from, &small, nil, vImage_Flags(kvImageHighQualityResampling | kvImageEdgeExtend))
                guard error == kvImageNoError else { throw ImagingError.outOfMemory }
                var row16 = vImage_Buffer(data: small.data, height: small.height, width: small.width * 4, rowBytes: small.rowBytes)
                var row32 = vImage_Buffer(data: target, height: small.height, width: small.width * 4, rowBytes: size.width * 16)
                vImageConvert_Planar16FtoPlanarF(&row16, &row32, vImage_Flags(kvImageNoFlags))
            }
        }
        guard let provider = CGDataProvider(data: scaled as CFData),
              let result = CGImage(width: size.width, height: size.height, bitsPerComponent: 32, bitsPerPixel: 128, bytesPerRow: size.width * 16,
                                   space: linear, bitmapInfo: CGBitmapInfo(rawValue: float32), provider: provider, decode: nil,
                                   shouldInterpolate: false, intent: .relativeColorimetric) else { throw ImagingError.outOfMemory }
        return result
    }
}

private extension Data {
    static func filled(_ count: Int, _ body: (UnsafeMutableRawPointer) throws -> Void) throws -> Data {
        guard let memory = calloc(count, 1) else { throw ImagingError.outOfMemory }
        do { try body(memory) } catch { free(memory); throw error }
        return Data(bytesNoCopy: memory, count: count, deallocator: .free)
    }
}
