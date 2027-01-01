import CoreGraphics
import Foundation
import Testing
@testable import SelphyCore

@Suite struct CaptionTests {
    let files = Fixtures()
    let nobody: (UUID) -> CaptionFacts? = { _ in nil }

    private func grey() -> URL { files.save(Fixtures.image(300, 440) { _, _ in (128, 128, 128) }) }
    private func card(_ layout: LayoutKind, _ orientation: CardOrientation = .portrait, _ captions: [Caption]) -> Card {
        Card(layout: layout, orientation: orientation, slots: (0..<layout.slotCount).map { _ in Slot(photoID: UUID()) }, captions: captions)
    }
    private func card(_ layout: LayoutKind, _ captions: [Caption]) -> Card { card(layout, .portrait, captions) }
    /// Everything on the sheet that is darker or lighter than grey, white and what is between them.
    private func marks(_ sheet: Bitmap, where isInk: (Int) -> Bool) -> CGRect {
        var found = CGRect.null
        for y in 0..<sheet.height { for x in 0..<sheet.width where isInk(sheet.color(x, y)[0]) { found = found.union(CGRect(x: x, y: y, width: 1, height: 1)) } }
        return found
    }

    @Test(arguments: TextAlignment.allCases) func theSheetHasTheTextWhereTheLayoutSaysSo(_ alignment: TextAlignment) throws {
        let caption = Caption(text: "Anna & Tom\nHl", style: .init(size: 20, alignment: alignment), x: 0.5, y: 0.4), card = card(.borderless, [caption]), url = grey()
        let sheet = try SheetRenderer.paper(card) { _ in .init(url: url) }, ink = card.layout(of: caption, facts: nobody)!.ink
        let found = marks(sheet) { $0 < 60 }
        #expect(abs(found.minX - ink.minX) <= 1.5 && abs(found.maxX - ink.maxX) <= 1.5 && abs(found.minY - ink.minY) <= 1.5 && abs(found.maxY - ink.maxY) <= 1.5, "\(found) \(ink)")
    }

    @Test func aPointIsAPointOnPaper() {
        // 72 points are an inch: capitals of Helvetica Neue are 0.714 of the size.
        let layout = card(.borderless, []).layout(of: Caption(text: "H", style: .init(size: 72)), facts: nobody)!
        #expect(abs(layout.ink.height - 0.714 * 300) < 2)
        #expect(abs(layout.ink.midY - 874) < 1.5)
    }

    @Test func theColourArrivesExactly() throws {
        let url = grey(), colour = TextColour(red: 200 / 255, green: 40 / 255, blue: 90 / 255)
        let sheet = try SheetRenderer.paper(card(.borderless, [Caption(text: "I", style: .init(font: "HelveticaNeue-Bold", size: 150, colour: colour))])) { _ in .init(url: url) }
        #expect(sheet.color(590, 874) == [200, 40, 90])
    }

    @Test func withoutWritingNothingChanges() throws {
        let url = grey(), plain = card(.whiteBorder, [])
        var empty = plain; empty.captions = [Caption(text: " \n"), Caption(text: "{Ort}")]
        #expect(try SheetRenderer.paper(plain) { _ in .init(url: url) } == SheetRenderer.paper(empty) { _ in .init(url: url) })
    }

    @Test func trackingWidensBetweenTheLettersOnly() {
        let card = card(.borderless, [])
        func width(_ text: String, _ tracking: Double) -> Double { card.layout(of: Caption(text: text, style: .init(size: 24, tracking: tracking)), facts: nobody)!.ink.width }
        #expect(abs(width("HHH", 200) - width("HHH", 0) - 2 * 0.2 * 100) < 0.5)
        #expect(abs(width("H", 200) - width("H", 0)) < 0.5)
    }

