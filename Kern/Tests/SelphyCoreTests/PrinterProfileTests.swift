import CoreGraphics
import Foundation
import Testing
@testable import SelphyCore

/// With the measured profile, where it is installed. It must not be part of the project, so elsewhere these tests are skipped.
@Suite(.enabled(if: PrinterProfile.installed() != nil)) struct PrinterProfileTests {
    let files = Fixtures(), printer = try! PrinterProfile(url: PrinterProfile.installed()!)

    private func flat(_ c: [Int], space: CFString = CGColorSpace.sRGB) -> URL { files.save(Fixtures.image(300, 444, space: Fixtures.space(space)) { _, _ in (UInt8(c[0]), UInt8(c[1]), UInt8(c[2])) }) }
    private func numbers(_ c: [Int], _ profile: PrintProfile) throws -> [Int] {
        let id = UUID(), url = flat(c)
        return try SheetRenderer.paper(Card(layout: .borderless, orientation: .portrait, slots: [Slot(photoID: id)]), printer: printer) { _ in .init(url: url, profile: profile) }.color(500, 500)
    }
    /// L*a*b* on paper for numbers sent to the printer, read off the simulation.
    private func onPaper(_ c: [Int], strength: Double = 1) throws -> [Double] {
        var sheet = Bitmap(white: 4, 4)
        sheet.write { for i in 0..<64 where i % 4 != 3 { $0[i] = UInt8(c[i % 4]) } }
        let bytes = [UInt8](try printer.simulation(of: sheet, strength: strength).dataProvider!.data! as Data)
        let lab = CGColorSpace(labWhitePoint: [0.9642, 1, 0.8249], blackPoint: [0, 0, 0], range: [-128, 127, -128, 127])!
        return CGColor(colorSpace: Fixtures.space(CGColorSpace.displayP3), components: bytes.prefix(3).map { CGFloat($0) / 255 } + [1])!
            .converted(to: lab, intent: .relativeColorimetric, options: nil)!.components!.prefix(3).map(Double.init)
    }

    /// What the test prints showed: black is not black but dark blue, mid tones get lighter, skin paler.
    @Test func theSimulationTellsTheTruth() throws {
        let black = try onPaper([0, 0, 0]), grey = try onPaper([128, 128, 128]), skin = try onPaper([224, 172, 140]), white = try onPaper([255, 255, 255])
        #expect(abs(black[0] - 13) < 1.5 && black[2] < -8)
        #expect(grey[0] > 58)
        #expect(skin[0] > 80 && skin[2] < 21)
        #expect(white[0] > 99)
    }

    /// Real prints look less blue and less pale than the profile claims.
    @Test func whatIsShownIsMilderThanTheProfile() throws {
        let black = try onPaper([0, 0, 0], strength: PrinterProfile.usualStrength), grey = try onPaper([128, 128, 128], strength: PrinterProfile.usualStrength)
        #expect(black[0] < 4 && black[2] > -5 && black[2] < 0)
        #expect(grey[0] > 54 && grey[0] < 57)
        for c in [[0, 0, 0], [128, 128, 128], [255, 255, 255]] { #expect(try abs(onPaper(c, strength: 0)[0] - [0: 0, 128: 53.6, 255: 100][c[0]]!) < 0.6) }
    }

    @Test func theCorrectionBringsColoursClose() throws {
        for (c, wanted) in [([128, 128, 128], [53.6, 0, 0]), ([224, 172, 140], [74.7, 16.1, 23.7])] as [([Int], [Double])] {
            let plain = try onPaper(numbers(c, .neutral)), corrected = try onPaper(numbers(c, .full))
            func error(_ lab: [Double]) -> Double { zip(lab, wanted).map { ($0 - $1) * ($0 - $1) }.reduce(0, +).squareRoot() }
            #expect(error(corrected) < error(plain) * 0.6)
        }
        // The darkest neutral black.
        let black = try onPaper(numbers([0, 0, 0], .full))
        #expect(abs(black[0] - 18.3) < 1 && abs(black[2]) < 6)
    }

    @Test func numbersAreConvertedOnlyOnce() throws {
        // As ColorSync gives them for sRGB directly into the profile, perceptual.
        for (c, wanted) in [([50, 50, 50], [59, 51, 43]), ([224, 172, 140], [210, 157, 113]), ([230, 20, 30], [250, 37, 41]), ([255, 255, 255], [255, 255, 255])] {
            #expect(distance(try numbers(c, .full), wanted) <= 2, "\(c)")
        }
    }

    @Test func brightTonesLeavesShadowsAlmostAlone() throws {
        #expect(PrinterProfile.correction(atLightness: 0) == 0.2 && PrinterProfile.correction(atLightness: 15) == 0.2 && PrinterProfile.correction(atLightness: 60) == 1 && abs(PrinterProfile.correction(atLightness: 37.5) - 0.6) < 0.001)
        let dark = [30, 30, 30], bright = [224, 172, 140]
        #expect(distance(try numbers(bright, .brightTones), try numbers(bright, .full)) <= 1)
        let full = try numbers(dark, .full), mixed = try numbers(dark, .brightTones)
        for c in 0..<3 { #expect(abs(Double(mixed[c]) - (30 * 0.8 + Double(full[c]) * 0.2)) <= 1.5) }
    }

    /// Only photos are corrected: margins, writing and cut marks stay as they are.
    @Test func theMarginStaysWhite() throws {
        let id = UUID(), url = flat([60, 60, 60])
        let paper = try SheetRenderer.paper(Card(layout: .whiteBorder, orientation: .portrait, slots: [Slot(photoID: id)]), printer: printer) { _ in .init(url: url, profile: .full) }
        #expect(paper.color(5, 5) == [255, 255, 255] && paper.color(500, 500) != [60, 60, 60])
        let coloured = try SheetRenderer.paper(Card(layout: .whiteBorder, orientation: .portrait, slots: [Slot(photoID: id)], background: TextColour(red: 0.2, green: 0.4, blue: 0.6)), printer: printer) { _ in .init(url: url, profile: .full) }
        #expect(coloured.color(5, 5) == [51, 102, 153] && coloured.color(500, 500) == paper.color(500, 500))
        // Dot for dot at the place of the frame.
        let plain = try SheetRenderer.paper(Card(layout: .whiteBorder, orientation: .portrait, slots: [Slot(photoID: id)])) { _ in .init(url: url) }
        for x in 40..<60 { #expect((paper.color(x, 800) == [255, 255, 255]) == (plain.color(x, 800) == [255, 255, 255])) }
    }

    @Test func aWholeCardIsQuick() throws {
        let id = UUID(), url = files.save(Fixtures.image(1200, 1776) { x, y in (UInt8(x % 256), UInt8(y % 256), 90) })
        let card = Card(layout: .borderless, orientation: .portrait, slots: [Slot(photoID: id)])
        let time = try ContinuousClock().measure { _ = try printer.simulation(of: SheetRenderer.paper(card, printer: printer) { _ in .init(url: url, profile: .brightTones) }) }
        print("MESSUNG Druckprofil und Simulation: \(time)")
        #expect(time < .seconds(2))
    }
}

@Suite struct PrintProfileTests {
    let files = Fixtures()

    @Test func withoutTheProfileNothingIsPretended() throws {
        let url = files.save(Fixtures.image(30, 44) { _, _ in (9, 9, 9) })
        for profile in [PrintProfile.brightTones, .full] {
            #expect(throws: ImagingError.noPrinterProfile) { try SheetRenderer.paper(Card(layout: .borderless, orientation: .portrait, slots: [Slot(photoID: UUID())])) { _ in .init(url: url, profile: profile) } }
        }
    }

    @Test func screenAndOtherProfilesAreRefused() {
        for name in ["sRGB Profile.icc", "Display P3.icc"] { #expect(throws: (any Error).self) { try PrinterProfile(url: URL(filePath: "/System/Library/ColorSync/Profiles/\(name)")) } }
        #expect(PrinterProfile.installed(in: [files.folder]) == nil)
    }

    @Test func olderProjectsAreNeutral() throws {
        let photo = Photo(bookmark: nil, path: "/a.jpg", fileSize: 1, fileDate: .now, info: PhotoInfo(pixels: PixelSize(width: 3, height: 2), colour: .sRGB))
        let json = try JSONEncoder().encode(photo)
        #expect(!String(decoding: json, as: UTF8.self).contains("profile") && photo.printProfile == .neutral)
        #expect(try JSONDecoder().decode(Photo.self, from: json) == photo)
    }

    /// Colours that sRGB cannot hold stay visible in the original on the screen.
    @Test func theOriginalKeepsWideColours() throws {
        let url = files.save(Fixtures.image(300, 444, space: Fixtures.space(CGColorSpace.displayP3)) { _, _ in (255, 0, 0) }), id = UUID()
        let card = Card(layout: .borderless, orientation: .portrait, slots: [Slot(photoID: id)])
        #expect(distance(try SheetRenderer.paper(card, space: .displayP3) { _ in .init(url: url) }.color(500, 500), [255, 0, 0]) <= 1)
    }
}
