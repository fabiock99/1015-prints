import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import SelphyCore

@Suite struct SheetTests {
    let files = Fixtures()
    func black(_ width: Int = 400, _ height: Int = 600) -> URL { files.save(Fixtures.image(width, height) { _, _ in (0, 0, 0) }) }

    @Test(arguments: [CardOrientation.portrait, .landscape], [2.0, 4.0, 7.5])
    func whiteBorderIsExactToTheDot(_ orientation: CardOrientation, _ mm: Double) throws {
        let paper = try paper(orientation == .portrait ? black() : black(600, 400), .whiteBorder, orientation, margins: Margins(outer: mm))
        #expect(paper.size == orientation.paper)
        let edge = Int((mm / 25.4 * 300).rounded()), midX = paper.width / 2, midY = paper.height / 2
        for (inside, outside) in [((edge, midY), (edge - 1, midY)), ((paper.width - 1 - edge, midY), (paper.width - edge, midY)),
                                  ((midX, edge), (midX, edge - 1)), ((midX, paper.height - 1 - edge), (midX, paper.height - edge))] {
            #expect(distance(paper.color(inside.0, inside.1), [0, 0, 0]) <= 1)
            #expect(paper.color(outside.0, outside.1) == [255, 255, 255])
        }
    }

    @Test func sheetHasThePrintersSizeAndThePaperInItsPlace() throws {
        let photo = files.save(Fixtures.image(1181, 1748) { x, y in (UInt8(x % 256), UInt8(y % 256), 77) })
        let paper = try paper(photo), sheet = SheetRenderer.sheet(from: paper)
        #expect(sheet.size == PixelSize(width: 1248, height: 1872))
        #expect(sheet.cropped(to: PixelRect(x: 29, y: 54, width: 1181, height: 1748)) == paper)
        // Outside the paper its edge goes on, corners too.
        #expect(sheet.color(0, 0) == paper.color(0, 0))
        #expect(sheet.color(1247, 1871) == paper.color(1180, 1747))
        #expect(sheet.color(0, 54 + 900) == paper.color(0, 900))
        #expect(sheet.color(29 + 700, 1871) == paper.color(700, 1747))
    }

