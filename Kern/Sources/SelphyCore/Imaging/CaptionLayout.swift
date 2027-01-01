import CoreGraphics
import CoreText
import Foundation

/// A caption set in type, in dots of the paper. The preview and the print both draw it from here.
public struct CaptionLayout {
    private var lines: [(line: CTLine, x: Double, baseline: Double)] = []
    /// From the ascenders to the descenders, for clicking. Origin at the top left of the paper.
    public private(set) var box = CGRect.null
    /// Only what gets ink.
    public private(set) var ink = CGRect.null
    private let font: CTFont

    /// `text`: with the placeholders filled in.
    public init(_ caption: Caption, text: String, paper: PixelSize) {
        let style = caption.style, size = style.size / 72 * Postcard.dotsPerInch
        font = CTFontCreateWithName(style.font as CFString, size, nil)
        let kern = style.tracking / 1000 * size, colour = CGColor(srgbRed: style.colour.red, green: style.colour.green, blue: style.colour.blue, alpha: 1)
        var attributes: [CFString: Any] = [kCTFontAttributeName: font, kCTForegroundColorAttributeName: colour]
        // Letters set apart must not be joined.
        if kern != 0 { attributes[kCTKernAttributeName] = kern; attributes[kCTLigatureAttributeName] = 0 }

        let texts = text.components(separatedBy: .newlines), capital = CTFontGetCapHeight(font), ascent = CTFontGetAscent(font), descent = CTFontGetDescent(font)
        let height = ascent + descent + CTFontGetLeading(font)
        let anchor = caption.x * Double(paper.width), first = caption.y * Double(paper.height) + (capital - Double(texts.count - 1) * height) / 2
        for (index, text) in texts.enumerated() {
            let line = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, text as CFString, attributes as CFDictionary))
            // The space after the last letter is not part of the line.
            let width = max(0, CTLineGetTypographicBounds(line, nil, nil, nil) - (text.isEmpty ? 0 : kern))
            let x = switch style.alignment { case .left: anchor; case .center: anchor - width / 2; case .right: anchor - width }
            // On a whole dot, so that horizontal strokes are sharp.
            let baseline = (first + Double(index) * height).rounded()
            lines.append((line, x, baseline))
            box = box.union(CGRect(x: x, y: baseline - ascent, width: width, height: ascent + descent))
            let marks = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            if !marks.isNull, marks.width > 0, marks.height > 0 { ink = ink.union(CGRect(x: x + marks.minX, y: baseline - marks.maxY, width: marks.width, height: marks.height)) }
        }
    }

    /// Into a context whose unit is the dot, with the origin at the bottom left.
    public func draw(in context: CGContext, paperHeight: Int) {
        context.saveGState()
        // Plain grey edges: coloured ones are made for screens.
        context.setAllowsFontSmoothing(false); context.setShouldSmoothFonts(false); context.setShouldAntialias(true)
        context.setAllowsFontSubpixelPositioning(true); context.setShouldSubpixelPositionFonts(true)
        context.setAllowsFontSubpixelQuantization(false); context.setShouldSubpixelQuantizeFonts(false)
        context.textMatrix = .identity
        for (line, x, baseline) in lines {
            context.textPosition = CGPoint(x: x, y: Double(paperHeight) - baseline)
            CTLineDraw(line, context)
        }
        context.restoreGState()
    }

    /// The font by its name is not on this Mac; another one stands in.
    public static func isMissing(_ name: String) -> Bool { CTFontCopyPostScriptName(CTFontCreateWithName(name as CFString, 12, nil)) as String != name }

    var xHeight: Double { CTFontGetXHeight(font) }

    /// How thick the strokes are on average, in dots: twice the area divided by the outline. nil without outlines (emoji).
    var stroke: Double? {
        var area = 0.0, outline = 0.0
        for (line, _, _) in lines { for run in CTLineGetGlyphRuns(line) as! [CTRun] {
            let count = min(CTRunGetGlyphCount(run), 40)
            guard count > 0 else { continue }
            var glyphs = [CGGlyph](repeating: 0, count: count)
            CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphs)
            let used = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
            for glyph in Set(glyphs) {
                guard let path = CTFontCreatePathForGlyph(used, glyph, nil)?.normalized().flattened(threshold: 0.1) else { continue }
                var start = CGPoint.zero, last = CGPoint.zero, sum = 0.0
                func go(_ to: CGPoint) { sum += last.x * to.y - to.x * last.y; outline += hypot(to.x - last.x, to.y - last.y); last = to }
                path.applyWithBlock { element in
                    switch element.pointee.type {
                    case .moveToPoint: start = element.pointee.points[0]; last = start
                    case .addLineToPoint: go(element.pointee.points[0])
                    case .closeSubpath: go(start)
                    default: break
                    }
                }
                area += abs(sum) / 2
            }
        } }
        return outline > 0 ? 2 * area / outline : nil
    }
}

