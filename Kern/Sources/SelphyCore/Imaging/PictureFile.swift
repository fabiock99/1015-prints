import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A card as a picture to keep or to pass on. Not the file for the SELPHY, that is `SheetJPEG`: this one shows
/// the card as it is looked at, carries its sRGB profile, and is never corrected for the printer.
public enum PictureFile {
    public enum Format: String, CaseIterable, Sendable {
        case jpg, png
        var type: UTType { self == .jpg ? .jpeg : .png }
    }

    public enum Size: String, CaseIterable, Sendable {
        /// The dots of the print.
        case print
        /// Twice as many each way, good for 20 x 30 cm.
        case large
        var scale: Int { self == .print ? 1 : 2 }
        /// Of an upright card.
        public var pixels: PixelSize { Postcard.paper.times(scale) }
    }

    public static func data(of card: Card, size: Size, as format: Format, photo: (UUID) throws -> SheetRenderer.Source) throws -> Data {
        let picture = try SheetRenderer.paper(card, scale: size.scale) { id in
            var source = try photo(id)
            // Made for the inks of the SELPHY, wrong everywhere else.
            source.setting = .plain
            return source
        }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, format.type.identifier as CFString, 1, nil) else { throw ImagingError.outOfMemory }
        CGImageDestinationAddImage(destination, try picture.cgImage(), [kCGImageDestinationLossyCompressionQuality: 1.0, kCGImagePropertyDPIWidth: Postcard.dotsPerInch, kCGImagePropertyDPIHeight: Postcard.dotsPerInch] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ImagingError.outOfMemory }
        return format == .jpg ? try withProfile(data as Data) : data as Data
    }

    /// macOS only notes "sRGB" in the EXIF data of a JPEG, which some programs overlook. The profile itself goes in instead,
    /// right after the header.
    private static func withProfile(_ data: Data) throws -> Data {
        guard let plain = SheetJPEG.plain(data), let profile = CGColorSpace(name: CGColorSpace.sRGB)?.copyICCData() as Data?, profile.count < 65_000 else { throw ImagingError.badJPEG }
        let length = profile.count + 16, header = 20
        return plain.prefix(header) + [0xFF, 0xE2, UInt8(length >> 8), UInt8(length & 255)] + Data("ICC_PROFILE\0".utf8) + [1, 1] + profile + plain.dropFirst(header)
    }

    /// Never replaces a file: if the name is taken, a number is added. Returns where it went.
    public static func save(_ data: Data, named name: String, as format: Format, in folder: URL) throws -> URL {
        let name = name.replacing(/[\/:]/, with: "-"), files = FileManager.default
        // Finished first, then moved: nothing half written is ever left behind. Moving fails when the name is taken.
        let draft = files.temporaryDirectory.appending(path: "\(UUID().uuidString).\(format.rawValue)")
        defer { try? files.removeItem(at: draft) }
        try data.write(to: draft)
        for number in 1... {
            let url = folder.appending(path: "\(name)\(number == 1 ? "" : " \(number)").\(format.rawValue)")
            do { try files.moveItem(at: draft, to: url); return url } catch CocoaError.fileWriteFileExists {}
        }
        throw CocoaError(.fileWriteUnknown)
    }
}

extension Card {
    /// The photos that have fewer pixels than they would fill at this size. They are enlarged and look softer.
    public func photosTooSmall(for size: PictureFile.Size, photo: (UUID) -> Photo?) -> Set<UUID> {
        Set(zip(slots, frames).compactMap { slot, frame in
            guard let id = slot.photoID, let photo = photo(id)?.seen(in: slot) else { return nil }
            let place = CropGeometry.place(photo: photo.info.pixels, faces: photo.faces, in: frame.times(size.scale), slot: slot, of: self)
            // A few dots less are not seen.
            return Double(place.source.width) < Double(place.target.width) * 0.95 ? id : nil
        })
    }
}