    @Test func placeholdersComeFromThePhotoNextToThem() {
        var date = DateComponents(); (date.year, date.month, date.day, date.hour) = (2026, 5, 9, 14)
        let left = CaptionFacts(name: "IMG_1.jpg", taken: Calendar.current.date(from: date), place: "Stuttgart"), right = CaptionFacts(name: "DSC 2.b.tif")
        #expect(Caption(text: "{Ort}, {datum} {Dateiname}").written(left) == "Stuttgart, 09.05.2026 IMG_1")
        // Projects from before the app spoke English keep their German placeholders, checked above.
        #expect(Caption(text: "{Place}, {date} {Filename}").written(left) == Caption(text: "{Ort}, {datum} {Dateiname}").written(left))
        #expect(Caption(text: "{Dateiname}|{Ort}").written(right) == "DSC 2.b|")
        let card = card(.polaroidSquare, .landscape, [])
        for (slot, x) in [(0, 0.25), (1, 0.75)] { #expect(card.slot(of: Caption(x: x, y: 0.8)) == slot) }
        #expect(card.issues(of: Caption(text: "{Ort} {Datum}", x: 0.75, y: 0.8)) { _ in right } == [.noDate, .noPlace])
    }

    @Test func anEmptyFieldLendsNoPhoto() {
        var card = card(.polaroidSquare, .landscape, [])
        card.slots[0] = Slot(photoID: nil)
        #expect(card.slot(of: Caption(x: 0.25, y: 0.8)) == 1)
    }

    @Test func aNewCaptionGoesIntoTheWhiteOrOntoThePhoto() {
        let polaroid = card(.polaroidSquare, .landscape, []), place = polaroid.placeForCaption(at: 1)
        #expect(!place.isOnPhoto)
        // Between the photo (70 mm) and the cut (90 mm).
        #expect(abs(place.y * 1181 - Postcard.dots(mm: 80)) < 1.5 && abs(place.x - 0.75) < 0.001)
        #expect(card(.whiteBorder, []).placeForCaption(at: 0).isOnPhoto)
        #expect(card(.grid2x2, []).placeForCaption(at: 0).isOnPhoto)
    }

    @Test func issuesAreFound() {
        let card = card(.borderless, [])
        func issues(_ text: String = "Hochzeit", _ style: CaptionStyle = .init(), x: Double = 0.5, y: Double = 0.5) -> [CaptionIssue] { card.issues(of: Caption(text: text, style: style, x: x, y: y), facts: nobody) }
        #expect(issues() == [])
        #expect(issues("Hochzeit", .init(size: 5)).contains(.small))
        #expect(issues("Hochzeit", .init(font: "HelveticaNeue-UltraLight", size: 12)) == [.thin])
        #expect(issues("Hochzeit", .init(font: "HelveticaNeue-UltraLight", size: 60)) == [])
        #expect(issues(y: 0.012) == [.nearEdge])
        #expect(issues(x: 0.01) == [.offPaper])
        #expect(issues("A", .init(font: "Gibt-Es-Nicht")) == [.fontMissing])
        let polaroid = self.card(.polaroidSquare, .landscape, [])
        #expect(polaroid.issues(of: Caption(text: "Weiß", style: .init(colour: .white), x: 0.25, y: 0.8), facts: nobody) == [.unseen])
        #expect(polaroid.issues(of: Caption(text: "Weiß", style: .init(colour: .white), x: 0.25, y: 0.5), facts: nobody) == [])
        #expect(polaroid.issues(of: Caption(text: "Quer drüber", x: 0.5, y: 0.8), facts: nobody) == [.nearCut])
    }

    @Test func aligningLeavesTheTextInPlace() {
        var card = card(.borderless, [Caption(text: "Hochzeit\nim Mai")])
        let before = card.layout(of: card.captions[0], facts: nobody)!.box
        for alignment in [TextAlignment.left, .right, .center] {
            card.align(card.captions[0].id, alignment, facts: nobody)
            let after = card.layout(of: card.captions[0], facts: nobody)!.box
            #expect(abs(before.minX - after.minX) < 0.01 && abs(before.maxX - after.maxX) < 0.01)
        }
    }

    private func project(_ count: Int) throws -> Project {
        var project = Project(name: "Text")
        for index in 0..<count {
            project.add(try PhotoLocator.photo(at: files.save(Fixtures.image(20, 30) { _, _ in (9, 9, 9) })))
            project.cards[index].captions = [Caption(text: "\(index)", x: 0.5, y: 0.9)]
        }
        return project
    }

    @Test func captionsFollowTheirPhotosIntoAnotherLayoutAndBack() throws {
        var project = try project(4)
        let photos = project.photos.map(\.id)
        // As after adding one text to all cards: the same id everywhere.
        let shared = UUID(); for index in project.cards.indices { project.cards[index].captions[0].id = shared }
        project.arrange(Set(project.cards.map(\.id)), as: .grid2x2)
        let grid = try #require(project.cards.first { !$0.isSingle })
        project.cards.removeAll(where: \.isSingle)
        #expect( Set(grid.captions.map(\.id)).count == 4)
        for caption in grid.captions { #expect(grid.photo(of: caption) == photos[Int(caption.text)!]) }
        project.arrange([grid.id], as: .whiteBorder)
        #expect(project.cards.count == 4)
        for card in project.cards { #expect(card.captions.count == 1 && card.photoIDs == [photos[Int(card.captions[0].text)!]] && abs(card.captions[0].y - 0.9) < 0.01) }
    }

    @Test func textBelowAPhotoNeverLandsInTheFieldOfAnother() throws {
        var project = try project(2)
        for index in 0..<2 { project.cards[index].captions = [] }
        project.arrange(Set(project.cards.map(\.id)), as: .polaroidSquare)
        project.cards.removeAll(where: \.isSingle)
        project.cards[0].captions = [Caption(text: "a", x: 0.25, y: 0.8)]
        project.cards[0].repeatCaption(project.cards[0].captions[0].id)
        #expect(project.cards[0].captions.count == 2)
        for layout in [LayoutKind.grid2x2, .grid2x4, .booth2x4, .borderless, .whiteBorder, .polaroidTall] {
            var other = project
            other.arrange([project.cards[0].id], as: layout)
            #expect(other.cards.flatMap(\.captions).count == 2)
            for card in other.cards { for caption in card.captions {
                let paper = card.orientation.paper, spot = CGPoint(x: caption.x * Double(paper.width), y: caption.y * Double(paper.height)), own = card.slot(of: caption)!
                #expect(card.slots[own].photoID != nil && !card.frames.enumerated().contains { $0.offset != own && CGRect($0.element).contains(spot) }, "\(layout)")
            } }
        }
    }

    @Test func turningTheCardKeepsTheTextBelowThePhoto() {
        var turned = card(.whiteBorder, [Caption(text: "a", x: 0.5, y: 0.985)])
        let old = turned
        turned.orientation = .landscape; turned.keepCaptions(from: old)
        #expect(abs((1 - turned.captions[0].y) * 1181 - (1 - 0.985) * 1748) < 0.5 && abs(turned.captions[0].x - 0.5) < 0.001)
    }

    @Test func repeatingFillsOnlyPhotosWithoutText() {
        var card = card(.polaroidSquare, .landscape, [Caption(text: "{Dateiname}", x: 0.2, y: 0.8)])
        card.repeatCaption(card.captions[0].id); card.repeatCaption(card.captions[0].id)
        #expect(card.captions.count == 2 && card.slot(of: card.captions[1]) == 1 && abs(card.captions[1].x - 0.7) < 0.002)
    }

    @Test func captionsAreSavedAndOldProjectsStillOpen() throws {
        let project = try project(1), store = try ProjectStore(folder: files.folder.appending(path: "P"))
        store.save(project); store.finish()
        #expect(try store.load(project.id) == project)
        let file = store.folder.appending(path: "\(project.id.uuidString).json")
        var json = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
        var cards = json["cards"] as! [[String: Any]]; cards[0]["captions"] = nil
        json["cards"] = cards; json["version"] = 2
        try JSONSerialization.data(withJSONObject: json).write(to: file)
        let old = try store.load(project.id)
        #expect(old.cards[0].captions.isEmpty && old.version == Project.currentVersion && old.cards[0].slots == project.cards[0].slots)
    }
}
