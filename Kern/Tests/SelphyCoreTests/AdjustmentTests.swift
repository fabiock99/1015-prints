import CoreGraphics
import Foundation
import Testing
@testable import SelphyCore

/// None of these need the measured profile: changes by hand work without it.
@Suite struct AdjustmentTests {
    let files = Fixtures()

    private func changed(_ c: [Int], _ adjustment: PrintAdjustment) -> [Int] {
        var numbers = (c + [0]).map { UInt16($0 * 257) }
        adjustment.apply(to: &numbers)
        return numbers.prefix(3).map { Int((Double($0) / 257).rounded()) }
    }

    @Test func eachSliderMovesItsOwnTones() {
        let dark = [45, 45, 50], bright = [215, 212, 210]
        let warm = changed(dark, .init(shadowWarmth: 1)), cool = changed(dark, .init(shadowWarmth: -1))
        #expect(warm[2] < dark[2] - 8 && warm[0] > dark[0] && cool[2] > dark[2] + 8 && cool[0] < dark[0])
        #expect(changed(dark, .init(shadowBrightness: 1)).allSatisfy { $0 > 55 } && changed(dark, .init(shadowBrightness: -1)).allSatisfy { $0 < 38 })
        #expect(distance(changed(bright, .init(shadowWarmth: 1, shadowBrightness: 1)), bright) == 0)
        #expect(changed(bright, .init(lightWarmth: 1))[2] < bright[2] - 8 && changed(bright, .init(lightBrightness: -1)).allSatisfy { $0 < 205 })
        #expect(distance(changed(dark, .init(lightWarmth: 1, lightBrightness: 1)), dark) == 0)
    }

    /// Black keeps its depth, and paper without ink stays without.
    @Test func blackAndWhiteStay() {
        for value in [-1.0, 1] {
            let all = PrintAdjustment(shadowWarmth: value, shadowBrightness: value, lightWarmth: value, lightBrightness: value)
            #expect(changed([255, 255, 255], all) == [255, 255, 255])
            #expect(changed([0, 0, 0], .init(shadowBrightness: value)) == [0, 0, 0])
        }
    }

    /// Lighter stays lighter: no edges or reversed tones in a smooth sky, whatever is set.
    @Test func greysKeepTheirOrder() {
        for a in [-1.0, 0, 1] { for b in [-1.0, 0, 1] { for warmth in [-1.0, 0, 1] {
            let greens = (0...255).map { changed([$0, $0, $0], .init(shadowWarmth: warmth, shadowBrightness: a, lightWarmth: -warmth, lightBrightness: b))[1] }
            #expect(zip(greens, greens.dropFirst()).allSatisfy { $0 <= $1 && $1 - $0 <= 5 }, "\(a) \(b) \(warmth)")
        } } }
    }

    @Test func nothingSetChangesNothing() throws {
        #expect(changed([12, 200, 99], .init()) == [12, 200, 99])
        let photo = Photo(bookmark: nil, path: "/a.jpg", fileSize: 1, fileDate: .now, info: PhotoInfo(pixels: PixelSize(width: 3, height: 2), colour: .sRGB))
        #expect(photo.setting == .plain)
        var tuned = photo; tuned.setting = PrintSetting(.brightTones, .init(shadowWarmth: 0.3))
        #expect(try JSONDecoder().decode(Photo.self, from: JSONEncoder().encode(tuned)) == tuned)
        tuned.setting = .plain
        #expect(tuned == photo)
    }

    /// Only the photo, only for the printer, and without the measured profile.
    @Test func onlyThePhotoOnTheSheetIsChanged() throws {
        let url = files.save(Fixtures.image(300, 444) { _, _ in (45, 45, 50) }), id = UUID(), tune = PrintAdjustment(shadowWarmth: 1)
        let card = Card(layout: .whiteBorder, orientation: .portrait, slots: [Slot(photoID: id)], background: TextColour(red: 0.2, green: 0.2, blue: 0.2))
        let plain = try SheetRenderer.paper(card) { _ in .init(url: url) }, tuned = try SheetRenderer.paper(card) { _ in .init(url: url, adjustment: tune) }
        #expect(distance(plain.color(500, 500), [45, 45, 50]) <= 1)
        #expect(distance(tuned.color(500, 500), changed([45, 45, 50], tune)) <= 1)
        #expect(tuned.color(5, 5) == plain.color(5, 5))
        #expect(throws: (any Error).self) { try SheetRenderer.paper(card, space: .displayP3) { _ in .init(url: url, adjustment: tune) } }
        #expect(try PictureFile.data(of: card, size: .print, as: .png) { _ in .init(url: url, adjustment: tune) } == PictureFile.data(of: card, size: .print, as: .png) { _ in .init(url: url) })
    }

    /// The preview that follows the sliders takes short cuts, but it shows the dots that get printed.
    @Test func thePreviewThatKeepsUpIsTheSheet() throws {
        let url = files.save(Fixtures.image(900, 1200) { x, y in (UInt8(x * 255 / 900), UInt8(y * 255 / 1200), 60) }), ids = [UUID(), UUID()], cache = PhotoCache(), printer = PrinterProfile.installed().flatMap { try? PrinterProfile(url: $0) }
        let card = Card(layout: .grid1x2, orientation: .portrait, slots: [Slot(photoID: ids[0]), Slot(photoID: ids[1], crop: Crop(zoom: 1.5))])
        for (profile, warmth) in [(PrintProfile.neutral, 0.0), (.neutral, 0.4), (.neutral, -1), (.brightTones, 0.4), (.full, 0), (.neutral, 0)] where printer != nil || profile == .neutral {
            func source(_ id: UUID) -> SheetRenderer.Source { .init(url: url, profile: profile, adjustment: id == ids[0] ? .init(shadowWarmth: warmth) : .init()) }
            let printed = try SheetRenderer.paper(card, printer: printer, photo: source), seen = try SheetRenderer.paper(card, printer: printer, cache: cache, photo: source)
            // Only what is not prepared at all takes another way to its 8 bits.
            #expect(worst(printed, seen) <= (profile == .neutral ? 1 : 0), "\(profile) \(warmth)")
        }
    }

    @Test func aWholeCardIsQuick() {
        var numbers = (0..<(1181 * 1748 * 4)).map { UInt16(truncatingIfNeeded: $0 &* 40503) }
        let time = ContinuousClock().measure { PrintAdjustment(shadowWarmth: 0.5, lightBrightness: 0.5).apply(to: &numbers) }
        print("MESSUNG Feinabstimmung einer Karte: \(time)")
        #expect(time < .seconds(1))
    }
}