/// What may go wrong with a caption on paper.
public enum CaptionIssue: Equatable, Hashable, Sendable {
    case fontMissing, noDate, noPlace, small, thin, unseen, offPaper, nearEdge, nearCut
}

extension Card {
    /// A caption as it lies on this card; nil when there is nothing to print.
    public func layout(of caption: Caption, facts: (UUID) -> CaptionFacts?) -> CaptionLayout? {
        let text = caption.written(photo(of: caption).flatMap(facts))
        guard !text.allSatisfy(\.isWhitespace) else { return nil }
        return CaptionLayout(caption, text: text, paper: orientation.paper)
    }

    public func issues(of caption: Caption, facts: (UUID) -> CaptionFacts?) -> [CaptionIssue] {
        var issues: [CaptionIssue] = []
        let photo = photo(of: caption).flatMap(facts)
        if CaptionLayout.isMissing(caption.style.font) { issues.append(.fontMissing) }
        if caption.uses(.date), photo?[.date] == nil { issues.append(.noDate) }
        if caption.uses(.place), photo?[.place] == nil { issues.append(.noPlace) }
        guard let layout = layout(of: caption, facts: facts), !layout.ink.isNull else { return issues }
        // Below 1.1 mm for a small letter, or two dots for a stroke, the print gets blurred.
        if layout.xHeight < Postcard.dots(mm: 1.1) { issues.append(.small) }
        if let stroke = layout.stroke, stroke < 2 { issues.append(.thin) }
        if abs(caption.style.colour.lightness - paperColour.lightness) < 0.15, !zip(slots, frames).contains(where: { slot, frame in slot.photoID != nil && layout.ink.intersects(CGRect(frame)) }) { issues.append(.unseen) }
        // The paper moves up to about 1 mm in the printer.
        let paper = CGRect(x: 0, y: 0, width: orientation.paper.width, height: orientation.paper.height), ink = layout.ink, safe = Postcard.dots(mm: 1)
        if !paper.contains(ink) { issues.append(.offPaper) } else if !paper.insetBy(dx: safe, dy: safe).contains(ink) { issues.append(.nearEdge) }
        if cuts.x.contains(where: { Double($0) > ink.minX - safe && Double($0) < ink.maxX + safe }) || cuts.y.contains(where: { Double($0) > ink.minY - safe && Double($0) < ink.maxY + safe }) { issues.append(.nearCut) }
        return issues
    }

    /// Lines up a caption anew without moving it.
    public mutating func align(_ id: UUID, _ alignment: TextAlignment, facts: (UUID) -> CaptionFacts?) {
        guard let index = captions.firstIndex(where: { $0.id == id }) else { return }
        if let box = layout(of: captions[index], facts: facts)?.box {
            let x = switch alignment { case .left: box.minX; case .center: box.midX; case .right: box.maxX }
            captions[index].x = x / Double(orientation.paper.width)
        }
        captions[index].style.alignment = alignment
    }

    /// Another look for a caption; it stays where it is.
    public mutating func setStyle(_ style: CaptionStyle, of id: UUID, facts: (UUID) -> CaptionFacts?) {
        align(id, style.alignment, facts: facts)
        if let index = captions.firstIndex(where: { $0.id == id }) { captions[index].style = style }
    }
}
