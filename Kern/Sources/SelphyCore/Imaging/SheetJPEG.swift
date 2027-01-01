import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The file the printer gets: baseline JPEG, best quality, 4:4:4, 300 dpi, no profile. The printer reads every
/// file as sRGB, and this is the kind that was measured on paper.
public enum SheetJPEG {
    public static func encode(_ sheet: Bitmap) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { throw ImagingError.outOfMemory }
        CGImageDestinationAddImage(destination, try sheet.cgImage(), [kCGImageDestinationLossyCompressionQuality: 1.0] as CFDictionary)
        guard CGImageDestinationFinalize(destination), let plain = plain(data as Data) else { throw ImagingError.badJPEG }
        // Never hand on a sheet the printer would enlarge or blur.
        guard let frame = frame(of: plain), frame.size == sheet.size, frame.isFullColour, frame.isBaseline else { throw ImagingError.badJPEG }
        return plain
    }

    /// The last look before a file goes to the printer.
    public static func isSheet(_ data: Data) -> Bool {
        guard let frame = frame(of: data) else { return false }
        return frame.size == Postcard.raster && frame.isFullColour && frame.isBaseline && !hasProfile(data)
    }

    /// Only a JFIF header at 300 dpi in place of all metadata; the picture is not touched.
    /// Adapted from selphyC1500print, MIT, (c) 2026 Michele Spinolo, see LICENSES/.
    static func plain(_ data: Data) -> Data? {
        let bytes = [UInt8](data)
        guard bytes.count > 4, bytes[0] == 0xFF, bytes[1] == 0xD8 else { return nil }
        var plain: [UInt8] = [0xFF, 0xD8, 0xFF, 0xE0, 0, 16, 0x4A, 0x46, 0x49, 0x46, 0, 1, 1, 1, 0x01, 0x2C, 0x01, 0x2C, 0, 0]
        var index = 2
        while index + 4 <= bytes.count, bytes[index] == 0xFF {
            let marker = bytes[index + 1]
            let end = index + 2 + Int(bytes[index + 2]) << 8 + Int(bytes[index + 3])
            guard end <= bytes.count else { return nil }
            if marker == 0xDA { return Data(plain + bytes[index...]) }
            let isMetadata = (0xE0...0xEF).contains(marker) || marker == 0xFE
            if !isMetadata { plain += bytes[index..<end] }
            index = end
        }
        return nil
    }

    /// Whether a JPEG carries a colour profile. Reads only the headers in front of the picture.
    static func hasProfile(_ data: Data) -> Bool {
        var index = data.startIndex + 2
        while index + 18 < data.endIndex, data[index] == 0xFF {
            let marker = data[index + 1]
            if marker == 0xDA { return false }
            if marker == 0xE2, data[(index + 4)..<(index + 15)].elementsEqual("ICC_PROFILE".utf8) { return true }
            index += 2 + Int(data[index + 2]) << 8 + Int(data[index + 3])
        }
        return false
    }

    struct Frame { var size: PixelSize, isFullColour: Bool, isBaseline: Bool }

    /// Reads the header of the picture: its size and whether every dot has its own colour.
    static func frame(of data: Data) -> Frame? {
        let bytes = [UInt8](data)
        var index = 2
        while index + 10 < bytes.count, bytes[index] == 0xFF {
            let marker = bytes[index + 1]
            if (0xC0...0xC2).contains(marker) {
                let height = Int(bytes[index + 5]) << 8 + Int(bytes[index + 6]), width = Int(bytes[index + 7]) << 8 + Int(bytes[index + 8])
                let count = Int(bytes[index + 9])
                guard index + 10 + count * 3 <= bytes.count else { return nil }
                let sampling = (0..<count).map { bytes[index + 11 + $0 * 3] }
                return Frame(size: PixelSize(width: width, height: height), isFullColour: count == 3 && sampling.allSatisfy { $0 == 0x11 }, isBaseline: marker == 0xC0)
            }
            index += 2 + Int(bytes[index + 2]) << 8 + Int(bytes[index + 3])
        }
        return nil
    }
}
