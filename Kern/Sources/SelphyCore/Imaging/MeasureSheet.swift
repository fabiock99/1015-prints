import CoreGraphics
import CoreText
import Foundation

/// How far the picture is moved on the paper, in millimetres, looking at an upright card. Every printer lies a little
/// differently. Rounded to whole dots when a sheet is made: anything finer would blur it.
public struct PaperShift: Codable, Equatable, Sendable {
    /// To the right and downwards.
    public var x: Double, y: Double
    public static let none = PaperShift(x: 0, y: 0)
    /// As far as the printer's raster reaches over the paper on every side.
    public static let limit = 2.4

    public init(x: Double, y: Double) {
        func tenth(_ value: Double) -> Double { let near = (min(max(value, -Self.limit), Self.limit) * 10).rounded() / 10; return near == 0 ? 0 : near }
        self.x = tenth(x); self.y = tenth(y)
    }

    /// Where the paper's corner lies in the raster.
    public var origin: PixelPoint {
        PixelPoint(x: Postcard.paperOrigin.x + Int(Postcard.dots(mm: x).rounded()), y: Postcard.paperOrigin.y + Int(Postcard.dots(mm: y).rounded()))
    }

    /// What was read off a measuring sheet that was printed with this shift: the distances from the frame to the edges.
    public func corrected(left: Double, right: Double, top: Double, bottom: Double) -> PaperShift {
        PaperShift(x: x - (left - right) / 2, y: y - (top - bottom) / 2)
    }
}

/// A sheet that shows how the paper lies in the printer: a frame five millimetres inside the paper, and rulers that count
/// from the frame outwards. The number at the paper's edge is the distance, without a ruler in the hand.
public enum MeasureSheet {
    public static let frame = 5.0

    /// The whole raster, also what should fall outside the paper: only that way can a shift be seen.
    public static func sheet(_ shift: PaperShift = .none) throws -> Bitmap {
        let raster = Postcard.raster, paper = Postcard.paper, origin = shift.origin
        var sheet = Bitmap(white: raster.width, raster.height)
        func dots(_ mm: Double) -> Int { Int(Postcard.dots(mm: mm).rounded()) }
        let inset = dots(frame), line = 3
        let left = origin.x + inset, top = origin.y + inset, right = origin.x + paper.width - inset, bottom = origin.y + paper.height - inset
        // The outer edge of the line is what counts.
        sheet.fill(PixelRect(x: left, y: top, width: right - left, height: line), grey: 0)
        sheet.fill(PixelRect(x: left, y: bottom - line, width: right - left, height: line), grey: 0)
        sheet.fill(PixelRect(x: left, y: top, width: line, height: bottom - top), grey: 0)
        sheet.fill(PixelRect(x: right - line, y: top, width: line, height: bottom - top), grey: 0)

        let middleX = (left + right) / 2, middleY = (top + bottom) / 2, thin = 2
        var labels: [(text: String, x: Int, y: Int)] = []
        // One step to the side for every half millimetre: a staircase that can be read at the edge of the paper.
        for half in 1...14 {
            let mm = Double(half) / 2, out = dots(mm), step = dots(2.6), long = half.isMultiple(of: 2) ? dots(2.2) : dots(1.3)
            let along = (half - 7) * step - step / 2
            sheet.fill(PixelRect(x: middleX + along, y: top - out, width: long, height: thin), grey: 0)
            sheet.fill(PixelRect(x: middleX + along, y: bottom + out - thin, width: long, height: thin), grey: 0)
            sheet.fill(PixelRect(x: left - out, y: middleY + along, width: thin, height: long), grey: 0)
            sheet.fill(PixelRect(x: right + out - thin, y: middleY + along, width: thin, height: long), grey: 0)
            guard half.isMultiple(of: 2) else { continue }
            // Inside the frame, next to its step: they can never be cut off.
            let text = "\(half / 2)", centre = along + long / 2
            labels += [(text, middleX + centre, top + dots(3)), (text, middleX + centre, bottom - dots(3)), (text, left + dots(3), middleY + centre), (text, right - dots(3), middleY + centre)]
        }

        // Greys from black to white: they show how the printer draws shadows, to compare with the preview.
        let steps = 11, width = (dots(70)) / steps, height = dots(12), greyX = middleX - steps * width / 2, greyY = middleY + dots(32)
        sheet.fill(PixelRect(x: greyX - 2, y: greyY - 2, width: steps * width + 4, height: height + 4), grey: 0)
        for step in 0..<steps { sheet.fill(PixelRect(x: greyX + step * width, y: greyY, width: width, height: height), grey: UInt8((Double(step) * 25.5).rounded())) }

        try sheet.draw { context in
            func write(_ text: String, size mm: Double, x: Double, y: Double, isBold: Bool = false) {
                let font = CTFontCreateUIFontForLanguage(isBold ? .emphasizedSystem : .system, Postcard.dots(mm: mm), nil)!
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
                    .init(kCTFontAttributeName as String): font, .init(kCTForegroundColorAttributeName as String): CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)]))
                let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
                context.textPosition = CGPoint(x: x - bounds.midX, y: Double(raster.height) - y - bounds.midY)
                CTLineDraw(line, context)
            }
            for label in labels { write(label.text, size: 2.6, x: Double(label.x), y: Double(label.y)) }
            let x = Double(middleX), y = Double(middleY)
            func below(_ mm: Double) -> Double { y + Postcard.dots(mm: mm) }
            write("▲", size: 7, x: x, y: below(-48))
            write("top", size: 4, x: x, y: below(-41), isBold: true)
            write("Test Chart", size: 6.5, x: x, y: below(-26), isBold: true)
            write("Which line is the last one before the paper edge?", size: 2.7, x: x, y: below(-15))
            write("Long lines are full millimeters, short ones are halves.", size: 2.7, x: x, y: below(-10))
            write("5 on every side means the paper sits just right.", size: 2.7, x: x, y: below(-5))
            write("Read the left, right, top and bottom edge", size: 2.7, x: x, y: below(4))
            write("and enter the values in the settings.", size: 2.7, x: x, y: below(9))
            write(shift == .none ? "Printed without correction" : "Printed with correction: \(shift.label)", size: 2.2, x: x, y: below(18))
            write("Black to white, to compare with the print preview", size: 2.2, x: x, y: below(29))
        }
        return sheet
    }
}

extension PaperShift {
    /// "0.3 mm to the right, 0.1 mm up"
    public var label: String {
        func part(_ value: Double, _ plus: String, _ minus: String) -> String? {
            value == 0 ? nil : abs(value).formatted(.number.precision(.fractionLength(1))) + " mm " + (value > 0 ? plus : minus)
        }
        let parts = [part(x, "to the right", "to the left"), part(y, "down", "up")].compactMap(\.self)
        return parts.isEmpty ? "none" : parts.joined(separator: ", ")
    }
}
