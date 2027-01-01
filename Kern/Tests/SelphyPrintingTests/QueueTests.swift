import Foundation
import SelphyCore
import Testing
@testable import SelphyPrinting

@MainActor @Suite final class QueueTests {
    nonisolated let folder = FileManager.default.temporaryDirectory.appending(path: "selphy-queue-\(UUID().uuidString)")
    var records: [PrintRecord] = [], notices: [PrintQueue.Notice] = []
    var project = Project(name: "Test")

    init() { try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private var sheets: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasSuffix(".jpg") } }
    private var ticks: Int { records.count(where: \.counts) }

    private func setUp(seconds: Double = 0.03, make: (@Sendable (PrintQueue.Item) async throws -> Data)? = nil) -> (queue: PrintQueue, printer: SimulatedPrinter) {
        let printer = SimulatedPrinter(folder: folder) { seconds }
        let queue = PrintQueue(printer: printer, file: folder.appending(path: "queue.json"), isTest: true, seconds: { seconds }, make: make ?? { _ in Data([1]) })
        queue.record = { [weak self] record, _ in self?.records.append(record) }
        queue.notice = { [weak self] in self?.notices.append($0) }
        return (queue, printer)
    }
    private func items(_ count: Int, copies: Int = 1) -> [PrintQueue.Item] {
        (0..<count).map { _ in PrintQueue.Item(project: project, card: Card(layout: .borderless, orientation: .portrait, slots: [Slot(photoID: UUID())], copies: copies)) }
    }
    private func wait(_ what: String, _ isTrue: () -> Bool) async {
        for _ in 0..<1500 { if isTrue() { return }; try? await Task.sleep(for: .milliseconds(5)) }
        Issue.record("Nicht eingetreten: \(what)")
    }

    /// The app never stops because of something it guessed: more sheets than a cassette or a ribbon holds go straight through.
    @Test func onlyThePrinterDecidesWhenToStop() async {
        let (queue, _) = setUp(seconds: 0.01), cards = items(40)
        queue.add(cards)
        await wait("fertig") { queue.phase == .idle }
        #expect(ticks == 40 && sheets.count == 40 && queue.items.isEmpty && queue.ribbon == 0)
        #expect(records.map(\.cardID) == cards.map(\.card.id))
        #expect(notices == [.finished(sheets: 40)])
    }

    @Test func aNewRibbonIsNoticedWithoutAWord() async {
        let (queue, printer) = setUp()
        queue.setRibbon(left: 20, of: 54)
        await printer.provoke(.noRibbon)
        queue.add(items(2))
        await wait("wartet auf Farbband") { queue.phase == .waiting(.noRibbon) }
        #expect(ticks == 0 && queue.printedSinceRibbon == 34)
        await printer.supplied()
        await wait("fertig") { queue.phase == .idle }
        #expect(ticks == 2 && queue.ribbon == 52 && queue.printedSinceRibbon == 2 && queue.printedTotal == 2)
        queue.ribbonChanged()
        #expect(queue.ribbon == 54 && queue.printedTotal == 2)
    }

    @Test func aQueueFromAnOlderVersionIsKept() throws {
        let file = folder.appending(path: "queue.json"), item = try JSONSerialization.jsonObject(with: JSONEncoder().encode(items(1)[0]))
        let state: [String: Any] = ["items": [item], "halt": ["paper": [String: String]()], "paper": 0, "ribbon": 5, "ribbonSize": 36, "times": [], "done": 0]
        try JSONSerialization.data(withJSONObject: state).write(to: file)
        let (queue, _) = setUp()
        #expect(queue.items.count == 1 && queue.phase == .halted(.restarted))
    }

    @Test func theNextSheetWaitsForTheLast() async {
        let (queue, _) = setUp(seconds: 0.15)
        queue.add(items(3))
        await wait("druckt") { if case .printing = queue.phase { true } else { false } }
        #expect(sheets.count == 1 && ticks == 0)
        await wait("zweites Blatt") { self.sheets.count == 2 }
        #expect(ticks == 1)
    }

    @Test func noPaperInThePrinterWaitsAndGoesOn() async {
        let (queue, printer) = setUp()
        await printer.provoke(.noPaper)
        queue.add(items(2))
        await wait("wartet auf Papier") { queue.phase == .waiting(.noPaper) }
        #expect(ticks == 0 && notices == [.printerWaits(.noPaper)])
        await printer.supplied()
        
        await wait("fertig") { queue.phase == .idle }
        #expect(ticks == 2 && sheets.count == 2)
    }

    @Test func aFailureGivesNoTickAndAsks() async {
        let (queue, printer) = setUp()
        
        for fault in [SimulatedPrinter.Fault.failure, .cancelledAtPrinter] {
            records = []
            await printer.provoke(fault)
            queue.add(items(2))
            await wait("hält an") { if case .halted(.failed) = queue.phase { true } else { false } }
            #expect(ticks == 0 && queue.sheetsLeft == 2)
            queue.answer(.again)
            await wait("fertig") { queue.phase == .idle }
            #expect(ticks == 2)
        }
        await printer.provoke(.failure)
        records = []
        queue.add(items(2))
        await wait("hält an") { if case .halted(.failed) = queue.phase { true } else { false } }
        queue.answer(.skip)
        await wait("fertig") { queue.phase == .idle }
        #expect(ticks == 1)
    }

    @Test func withoutProofThereIsAQuestionInsteadOfATick() async {
        let (queue, printer) = setUp()
        
        await printer.provoke(.unconfirmed)
        queue.add(items(2))
        await wait("fragt") { queue.phase == .halted(.unconfirmed) }
        #expect(ticks == 0)
        // Going on without an answer is not possible.
        queue.resume()
        #expect(queue.phase == .halted(.unconfirmed))
        queue.answer(.cameOut)
        await wait("fertig") { queue.phase == .idle }
        #expect(records.map(\.outcome) == [.byHand, .confirmed] && sheets.count == 2)
        await printer.provoke(.unconfirmed)
        queue.add(items(1))
        await wait("fragt") { queue.phase == .halted(.unconfirmed) }
        queue.answer(.again)
        await wait("fertig") { queue.phase == .idle }
        #expect(ticks == 3 && sheets.count == 4)
    }

    @Test func pausingFinishesTheSheet() async {
        let (queue, _) = setUp(seconds: 0.1)
        queue.add(items(3))
        await wait("druckt") { if case .printing = queue.phase { true } else { false } }
        queue.pause()
        await wait("Pause") { queue.phase == .halted(.byHand) }
        #expect(ticks == 1 && sheets.count == 1)
        queue.resume()
        await wait("fertig") { queue.phase == .idle }
        #expect(ticks == 3)
    }

    @Test func cancellingStopsEverythingWithoutATick() async {
        let (queue, _) = setUp(seconds: 0.4)
        queue.add(items(3, copies: 2))
        await wait("druckt") { if case .printing = queue.phase { true } else { false } }
        queue.cancelAll()
        await wait("leer") { queue.phase == .idle }
        #expect(ticks == 0 && queue.items.isEmpty && sheets.count == 1)
        queue.add(items(1))
        await wait("fertig") { queue.phase == .idle }
        #expect(ticks == 1)
    }

    @Test func copiesOrderAndRemoving() async {
        let (queue, _) = setUp(seconds: 0.15), all = items(4)
        queue.add(all)
        await wait("druckt") { if case .printing = queue.phase { true } else { false } }
        queue.setCopies(2, of: all[3].id); queue.move(all[3].id, to: 0); queue.move(all[0].id, to: 3); queue.remove(all[1].id)
        #expect(queue.items.map(\.id) == [all[0].id, all[3].id, all[2].id] && queue.sheetsLeft == 4)
        await wait("fertig") { queue.phase == .idle }
        #expect(records.map(\.cardID) == [all[0], all[3], all[3], all[2]].map(\.card.id))
    }

    @Test func removingTheSheetInThePrinterLeavesOnlyItsCopies() async {
        let (queue, _) = setUp(seconds: 0.1), all = items(1, copies: 5)
        queue.add(all)
        await wait("druckt") { if case .printing = queue.phase { true } else { false } }
        queue.remove(all[0].id)
        await wait("fertig") { queue.phase == .idle }
        #expect(ticks == 1)
    }

    @Test func afterARestartTheSheetIsFollowedAndTheRestWaits() async {
        var first: PrintQueue? = setUp(seconds: 0.5).queue
        first?.add(items(3))
        await wait("druckt") { if case .printing = first?.phase { true } else { false } }
        // The app is gone; the printer goes on.
        let file = folder.appending(path: "queue.json"), copy = try! Data(contentsOf: file)
        first?.record = { _, _ in }; first?.discardWaiting(); first = nil
        try! copy.write(to: file)
        let (queue, _) = setUp(seconds: 0.5)
        await wait("Blatt bestätigt, Rest wartet") { self.ticks == 1 && queue.phase == .halted(.restarted) }
        #expect(sheets.count == 1 && queue.sheetsLeft == 2)
        queue.resume()
        await wait("fertig") { queue.phase == .idle }
        #expect(ticks == 3 && sheets.count == 3)
    }

    @Test func aSheetNobodyKnowsAboutIsNeverPrintedTwice() async throws {
        // The app died between writing down and sending.
        let file = folder.appending(path: "queue.json"), item = items(1)[0]
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(item))
        let state: [String: Any] = ["items": [json], "sheet": ["item": item.id.uuidString, "start": 0], "paper": 5, "ribbon": 5, "ribbonSize": 36, "times": [], "done": 0]
        try JSONSerialization.data(withJSONObject: state).write(to: file)
        let (queue, _) = setUp()
        await wait("fragt") { queue.phase == .halted(.unconfirmed) }
        #expect(sheets.isEmpty && ticks == 0)
    }

    @Test func aMissingPhotoIsNamed() async throws {
        let (queue, _) = setUp(make: { try await PrintQueue.sheet($0) })
        var item = items(1)[0]
        item.photos = [Photo(id: item.card.photoIDs[0], bookmark: nil, path: "/gibt/es/nicht/IMG_1.jpg", fileSize: 1, fileDate: .now, info: PhotoInfo(pixels: PixelSize(width: 3, height: 2), colour: .sRGB))]
        queue.add([item])
        await wait("hält an") { queue.phase == .halted(.failed("“IMG_1.jpg” could not be found.")) }
        #expect(sheets.isEmpty)
    }

    /// The same card with another profile is another sheet, even right after the first.
    @Test func anotherProfileIsAnotherSheet() async {
        let seen = Seen(), (queue, _) = setUp { item in await seen.add(item.photos.map(\.printProfile)); return Data([1]) }
        var plain = items(1)[0]
        plain.photos = [Photo(id: plain.card.photoIDs[0], bookmark: nil, path: "/a.jpg", fileSize: 1, fileDate: .now, info: PhotoInfo(pixels: PixelSize(width: 3, height: 2), colour: .sRGB))]
        var corrected = PrintQueue.Item(project: project, card: plain.card)
        corrected.photos = plain.photos; corrected.photos[0].profile = .full
        queue.add([plain, corrected])
        await wait("fertig") { queue.phase == .idle }
        #expect(await seen.all == [[.neutral], [.full]])
    }

    @Test func withoutTheProfileNothingElseIsPrinted() async {
        let (queue, _) = setUp(make: { try await PrintQueue.sheet($0) })
        var item = items(1)[0]
        item.photos = [Photo(id: item.card.photoIDs[0], bookmark: nil, path: "/a.jpg", fileSize: 1, fileDate: .now, info: PhotoInfo(pixels: PixelSize(width: 3, height: 2), colour: .sRGB))]
        item.photos[0].profile = .brightTones
        queue.add([item])
        await wait("hält an") { if case .halted(.failed(let why)) = queue.phase { why.contains("printer profile") } else { false } }
        #expect(sheets.isEmpty && ticks == 0)
    }

    @Test func timeIsLearned() async {
        let (queue, _) = setUp(seconds: 0.1)
        queue.add(items(4))
        #expect(abs(queue.secondsLeft(at: .now) - 0.4) < 0.01)
        await wait("fertig") { queue.phase == .idle }
        #expect(queue.secondsPerSheet >= 0.09 && queue.secondsPerSheet < 0.4)
    }

    @Test func ticksByHand() {
        let photos = (0..<2).map { Photo(bookmark: nil, path: "/\($0).jpg", fileSize: 1, fileDate: .now, info: PhotoInfo(pixels: PixelSize(width: 3, height: 2), colour: .sRGB)) }
        for photo in photos { project.add(photo) }
        let collage = Card(layout: .grid1x2, orientation: .portrait, slots: photos.map { Slot(photoID: $0.id) })
        project.cards.append(collage)
        project.prints.append(PrintRecord(cardID: collage.id, photoIDs: collage.photoIDs, date: .now, layout: .grid1x2, outcome: .confirmed, isTest: true))
        #expect(project.isPrinted(collage) && !project.isPrinted(project.cards[0]) && project.printedPhotos == 2)
        project.unmarkPrinted([photos[0].id])
        #expect(!project.isPrinted(collage) && project.printCount(of: photos[0].id) == 0 && project.printCount(of: photos[1].id) == 1)
        project.markPrinted([photos[0].id]); project.markPrinted([photos[0].id])
        #expect(project.printCount(of: photos[0].id) == 1 && project.isPrinted(project.cards[0]))
        project.removeTestPrints()
        #expect(project.prints.count == 1)
    }
}

private actor Seen {
    var all: [[PrintProfile]] = []
    func add(_ profiles: [PrintProfile]) { all.append(profiles) }
}
