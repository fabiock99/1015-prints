import Foundation
import Testing
import UniformTypeIdentifiers
@testable import SelphyCore

@Suite struct ProjectTests {
    let files = Fixtures()
    func picture(_ name: String, _ width: Int = 30, _ height: Int = 20, in folder: String = "") throws -> URL {
        let target = files.folder.appending(path: folder).appending(path: name)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: files.save(Fixtures.image(width, height) { _, _ in (9, 9, 9) }), to: target)
        return target
    }
    func store() throws -> ProjectStore { try ProjectStore(folder: files.folder.appending(path: "Projekte")) }

    @Test func aProjectComesBackAsItWas() throws {
        var project = Project(name: "Hochzeit")
        project.add(try PhotoLocator.photo(at: try picture("a.png")))
        project.add(try PhotoLocator.photo(at: try picture("b.png", 20, 30)))
        project.cards[0].slots[0].crop = Crop(zoom: 1.5, centerX: 0.3, centerY: 0.6)
        project.tab = .layout; project.selected = project.photos[1].id
        #expect(project.cards.map(\.orientation) == [.landscape, .portrait])
        let store = try store()
        store.save(project); store.finish()
        #expect(try ProjectStore(folder: store.folder).load(project.id) == project)
    }

    @Test func theNewestStateWins() throws {
        let store = try store()
        var project = Project(name: "0")
        for step in 1...50 { project.name = "\(step)"; store.save(project) }
        store.finish()
        #expect(try store.load(project.id).name == "50")
    }

    @Test func deletingAProjectLeavesThePhotos() throws {
        let photo = try picture("a.png"), store = try store()
        var project = Project(name: "Weg"); project.add(try PhotoLocator.photo(at: photo))
        store.save(project); store.finish(); store.delete(project.id)
        #expect(store.all().projects.isEmpty)
        #expect(FileManager.default.fileExists(atPath: photo.path))
    }

    @Test func aFileFromANewerVersionIsLeftAlone() throws {
        let store = try store(), url = store.folder.appending(path: "\(UUID().uuidString).json")
        try Data(#"{"version": 99, "neu": true}"#.utf8).write(to: url)
        #expect(store.all().projects.isEmpty && store.all().unreadable == 1)
        #expect(FileManager.default.fileExists(atPath: url.path))
    }

    @Test func movedAndRenamedPhotosAreFound() throws {
        let url = try picture("a.png"), photo = try PhotoLocator.photo(at: url)
        let moved = files.folder.appending(path: "Neu/umbenannt.png")
        try FileManager.default.createDirectory(at: moved.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: url, to: moved)
        let found = try #require(PhotoLocator.url(of: photo))
        #expect(found.lastPathComponent == "umbenannt.png")
        #expect(PhotoLocator.refreshed(photo, at: found)?.name == "umbenannt.png")
    }

    @Test func aReplacedFileIsFoundAndReadAgain() throws {
        let url = try picture("a.png"), photo = try PhotoLocator.photo(at: url)
        try FileManager.default.removeItem(at: url)
        #expect(PhotoLocator.url(of: photo) == nil)
        _ = try picture("a.png", 50, 90)
        let found = try #require(PhotoLocator.url(of: photo))
        #expect(PhotoLocator.refreshed(photo, at: found)?.info.pixels == PixelSize(width: 50, height: 90))
    }

    @Test func missingPhotosAreFoundInAnotherFolder() throws {
        let url = try picture("a.png", 33, 44), photo = try PhotoLocator.photo(at: url)
        try FileManager.default.removeItem(at: url)
        _ = try picture("a.png", 333, 44, in: "Archiv/eins"); let right = try picture("a.png", 33, 44, in: "Archiv/zwei")
        let found = PhotoLocator.search(files.folder.appending(path: "Archiv"), for: [photo])
        #expect(found[photo.id]?.resolvingSymlinksInPath() == right.resolvingSymlinksInPath())
    }

    @Test func ticksCountOnlyFinishedSheets() throws {
        var project = Project(name: "x")
        project.add(try PhotoLocator.photo(at: try picture("a.png")))
        let id = project.photos[0].id
        for outcome in [PrintRecord.Outcome.sent, .unconfirmed, .failed] { project.prints.append(PrintRecord(cardID: nil, photoIDs: [id], date: .now, layout: nil, outcome: outcome)) }
        #expect(project.printCount(of: id) == 0 && project.printedPhotos == 0)
        project.prints.append(PrintRecord(cardID: nil, photoIDs: [id, id], date: .now, layout: nil, outcome: .confirmed))
        #expect(project.printCount(of: id) == 1 && project.printedPhotos == 1)
        #expect(project.duplicated(name: "y").printedPhotos == 0)
    }

    @Test func removingAPhotoRemovesItsCard() throws {
        var project = Project(name: "x")
        project.add(try PhotoLocator.photo(at: try picture("a.png"))); project.add(try PhotoLocator.photo(at: try picture("b.png")))
        project.remove([project.photos[0].id])
        #expect(project.photos.map(\.name) == ["b.png"] && project.cards.count == 1)
    }
}
