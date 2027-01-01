import CoreGraphics
import Foundation

/// A card becomes a sheet. The preview shows `paper`, the printer gets `sheet`: the same dots.
public enum SheetRenderer {
    /// Easy to see on this background, not hard black on white.
    public static func cutMarkGrey(on background: TextColour) -> UInt8 {
        switch background.lightness { case ..<0.15, 0.75...: 120; case 0.45...: 30; default: 225 }
    }

    /// A photo of a card: its file, and what is known about it.
    public struct Source: Equatable, Sendable {
        public var url: URL, faces: [UnitRect]?, facts: CaptionFacts, setting: PrintSetting
        public init(url: URL, photo: Photo) { self.url = url; faces = photo.faces; facts = photo.facts; setting = photo.setting }
        init(url: URL, faces: [UnitRect]? = nil, facts: CaptionFacts? = nil, profile: PrintProfile = .neutral, adjustment: PrintAdjustment = .init()) { self.url = url; self.faces = faces; setting = PrintSetting(profile, adjustment); self.facts = facts ?? CaptionFacts(name: url.lastPathComponent) }
    }

    /// The card as it is looked at, 1181 x 1748 dots or lying. `printer` is needed as soon as a photo is to be corrected;
    /// without it nothing is printed, rather than silently something else. `space`: anything but sRGB is for the screen only.
    /// `placed` hears where on the paper each photo went.
    /// `scale` 2: everything twice as large, for a file that is not printed here. The photos are scaled anew from their originals.
    /// `cache`: for a preview that is made again and again.
    public static func paper(_ card: Card, scale: Int = 1, printer: PrinterProfile? = nil, space: Bitmap.Space = .sRGB, cache: PhotoCache? = nil, placed: (PixelRect) -> Void = { _ in }, photo: (UUID) throws -> Source) throws -> Bitmap {
        let size = card.orientation.paper.times(scale)
        var paper = Bitmap(white: size.width, size.height, space: space)
        if let background = card.background, background != .white {
            try paper.draw { context in
                context.setFillColor(CGColor(srgbRed: background.red, green: background.green, blue: background.blue, alpha: 1))
                context.fill(CGRect(x: 0, y: 0, width: size.width, height: size.height))
            }
        }
        for (slot, frame) in zip(card.slots, card.frames.map { $0.times(scale) }) {
            guard let id = slot.photoID else { continue }
            try autoreleasepool {
                let source = try photo(id)
                let (image, own) = try PhotoReader.image(at: source.url), orientation = slot.isTurned ? own.turnedClockwise : own
                let stored = PixelSize(width: image.width, height: image.height)
                let place = CropGeometry.place(photo: orientation.swapsSides ? stored.turned : stored, faces: slot.isTurned ? source.faces?.map(\.turned) : source.faces, in: frame, slot: slot, of: card)
                placed(place.target)
                if let cache, space == .sRGB {
                    let profile = source.setting.profile, size = place.target.size
                    let numbers = try cache.numbers(.init(url: source.url, orientation: orientation.rawValue, part: place.source, size: size, profile: profile, printer: profile == .neutral ? nil : printer.map(ObjectIdentifier.init))) {
                        try PrinterProfile.numbers(of: PhotoScaler.render(image, orientation: orientation, part: place.source, to: size), as: profile, for: printer)
                    }
                    paper.paste(try PrinterProfile.finish(numbers, size.width, size.height, with: source.setting.adjustment), x: place.target.x, y: place.target.y)
                    return
                }
                let dots = try PhotoScaler.render(image, orientation: orientation, part: place.source, to: place.target.size)
                if source.setting != .plain {
                    // Changes by hand work without the measured colours, the profiles do not.
                    guard space == .sRGB, printer != nil || source.setting.profile == .neutral else { throw ImagingError.noPrinterProfile }
                    paper.paste(try PrinterProfile.prepare(dots, as: source.setting, for: printer), x: place.target.x, y: place.target.y)
                    return
                }
                try paper.draw { context in
                    context.interpolationQuality = .none
                    context.setRenderingIntent(.relativeColorimetric)
                    context.draw(dots, in: CGRect(x: place.target.x, y: size.height - place.target.maxY, width: place.target.width, height: place.target.height))
                }
            }
        }
        cache?.tidy()
        // Writing is set on the finished photos: no colour profile will ever change it.
        let writing = try card.captions.compactMap { caption in try card.layout(of: caption, facts: card.photo(of: caption).map { id in let facts = try photo(id).facts; return { _ in facts } } ?? { _ in nil }) }
        if !writing.isEmpty { try paper.draw { context in
            context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
            for layout in writing { layout.draw(in: context, paperHeight: card.orientation.paper.height) }
        } }
        let grey = cutMarkGrey(on: card.paperColour)
        for mark in card.cutMarks { paper.fill(mark.times(scale), grey: grey) }
        return paper
    }

    /// The paper laid into the printer's raster, its edges continued over what lies outside the paper.
    /// White edges stay white that way, and coloured ones reach the end of the sheet: there is one path for all layouts.
    public static func sheet(from paper: Bitmap, origin: PixelPoint = Postcard.paperOrigin) -> Bitmap {
        let upright = paper.width > paper.height ? paper.turnedClockwise() : paper
        precondition(upright.size == Postcard.paper)
        var sheet = Bitmap(white: Postcard.raster.width, Postcard.raster.height)
        sheet.paste(upright, x: origin.x, y: origin.y)
        sheet.continueEdges(of: PixelRect(x: origin.x, y: origin.y, width: upright.width, height: upright.height))
        return sheet
    }
}
