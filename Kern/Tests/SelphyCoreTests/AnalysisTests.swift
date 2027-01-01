import CoreGraphics
import Foundation
import Testing
@testable import SelphyCore

@Suite struct AnalysisTests {
    private func sheet(_ c: [Int]) throws -> Bitmap {
        var sheet = Bitmap(white: 40, 40, space: .displayP3)
        try sheet.draw { $0.setFillColor(CGColor(srgbRed: Double(c[0]) / 255, green: Double(c[1]) / 255, blue: Double(c[2]) / 255, alpha: 1)); $0.fill(CGRect(x: 0, y: 0, width: 40, height: 40)) }
        return sheet
    }
    private let all = [PixelRect(x: 0, y: 0, width: 40, height: 40)]

    @Test func darkIsMeasuredByLightness() throws {
        // sRGB 34 is L* 13.2, 30 is 11.3.
        for (grey, isDark) in [(0, true), (30, true), (38, false), (128, false)] {
            #expect(try PrintAnalysis(sheet([grey, grey, grey]), photos: all, printer: nil).darkShare() == (isDark ? 1 : 0), "\(grey)")
        }
        #expect(try PrintAnalysis(sheet([38, 38, 38]), photos: all, printer: nil).darkShare(below: 20) == 1)
        for l in [Float(5), 13, 50, 100] { #expect(abs(PrintAnalysis.grey(ofLightness: l) - [5: 17.1, 13: 34.1, 50: 118.9, 100: 255][l]!) < 1.2, "\(l) \(PrintAnalysis.grey(ofLightness: l))") }
    }

    /// The white margin says nothing about the photo.
    @Test func onlyPhotosCount() throws {
        let analysis = try PrintAnalysis(sheet([0, 0, 0]), photos: [PixelRect(x: 0, y: 0, width: 20, height: 40)], printer: nil)
        #expect(analysis.darkShare() == 1 && analysis.width == 20)
        let marks = try #require(analysis.marks(darkBelow: 13, unprintable: false)), bytes = [UInt8](marks.dataProvider!.data! as Data)
        #expect(Array(bytes[0..<4]) == PrintAnalysis.darkMark + [255] && Array(bytes[(15 * 4)..<(16 * 4)]) == [0, 0, 0, 0])
        #expect(analysis.marks(darkBelow: nil, unprintable: false) == nil)
        #expect(try PrintAnalysis(sheet([0, 0, 0]), photos: [], printer: nil).darkShare() == 0)
        // Photos may reach over the edge of the paper.
        #expect(try PrintAnalysis(sheet([0, 0, 0]), photos: [PixelRect(x: -9, y: -9, width: 90, height: 90)], printer: nil).darkShare() == 1)
    }

    @Test func theHistogramShowsWhereTheTonesLie() throws {
        let histogram = try PrintAnalysis(sheet([200, 100, 50]), photos: all, printer: nil).histogram
        for (row, value) in [(histogram.red, 200), (histogram.green, 100), (histogram.blue, 50)] {
            #expect(row.count == 256 && row.indices.filter { row[$0] > 0 }.allSatisfy { abs($0 - value) <= 2 } && row.contains { $0 > 0 }, "\(value)")
        }
    }

    @Test func thePlacesOfPhotosAreTold() throws {
        let files = Fixtures(), url = files.save(Fixtures.image(300, 444) { _, _ in (9, 9, 9) }), id = UUID()
        var card = Card(layout: .whiteBorder, orientation: .portrait, slots: [Slot(photoID: id)]), rects: [PixelRect] = []
        _ = try SheetRenderer.paper(card, placed: { rects.append($0) }) { _ in .init(url: url) }
        #expect(rects == card.frames)
        card.slots = [Slot(photoID: nil)]; rects = []
        _ = try SheetRenderer.paper(card, placed: { rects.append($0) }) { _ in .init(url: url) }
        #expect(rects.isEmpty)
    }

    @Test(.enabled(if: PrinterProfile.installed() != nil)) func whatThePrinterCannotDoIsMarked() throws {
        let printer = try PrinterProfile(url: PrinterProfile.installed()!)
        for (c, isLost) in [([255, 0, 0], true), ([0, 0, 255], true), ([0, 255, 0], true), ([255, 0, 255], true),
                            ([224, 172, 140], false), ([255, 255, 255], false), ([128, 128, 128], false), ([0, 0, 0], false), ([25, 25, 28], false), ([120, 90, 60], false), ([140, 160, 185], false)] {
            #expect(try PrintAnalysis(sheet(c), photos: all, printer: printer).unprintableShare == (isLost ? 1 : 0), "\(c)")
        }
        #expect(try PrintAnalysis(sheet([255, 0, 0]), photos: all, printer: nil).unprintableShare == nil)
        let big = Bitmap(white: Postcard.paper.width, Postcard.paper.height, space: .displayP3)
        let time = try ContinuousClock().measure { _ = try PrintAnalysis(big, photos: [PixelRect(x: 0, y: 0, width: big.width, height: big.height)], printer: printer).marks(darkBelow: 13, unprintable: true) }
        print("MESSUNG Analyse einer Karte: \(time)")
        #expect(time < .seconds(1.5))
    }
}
