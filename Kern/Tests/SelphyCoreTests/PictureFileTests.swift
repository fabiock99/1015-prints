import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import SelphyCore

@Suite struct PictureFileTests {
    let files = Fixtures()

    private func properties(_ data: Data) -> [CFString: Any] { CGImageSourceCopyPropertiesAtIndex(CGImageSourceCreateWithData(data as CFData, nil)!, 0, nil) as! [CFString: Any] }
    private func picture(_ data: Data) -> CGImage { CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithData(data as CFData, nil)!, 0, nil)! }

    @Test(arguments: PictureFile.Format.allCases, PictureFile.Size.allCases)
    func carriesItsSizeAndItsProfile(_ format: PictureFile.Format, _ size: PictureFile.Size) throws {
        let url = files.save(Fixtures.image(600, 400) { _, _ in (200, 40, 90) }), id = UUID()
        for orientation in [CardOrientation.portrait, .landscape] {
            let data = try PictureFile.data(of: Card(layout: .borderless, orientation: orientation, slots: [Slot(photoID: id)]), size: size, as: format) { _ in .init(url: url) }
            let facts = properties(data), pixels = orientation == .portrait ? size.pixels : size.pixels.turned
            #expect(facts[kCGImagePropertyPixelWidth] as? Int == pixels.width && facts[kCGImagePropertyPixelHeight] as? Int == pixels.height)
            #expect((facts[kCGImagePropertyProfileName] as? String)?.contains("sRGB") == true)
            #expect(facts[kCGImagePropertyDPIWidth] as? Double == 300)
            #expect(facts[kCGImagePropertyHasAlpha] as? Bool != true)
            if format == .jpg { #expect(SheetJPEG.hasProfile(data) && SheetJPEG.frame(of: data)?.isFullColour == true && picture(data).colorSpace?.name == CGColorSpace.sRGB) }
        }
    }

    @Test func thePNGIsThePaperDotForDot() throws {
        let url = files.save(Fixtures.image(1181, 1748) { x, y in (UInt8(x % 256), UInt8(y % 256), 77) }), id = UUID()
        let card = Card(layout: .whiteBorder, orientation: .portrait, slots: [Slot(photoID: id)])
        let image = picture(try PictureFile.data(of: card, size: .print, as: .png) { _ in .init(url: url) })
        var read = Bitmap(white: image.width, image.height)
        try read.draw { $0.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height)) }
        #expect(worst(read, try SheetRenderer.paper(card) { _ in .init(url: url) }) == 0)
    }

    @Test func printProfilesAreLeftOut() throws {
        let url = files.save(Fixtures.image(600, 900) { _, _ in (120, 90, 60) }), id = UUID(), card = Card(layout: .borderless, orientation: .portrait, slots: [Slot(photoID: id)])
        // Would throw without the printer's colours if the profile were used.
        #expect(try PictureFile.data(of: card, size: .print, as: .png) { _ in .init(url: url, profile: .full) } == PictureFile.data(of: card, size: .print, as: .png) { _ in .init(url: url) })
    }

    /// Made smaller again, the large picture is the small one: borders, photos, writing and marks grow alike.
    @Test(arguments: LayoutKind.allCases) func theLargeOneShowsTheSame(_ layout: LayoutKind) throws {
        let url = files.save(Fixtures.image(600, 800) { x, y in (UInt8(x * 255 / 600), UInt8(y * 255 / 800), 90) }), id = UUID()
        var card = Card(layout: layout, orientation: layout.orientation ?? .portrait, slots: (0..<min(layout.slotCount, 6)).map { _ in Slot(photoID: id) })
        if layout == .shuffle { card.tiling = .plain(card.slots.map { _ in 0.75 }) }
        card.hasCutMarks = true
        card.captions = [Caption(text: "Hello")]
        let small = try SheetRenderer.paper(card) { _ in .init(url: url) }, large = try SheetRenderer.paper(card, scale: 2) { _ in .init(url: url) }
        #expect(large.size == small.size.times(2))
        var far = 0
        for y in stride(from: 1, to: small.height, by: 7) { for x in stride(from: 1, to: small.width, by: 7) {
            let four = [large.color(2 * x, 2 * y), large.color(2 * x + 1, 2 * y), large.color(2 * x, 2 * y + 1), large.color(2 * x + 1, 2 * y + 1)]
            let mean = (0..<3).map { i in four.reduce(0) { $0 + $1[i] } / 4 }
            if distance(mean, small.color(x, y)) > 40 { far += 1 }
        } }
        // Only edges of letters may differ.
        #expect(far < 12, "\(layout): \(far)")
    }

    @Test func neverReplacesAFile() throws {
        let folder = files.folder.appending(path: "out"); try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let first = try PictureFile.save(Data("one".utf8), named: "A/B:C", as: .jpg, in: folder), second = try PictureFile.save(Data("two".utf8), named: "A/B:C", as: .jpg, in: folder)
        #expect(first.lastPathComponent == "A-B-C.jpg" && second.lastPathComponent == "A-B-C 2.jpg")
        #expect(try String(contentsOf: first, encoding: .utf8) == "one" && String(contentsOf: second, encoding: .utf8) == "two")
        #expect(throws: (any Error).self) { try PictureFile.save(Data(), named: "x", as: .png, in: folder.appending(path: "missing")) }
    }

    @Test func tellsWhichPhotosAreTooSmall() {
        func photo(_ width: Int, _ height: Int) -> Photo { Photo(bookmark: nil, path: "/x.jpg", fileSize: 0, fileDate: .now, info: PhotoInfo(pixels: PixelSize(width: width, height: height), colour: .sRGB)) }
        let id = UUID()
        func small(_ photo: Photo, _ layout: LayoutKind, _ size: PictureFile.Size) -> Bool { !Card(layout: layout, orientation: .portrait, slots: [Slot(photoID: id)]).photosTooSmall(for: size) { _ in photo }.isEmpty }
        #expect(!small(photo(4000, 6000), .borderless, .large))
        #expect(small(photo(1480, 2220), .borderless, .large) && !small(photo(1480, 2220), .borderless, .print))
        #expect(!small(photo(1480, 2220), .grid2x2, .large))
        #expect(small(photo(800, 1200), .borderless, .print))
    }
}