    @Test func aWhiteBorderStaysWhiteOutsideThePaper() throws {
        let sheet = SheetRenderer.sheet(from: try paper(black(), .whiteBorder))
        for (x, y) in [(0, 0), (1247, 0), (0, 1871), (1247, 1871), (620, 0), (0, 900)] { #expect(sheet.color(x, y) == [255, 255, 255]) }
    }

    @Test func aLyingCardIsTurnedClockwise() throws {
        let photo = files.save(Fixtures.image(1748, 1181) { x, y in x < 100 && y < 100 ? (255, 0, 0) : (0, 0, 255) })
        let sheet = SheetRenderer.sheet(from: try paper(photo, .borderless, .landscape))
        // The top left corner of the card is at the top right of the sheet.
        #expect(distance(sheet.color(29 + 1181 - 20, 54 + 20), [255, 0, 0]) <= 2)
        #expect(distance(sheet.color(29 + 20, 54 + 20), [0, 0, 255]) <= 2)
    }

    @Test func nothingIsEverStretched() {
        for photo in [PixelSize(width: 6000, height: 4000), .init(width: 4000, height: 6000), .init(width: 4032, height: 3024), .init(width: 5000, height: 1000), .init(width: 800, height: 800)] {
            for fit in [FitMode.fill, .whole] { for zoom in [1.0, 1.7, 4] { for orientation in [CardOrientation.portrait, .landscape] { for layout in LayoutKind.allCases {
                let card = Card(layout: layout, orientation: layout.orientation ?? orientation, slots: [])
                for frame in card.frames {
                    let place = CropGeometry.place(photo: photo, in: frame, crop: Crop(zoom: zoom, centerX: 0.1, centerY: 0.9), fit: fit)
                    let across = Double(place.target.width) / Double(place.source.width), down = Double(place.target.height) / Double(place.source.height)
                    // At most the rounding of one dot.
                    #expect(abs(across / down - 1) < 1.1 / Double(min(place.source.width, place.source.height, place.target.width, place.target.height)))
                    #expect(place.source.x >= 0 && place.source.y >= 0 && place.source.maxX <= photo.width && place.source.maxY <= photo.height)
                    #expect(place.target.x >= frame.x && place.target.y >= frame.y && place.target.maxX <= frame.maxX && place.target.maxY <= frame.maxY)
                }
            } } } }
        }
    }

    @Test func wholeShowsEverythingAndLeavesTheRestWhite() throws {
        let paper = try paper(black(600, 600), .whiteBorder, fit: .whole)
        #expect(distance(paper.color(590, 874), [0, 0, 0]) <= 1)
        #expect(paper.color(590, 200) == [255, 255, 255])
    }

    /// Against the way ImageIO itself turns a photo.
    @Test(arguments: 1...8) func orientationIsFollowed(_ orientation: Int) throws {
        let photo = Fixtures.image(300, 200) { x, y in
            switch (x < 150, y < 100) { case (true, true): (255, 0, 0); case (false, true): (0, 255, 0); case (true, false): (0, 0, 255); default: (255, 255, 0) }
        }
        let url = files.save(photo, as: .tiff, orientation: orientation)
        let upright = try PhotoReader.thumbnail(of: url, longSide: 300)
        #expect(try PhotoReader.info(of: url).pixels == PixelSize(width: upright.width, height: upright.height))
        var reference = Bitmap(white: upright.width, upright.height)
        try reference.draw { $0.draw(upright, in: CGRect(x: 0, y: 0, width: upright.width, height: upright.height)) }
        let lying = upright.width > upright.height, paper = try paper(url, .borderless, lying ? .landscape : .portrait)
        for (fx, fy) in [(0.25, 0.25), (0.75, 0.25), (0.25, 0.75), (0.75, 0.75)] {
            #expect(distance(paper.color(Int(fx * Double(paper.width)), Int(fy * Double(paper.height))),
                             reference.color(Int(fx * Double(upright.width)), Int(fy * Double(upright.height)))) <= 3)
        }
    }

    @Test(arguments: [UTType.jpeg, .png, .tiff, .heic]) func allFormatsAreRead(_ type: UTType) throws {
        let url = files.save(Fixtures.image(600, 888) { _, _ in (180, 120, 60) }, as: type)
        #expect(try PhotoReader.info(of: url).pixels == PixelSize(width: 600, height: 888))
        #expect(distance(try paper(url).color(500, 500), [180, 120, 60]) <= 3)
    }

    @Test func jpegIsWhatThePrinterTakes() throws {
        let photo = files.save(Fixtures.image(1181, 1748) { x, y in (x / 2 + y / 2) % 2 == 0 ? (255, 0, 0) : (0, 0, 255) })
        let sheet = SheetRenderer.sheet(from: try paper(photo)), data = try SheetJPEG.encode(sheet)
        let frame = try #require(SheetJPEG.frame(of: data))
        #expect(frame.size == Postcard.raster && frame.isFullColour && frame.isBaseline)
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        #expect(properties[kCGImagePropertyDPIWidth] as? Double == 300)
        #expect(!SheetJPEG.hasProfile(data))
        var back = Bitmap(white: 1248, 1872)
        try back.draw { $0.draw(CGImageSourceCreateImageAtIndex(source, 0, nil)!, in: CGRect(x: 0, y: 0, width: 1248, height: 1872)) }
        #expect(worst(back, sheet) <= 6)
    }

    @Test func theOriginalIsNotTouched() throws {
        let url = black()
        let before = SHA256.hash(data: try Data(contentsOf: url)), date = try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        _ = try SheetJPEG.encode(SheetRenderer.sheet(from: try paper(url, .whiteBorder)))
        #expect(SHA256.hash(data: try Data(contentsOf: url)) == before)
        #expect(try URL(filePath: url.path).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate == date)
    }

    @Test func aPhotoOf24MegapixelsIsQuick() throws {
        let url = files.save(Fixtures.image(4000, 6000, space: Fixtures.space(CGColorSpace.adobeRGB1998)) { x, y in (UInt8(x % 251), UInt8(y % 241), UInt8((x + y) % 239)) }, as: .jpeg)
        let start = ContinuousClock.now
        _ = try SheetJPEG.encode(SheetRenderer.sheet(from: try paper(url)))
        let time = start.duration(to: .now)
        print("MESSUNG 24 MP bis fertiges JPEG: \(time)")
        #expect(time < .seconds(5))
    }
}
