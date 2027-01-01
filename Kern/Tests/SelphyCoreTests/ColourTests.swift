import CoreGraphics
import Foundation
import Testing
@testable import SelphyCore

@Suite struct ColourTests {
    let files = Fixtures()

    @Test func profilesAreRecognised() throws {
        func colour(_ name: CFString) throws -> PhotoColour {
            try PhotoReader.info(of: files.save(Fixtures.image(8, 8, space: Fixtures.space(name)) { _, _ in (90, 120, 30) }, as: .tiff)).colour
        }
        #expect(try colour(CGColorSpace.sRGB) == .sRGB)
        for name in [CGColorSpace.adobeRGB1998, CGColorSpace.displayP3, CGColorSpace.rommrgb] {
            guard case .other(let label) = try colour(name) else { Issue.record("\(name) taken for sRGB"); continue }
            #expect(!label.isEmpty)
        }
    }

    @Test func aMissingProfileIsTakenAsSRGB() throws {
        let image = Fixtures.image(300, 440, space: Fixtures.space(CGColorSpace.adobeRGB1998)) { _, _ in (200, 80, 40) }
        let bare = files.withoutProfile(files.save(image))
        #expect(try PhotoReader.info(of: bare).colour == .missing)
        #expect(distance(try paper(bare).color(600, 800), [200, 80, 40]) <= 1)
    }

    @Test func aJPEGWithoutAProfileIsNoticed() throws {
        let marked = files.save(Fixtures.image(64, 64) { _, _ in (90, 90, 90) }, as: .jpeg)
        #expect(try PhotoReader.info(of: marked).colour == .sRGB)
        let bare = files.folder.appending(path: "bare.jpg")
        try #require(SheetJPEG.plain(try Data(contentsOf: marked))).write(to: bare)
        #expect(try PhotoReader.info(of: bare).colour == .missing)
    }

    /// Every dot of a photo that already has the size of the paper comes out as it went in.
    @Test func neutralLeavesSRGBAlone() throws {
        let photo = Fixtures.image(1181, 1748) { x, y in (UInt8((x * 7 + y * 3) % 256), UInt8((x * 5 + y * 11) % 256), UInt8((x + y * 2) % 256)) }
        let result = try paper(files.save(photo))
        var wrong = 0
        for y in 0..<1748 { for x in stride(from: 0, to: 1181, by: 3) {
            if distance(result.color(x, y), [(x * 7 + y * 3) % 256, (x * 5 + y * 11) % 256, (x + y * 2) % 256]) > 1 { wrong += 1 }
        } }
        #expect(wrong == 0)
    }

    @Test(arguments: [[0, 0, 0], [255, 255, 255], [128, 128, 128], [18, 18, 18], [200, 80, 40], [10, 10, 200], [0, 255, 0]])
    func flatColoursSurviveScaling(_ c: [Int]) throws {
        let photo = Fixtures.image(2000, 3000) { _, _ in (UInt8(c[0]), UInt8(c[1]), UInt8(c[2])) }
        let result = try paper(files.save(photo))
        for (x, y) in [(0, 0), (590, 870), (1180, 1747)] { #expect(distance(result.color(x, y), c) <= 1) }
    }

    /// The same colours, once in Adobe RGB and once in sRGB. Only colours sRGB holds.
    @Test func adobeRGBAndSRGBGiveTheSameSheet() throws {
        func picture(_ x: Int, _ y: Int) -> (Double, Double, Double) {
            (0.25 + 0.4 * Double(x) / 1200, 0.25 + 0.4 * Double(y) / 1800, 0.45)
        }
        func save(_ name: CFString) -> URL {
            let space = Fixtures.space(name)
            var known: [Int: (UInt8, UInt8, UInt8)] = [:]
            return files.save(Fixtures.image(1200, 1800, space: space) { x, y in
                // Steps of 60 dots, so that converting the fixture stays quick.
                let key = (y / 60) * 1000 + x / 60
                if let color = known[key] { return color }
                let (r, g, b) = picture(x / 60 * 60, y / 60 * 60)
                let c = CGColor(colorSpace: Fixtures.space(CGColorSpace.sRGB), components: [r, g, b, 1])!.converted(to: space, intent: .relativeColorimetric, options: nil)!.components!
                let color = (UInt8((c[0] * 255).rounded()), UInt8((c[1] * 255).rounded()), UInt8((c[2] * 255).rounded()))
                known[key] = color
                return color
            })
        }
        #expect(worst(try paper(save(CGColorSpace.sRGB)), try paper(save(CGColorSpace.adobeRGB1998))) <= 3)
    }

    @Test func greyAndTransparentPhotosWork() throws {
        let grey = CGContext(data: nil, width: 100, height: 148, bitsPerComponent: 8, bytesPerRow: 0, space: Fixtures.space(CGColorSpace.genericGrayGamma2_2), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        grey.setFillColor(gray: 0.5, alpha: 1); grey.fill(CGRect(x: 0, y: 0, width: 100, height: 148))
        let color = try paper(files.save(grey.makeImage()!)).color(500, 500)
        #expect(color[0] == color[1] && color[1] == color[2] && abs(color[0] - 128) <= 3)
        let clear = CGContext(data: nil, width: 100, height: 148, bitsPerComponent: 8, bytesPerRow: 0, space: Fixtures.space(CGColorSpace.sRGB), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        #expect(try paper(files.save(clear.makeImage()!)).color(500, 500) == [255, 255, 255])
    }
}
