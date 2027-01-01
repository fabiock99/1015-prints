@preconcurrency import ColorSync
import CoreGraphics
import Foundation

/// What will be lost on paper, found out from the original colours of a card. It only looks: nothing that is printed
/// ever depends on it. Margins, background and empty fields are left out, or the white paper would drown the photos.
public struct PrintAnalysis: Sendable {
    /// The darkest the CP1500 gets on paper, measured (L*). Everything darker runs together.
    public static let darkest = 13.0
    /// From here on a colour looks clearly different on paper (Delta E 94).
    static let visible: Float = 5
    /// Every second dot is enough to look at.
    static let step = 2

    /// 256 steps each, the largest is 1.
    public struct Histogram: Equatable, Sendable { public var red: [Double], green: [Double], blue: [Double], light: [Double] }

    public let width: Int, height: Int
    public let histogram: Histogram
    /// How much of the photos the printer cannot match, 0...1. Nil: the measured colours of the printer are not there.
    public let unprintableShare: Double?

    /// L* of every looked at dot; below zero: no photo there.
    private let lightness: [Float]
    private let isUnprintable: [Bool]
    private let count: Int

    /// `original`: the card in Display P3, so that colours outside sRGB are still there. `photos`: where on it the photos lie.
    public init(_ original: Bitmap, photos: [PixelRect], printer: PrinterProfile?) throws {
        precondition(original.space == .displayP3)
        let step = Self.step, width = original.width / step, height = original.height / step
        self.width = width; self.height = height
        var isPhoto = [Bool](repeating: false, count: width * height)
        for rect in photos { for y in max(0, rect.y / step)..<max(0, min(height, rect.maxY / step)) { for x in max(0, rect.x / step)..<max(0, min(width, rect.maxX / step)) { isPhoto[y * width + x] = true } } }
        var dots = [UInt16](repeating: 65535, count: width * height * 4)
        original.pixels.withUnsafeBufferPointer { from in
            for y in 0..<height { for x in 0..<width { for c in 0..<3 { dots[(y * width + x) * 4 + c] = UInt16(from[(y * step * original.width + x * step) * 4 + c]) * 257 } } }
        }
        let screen = PrinterProfile.named(kColorSyncDisplayP3Profile)
        let lab = try PrinterProfile.convert(dots, width, height, from: screen, to: PrinterProfile.named(kColorSyncGenericLabProfile), intent: kColorSyncRenderingIntentRelative)
        let plain = try PrinterProfile.convert(dots, width, height, from: screen, to: PrinterProfile.named(kColorSyncSRGBProfile), intent: kColorSyncRenderingIntentRelative)
        let paper = try printer?.closest(to: dots, width, height)

        var lightness = [Float](repeating: -1, count: width * height), isUnprintable = [Bool](repeating: false, count: width * height)
        var counts = [[Double]](repeating: [Double](repeating: 0, count: 256), count: 4), count = 0, lost = 0
        for i in 0..<(width * height) where isPhoto[i] {
            count += 1
            let (l, a, b) = Self.values(lab, i)
            lightness[i] = l
            for c in 0..<3 { counts[c][Int(plain[i * 4 + c] >> 8)] += 1 }
            // The grey of the same lightness, so that the curve lies on the same scale as the colours.
            counts[3][min(255, max(0, Int(Self.grey(ofLightness: l).rounded())))] += 1
            if let paper {
                let (pl, pa, pb) = Self.values(paper, i), chroma = (a * a + b * b).squareRoot()
                // A black that is not black enough is the other warning.
                if l < 20, chroma < 10 { continue }
                let dl = l < 20 && pl > l ? 0 : l - pl, dc = chroma - (pa * pa + pb * pb).squareRoot(), da = a - pa, db = b - pb
                let dh = max(0, da * da + db * db - dc * dc), sc = 1 + 0.045 * chroma, sh = 1 + 0.015 * chroma
                if dl * dl + dc * dc / (sc * sc) + dh / (sh * sh) > Self.visible * Self.visible { isUnprintable[i] = true; lost += 1 }
            }
        }
        self.lightness = lightness; self.isUnprintable = isUnprintable; self.count = count
        unprintableShare = printer == nil ? nil : count == 0 ? 0 : Double(lost) / Double(count)
        histogram = Self.scaled(counts)
    }

    /// Of the photos, 0...1.
    public func darkShare(below limit: Double = darkest) -> Double { count == 0 ? 0 : Double(lightness.count { $0 >= 0 && $0 < Float(limit) }) / Double(count) }

    /// Coloured spots to lay over the card, clear everywhere else. Nil: nothing is to be shown.
    public func marks(darkBelow limit: Double?, unprintable: Bool) -> CGImage? {
        guard limit != nil || unprintable else { return nil }
        let limit = Float(limit ?? -1)
        var dots = [UInt32](repeating: 0, count: width * height)
        for i in dots.indices {
            if unprintable, isUnprintable[i] { dots[i] = Self.packed(Self.unprintableMark) } else if lightness[i] >= 0, lightness[i] < limit { dots[i] = Self.packed(Self.darkMark) }
        }
        let data = dots.withUnsafeBytes { Data($0) }
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: Bitmap.Space.sRGB.cgSpace,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    /// Colours that hardly occur in photos: red, green, blue.
    public static let darkMark: [UInt8] = [40, 120, 255], unprintableMark: [UInt8] = [255, 0, 200]
    private static func packed(_ c: [UInt8]) -> UInt32 { UInt32(c[0]) | UInt32(c[1]) << 8 | UInt32(c[2]) << 16 | 0xFF00_0000 }

    // MARK: Numbers

    private static func values(_ lab: [UInt16], _ i: Int) -> (Float, Float, Float) { (Float(lab[i * 4]) / 655.35, Float(lab[i * 4 + 1]) / 257 - 128, Float(lab[i * 4 + 2]) / 257 - 128) }

    /// The number a grey of this lightness has in sRGB, 0...255.
    public static func grey(ofLightness l: Float) -> Float {
        let y = l > 8 ? powf((l + 16) / 116, 3) : l / 903.3
        return 255 * (y <= 0.0031308 ? 12.92 * y : 1.055 * powf(y, 1 / 2.4) - 0.055)
    }

    /// A few steps are smoothed, and one lonely peak (a black or white edge) must not flatten all the rest.
    private static func scaled(_ counts: [[Double]]) -> Histogram {
        let smooth = counts.map { row in row.indices.map { i in let part = row[max(0, i - 1)...min(255, i + 1)]; return part.reduce(0, +) / Double(part.count) } }
        let all = smooth.flatMap { $0[3...252] }.sorted(), top = max(1, all[Int(Double(all.count - 1) * 0.995)])
        let rows = smooth.map { $0.map { min(1, $0 / top) } }
        return Histogram(red: rows[0], green: rows[1], blue: rows[2], light: rows[3])
    }
}
