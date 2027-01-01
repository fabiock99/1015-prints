import Foundation
import Testing
@testable import SelphyCore

@Suite struct MeasureTests {
    @Test func aShiftMovesWholeDots() {
        #expect(PaperShift.none.origin == Postcard.paperOrigin)
        #expect(PaperShift(x: 0.3, y: -0.1).origin == PixelPoint(x: 33, y: 53))
        // The picture must never leave the raster, however wrong the numbers are.
        for shift in [PaperShift(x: 9, y: 9), PaperShift(x: -9, y: -9)] {
            #expect(shift.origin.x >= 0 && shift.origin.y >= 0 && shift.origin.x + Postcard.paper.width <= Postcard.raster.width && shift.origin.y + Postcard.paper.height <= Postcard.raster.height)
        }
    }

    @Test func readingsAreCorrected() {
        // The picture sits 0.6 mm too far right and 0.4 mm too high.
        let first = PaperShift.none.corrected(left: 5.6, right: 4.4, top: 4.6, bottom: 5.4)
        #expect(first == PaperShift(x: -0.6, y: 0.4) && first.label.replacing(",", with: ".") == "0.6 mm to the left. 0.4 mm down")
        #expect(first.corrected(left: 5, right: 5, top: 5, bottom: 5) == first)
        #expect(PaperShift.none.label == "none")
    }

    /// What the rulers say at the edge of the paper is the distance to the frame, on every side.
    @Test func theRulersTellTheTruth() throws {
        for shift in [PaperShift.none, PaperShift(x: 0.8, y: -1.2)] {
            let sheet = try MeasureSheet.sheet(shift), origin = shift.origin, inset = Int(Postcard.dots(mm: 5).rounded())
            #expect(sheet.size == Postcard.raster)
            let left = origin.x + inset, top = origin.y + inset
            #expect(sheet.color(left, 900) == [0, 0, 0] && sheet.color(left - 1, 700) == [255, 255, 255])
            #expect(sheet.color(600, top) == [0, 0, 0] && sheet.color(origin.x + 200, top - 1) == [255, 255, 255])
            #expect(sheet.color(origin.x + Postcard.paper.width - inset - 1, 900) == [0, 0, 0] && sheet.color(origin.x + 200, origin.y + Postcard.paper.height - inset - 1) == [0, 0, 0])
            // Step 5 lies exactly on the edge of the paper.
            let row = (0..<Postcard.raster.height).filter { sheet.color(origin.x, $0) == [0, 0, 0] }
            #expect(row.count == Int(Postcard.dots(mm: 2.2).rounded()), "\(row.count)")
        }
        #expect(SheetJPEG.isSheet(try SheetJPEG.encode(MeasureSheet.sheet())))
    }

    @Test func cardsMoveWithTheCorrection() {
        var paper = Bitmap(white: Postcard.paper.width, Postcard.paper.height)
        paper.fill(PixelRect(x: 100, y: 100, width: 1, height: 1), grey: 0)
        let origin = PaperShift(x: 1, y: 1).origin
        #expect(SheetRenderer.sheet(from: paper, origin: origin).color(origin.x + 100, origin.y + 100) == [0, 0, 0] && origin == PixelPoint(x: 41, y: 66))
    }

    @Test func onlyAFinishedSheetIsASheet() throws {
        #expect(!SheetJPEG.isSheet(Data([1])))
        #expect(!SheetJPEG.isSheet(try SheetJPEG.encode(Bitmap(white: Postcard.paper.width, Postcard.paper.height))))
    }
}
