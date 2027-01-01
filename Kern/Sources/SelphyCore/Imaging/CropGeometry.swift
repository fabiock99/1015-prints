import CoreGraphics
import Foundation

/// Which part of a photo lands where. Everything in whole dots; proportions are kept to within the
/// rounding of one dot.
public enum CropGeometry {
    public struct Placement: Equatable, Sendable {
        /// The part of the upright photo that is seen, in its pixels.
        public var source: PixelRect
        /// Where it goes on the paper.
        public var target: PixelRect
    }

    /// The place of a slot's photo, with the app's own crop when none was made by hand.
    public static func place(photo: PixelSize, faces: [UnitRect]?, in frame: PixelRect, crop: Crop?, fit: FitMode) -> Placement {
        place(photo: photo, in: frame, crop: crop ?? AutoCrop.crop(photo: photo, faces: faces ?? [], frame: frame), fit: fit)
    }

    /// The same for a slot of a card. `photo` and `faces` as they lie there, turned or not.
    public static func place(photo: PixelSize, faces: [UnitRect]?, in frame: PixelRect, slot: Slot, of card: Card) -> Placement {
        // In a collage of whole photos the frames already have their shapes; only the rounding to dots is cut off.
        if card.layout == .shuffle, card.fit == .whole { return place(photo: photo, in: frame, crop: .centred, fit: .fill) }
        return place(photo: photo, faces: faces, in: frame, crop: slot.crop, fit: card.fit)
    }

    public static func place(photo: PixelSize, in frame: PixelRect, crop: Crop, fit: FitMode) -> Placement {
        let photoWidth = Double(photo.width), photoHeight = Double(photo.height)
        guard fit == .fill else {
            let scale = min(Double(frame.width) / photoWidth, Double(frame.height) / photoHeight)
            let width = min(frame.width, max(1, Int((photoWidth * scale).rounded())))
            let height = min(frame.height, max(1, Int((photoHeight * scale).rounded())))
            return Placement(source: PixelRect(x: 0, y: 0, width: photo.width, height: photo.height),
                             target: PixelRect(x: frame.x + (frame.width - width) / 2, y: frame.y + (frame.height - height) / 2,
                                               width: width, height: height))
        }
        let scale = max(Double(frame.width) / photoWidth, Double(frame.height) / photoHeight) * max(1, crop.zoom)
        let width = min(photo.width, max(1, Int((Double(frame.width) / scale).rounded())))
        let height = min(photo.height, max(1, Int((Double(frame.height) / scale).rounded())))
        // Never past the edge of the photo, wherever the middle was put.
        let x = min(max(0, Int((crop.centerX * photoWidth - Double(width) / 2).rounded())), photo.width - width)
        let y = min(max(0, Int((crop.centerY * photoHeight - Double(height) / 2).rounded())), photo.height - height)
        return Placement(source: PixelRect(x: x, y: y, width: width, height: height), target: frame)
    }
}
