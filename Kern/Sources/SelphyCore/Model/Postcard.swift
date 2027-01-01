import Foundation

/// The Postcard and the raster the SELPHY prints it with. All numbers are measured.
public enum Postcard {
    public static let dotsPerInch = 300.0
    /// The paper in millimetres, upright.
    public static let widthMM = 100.0, heightMM = 148.0
    /// The paper in dots, upright.
    public static let paper = PixelSize(width: 1181, height: 1748)
    /// What the printer covers for a borderless print: a little more than the paper on every side.
    public static let raster = PixelSize(width: 1248, height: 1872)
    /// Where the paper's top left corner lies in the raster.
    public static let paperOrigin = PixelPoint(x: 29, y: 54)

    public static func dots(mm: Double) -> Double { mm / 25.4 * dotsPerInch }
    public static func millimetres(dots: Double) -> Double { dots / dotsPerInch * 25.4 }
}

public struct PixelSize: Equatable, Hashable, Sendable, Codable {
    public var width: Int, height: Int
    public init(width: Int, height: Int) { self.width = width; self.height = height }
    public var turned: PixelSize { PixelSize(width: height, height: width) }
    func times(_ scale: Int) -> PixelSize { PixelSize(width: width * scale, height: height * scale) }
}

public struct PixelPoint: Equatable, Hashable, Sendable, Codable {
    public var x: Int, y: Int
    public init(x: Int, y: Int) { self.x = x; self.y = y }
}

/// Whole dots, origin at the top left.
public struct PixelRect: Equatable, Hashable, Sendable, Codable {
    public var x: Int, y: Int, width: Int, height: Int
    public init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }
    public var maxX: Int { x + width }
    public var maxY: Int { y + height }
    public var size: PixelSize { PixelSize(width: width, height: height) }
    func times(_ scale: Int) -> PixelRect { PixelRect(x: x * scale, y: y * scale, width: width * scale, height: height * scale) }
}
