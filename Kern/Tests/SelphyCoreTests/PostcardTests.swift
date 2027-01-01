import Testing
@testable import SelphyCore

@Suite struct PostcardTests {
    @Test func paperIsThePostcardAt300Dpi() {
        #expect(Int(Postcard.dots(mm: Postcard.widthMM).rounded()) == Postcard.paper.width)
        #expect(Int(Postcard.dots(mm: Postcard.heightMM).rounded()) == Postcard.paper.height)
    }

    @Test func paperLiesInsideTheRaster() {
        #expect(Postcard.paperOrigin.x + Postcard.paper.width <= Postcard.raster.width)
        #expect(Postcard.paperOrigin.y + Postcard.paper.height <= Postcard.raster.height)
    }
}
