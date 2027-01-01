import CoreGraphics
import Foundation
import Vision

/// A part of a photo, from 0 to 1, from the top left.
public struct UnitRect: Codable, Equatable, Sendable {
    public var x: Double, y: Double, width: Double, height: Double
    public init(x: Double, y: Double, width: Double, height: Double) { self.x = x; self.y = y; self.width = width; self.height = height }
    /// After a quarter turn clockwise.
    public var turned: UnitRect { UnitRect(x: 1 - y - height, y: x, width: height, height: width) }
}

/// The crop a photo starts with: the middle, moved only as far as needed to keep the heads.
public enum AutoCrop {
    /// Looks for faces, on this Mac only.
    public static func faces(in picture: CGImage) -> [UnitRect] {
        let request = VNDetectFaceRectanglesRequest()
        try? VNImageRequestHandler(cgImage: picture).perform([request])
        return (request.results ?? []).map { UnitRect(x: $0.boundingBox.minX, y: 1 - $0.boundingBox.maxY, width: $0.boundingBox.width, height: $0.boundingBox.height) }
    }

    public static func crop(photo: PixelSize, faces: [UnitRect], frame: PixelRect) -> Crop {
        guard let largest = faces.max(by: { $0.width * $0.height < $1.width * $1.height }) else { return .centred }
        let width = Double(photo.width), height = Double(photo.height)
        let scale = max(Double(frame.width) / width, Double(frame.height) / height)
        let seenX = Double(frame.width) / scale / width, seenY = Double(frame.height) / scale / height
        // Hair above and chin below belong to the head. Tiny faces in the background do not count.
        let heads = faces.filter { $0.height > largest.height * 0.3 }.map(head), main = head(largest)
        func middle(_ seen: Double, _ all: (Double, Double), _ one: (Double, Double)) -> Double {
            guard seen < 1 else { return 0.5 }
            let (from, to) = all.1 - all.0 <= seen ? all : one
            // The smallest move that shows it all; when even one head does not fit, its middle.
            let wanted = to - from > seen ? (from + to) / 2 : min(max(0.5, to - seen / 2), from + seen / 2)
            return min(max(wanted, seen / 2), 1 - seen / 2)
        }
        return Crop(centerX: middle(seenX, (heads.map(\.x).min()!, heads.map { $0.x + $0.width }.max()!), (main.x, main.x + main.width)),
                    centerY: middle(seenY, (heads.map(\.y).min()!, heads.map { $0.y + $0.height }.max()!), (main.y, main.y + main.height)))
    }

    private static func head(_ face: UnitRect) -> UnitRect {
        let top = max(0, face.y - face.height * 0.45), bottom = min(1, face.y + face.height * 1.2)
        let left = max(0, face.x - face.width * 0.15), right = min(1, face.x + face.width * 1.15)
        return UnitRect(x: left, y: top, width: right - left, height: bottom - top)
    }
}
