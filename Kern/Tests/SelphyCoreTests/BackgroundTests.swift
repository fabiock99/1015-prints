import CoreGraphics
import Foundation
import Testing
@testable import SelphyCore

@Suite struct BackgroundTests {
    let files = Fixtures()
    let green = TextColour(red: 20 / 255, green: 90 / 255, blue: 61 / 255)
    private func card(_ layout: LayoutKind = .whiteBorder, _ background: TextColour?, fit: FitMode = .fill, photo: UUID? = UUID()) -> Card {
        Card(layout: layout, orientation: layout.orientation ?? .portrait, fit: fit, slots: [Slot(photoID: photo)] + (1..<max(layout.slotCount, 1)).map { _ in Slot(photoID: nil) }, background: background)
    }
    private func project() -> Project {
        var project = Project(name: "A")
        for index in 0..<4 { project.add(Photo(bookmark: nil, path: "/\(index).jpg", fileSize: 1, fileDate: .now, info: PhotoInfo(pixels: PixelSize(width: 600, height: 400), colour: .sRGB))) }
        return project
    }

    @Test func theColourIsPrintedExactlyUpToTheEndOfTheSheet() throws {
        let url = files.save(Fixtures.image(400, 600) { _, _ in (200, 0, 0) })
        let paper = try SheetRenderer.paper(card(.whiteBorder, green)) { _ in .init(url: url) }, sheet = SheetRenderer.sheet(from: paper)
        #expect(paper.color(10, 10) == [20, 90, 61] && paper.color(46, 800) == [20, 90, 61])
        #expect(distance(paper.color(590, 870), [200, 0, 0]) <= 2)
        for (x, y) in [(0, 0), (1247, 0), (0, 1871), (1247, 1871), (620, 0), (0, 900)] { #expect(sheet.color(x, y) == [20, 90, 61]) }
    }

    @Test func everyStepOfAColourArrives() throws {
        for step in stride(from: 0, through: 255, by: 5) {
            let value = Double(step) / 255
            let paper = try SheetRenderer.paper(card(.polaroidSquare, TextColour(red: value, green: 1 - value, blue: value), photo: nil)) { _ in throw ImagingError.unreadable }
            #expect(paper.color(5, 5) == [step, 255 - step, step])
        }
    }

    @Test func withoutAColourItIsWhite() throws {
        let paper = try SheetRenderer.paper(card(.polaroidSquare, nil, photo: nil)) { _ in throw ImagingError.unreadable }
        #expect(paper.color(5, 5) == [255, 255, 255])
    }

    @Test func cutMarksAreSeenOnEveryBackground() {
        for step in 0...100 {
            let light = Double(step) / 100
            #expect(abs(Double(SheetRenderer.cutMarkGrey(on: TextColour(red: light, green: light, blue: light))) / 255 - light) > 0.25)
        }
    }

    @Test func itIsKnownWhenNothingOfItShows() {
        #expect(!card(.borderless, nil).showsBackground && card(.borderless, nil, fit: .whole).showsBackground)
        for layout in LayoutKind.allCases where layout != .borderless && layout != .shuffle && layout != .design { #expect(card(layout, nil).showsBackground) }
    }

    @Test func textIsComparedWithTheBackground() {
        let nobody: (UUID) -> CaptionFacts? = { _ in nil }
        func issues(_ text: TextColour, _ background: TextColour?) -> [CaptionIssue] { card(.polaroidSquare, background, photo: nil).issues(of: Caption(text: "Hallo", style: .init(colour: text), x: 0.25, y: 0.8), facts: nobody) }
        #expect(issues(.white, nil) == [.unseen] && issues(.black, .black) == [.unseen])
        #expect(issues(.white, .black) == [] && issues(.black, nil) == [])
        #expect(TextColour.black.readable == .white && TextColour.white.readable == .black)
    }

    @Test func newLayoutsKeepIt() {
        var project = project()
        for index in project.cards.indices { project.cards[index].background = green }
        for layout in [LayoutKind.grid2x2, .shuffle, .whiteBorder, .polaroidSquare] {
            project.arrange(Set(project.cards.map(\.id)), as: layout)
            #expect(!project.cards.isEmpty && project.cards.allSatisfy { $0.background == green })
        }
        project.background = .black
        project.addCard(for: project.photos[0])
        #expect(project.cards.last?.background == .black)
    }

    @Test func itIsSavedAndOldProjectsAreWhite() throws {
        var project = project()
        project.cards[0].background = green
        let store = try ProjectStore(folder: files.folder.appending(path: "P"))
        store.save(project); store.finish()
        #expect(try store.load(project.id).cards.map(\.background) == [green, nil, nil, nil])
        let file = store.folder.appending(path: "\(project.id.uuidString).json")
        var json = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
        var cards = json["cards"] as! [[String: Any]]; cards[0]["background"] = nil
        json["cards"] = cards; json["version"] = 5
        try JSONSerialization.data(withJSONObject: json).write(to: file)
        #expect(try store.load(project.id).cards.allSatisfy { $0.paperColour == .white })
    }
}
