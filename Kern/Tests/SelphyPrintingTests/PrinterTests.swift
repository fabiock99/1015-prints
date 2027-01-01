import Foundation
import SelphyCore
import Testing
@testable import SelphyPrinting

/// The real printer's side, played by a stand-in: nothing here reaches the print system.
@Suite struct PrinterTests {
    /// What the print system and the printer say, look after look; the last answer stays.
    final class Stage: @unchecked Sendable {
        typealias Look = (state: PrintSystem.Job.State, reasons: [String])
        private let lock = NSLock()
        private var looks: [Look], there: [Bool]
        private(set) var sent: [(name: String, queue: String)] = [], cancelled: [Int] = []
        let ending: PrintSystem.Ending?, took: Double, isListed: Bool, isStopped: Bool, isReachable: Bool
        private(set) var askedForTheEnding = 0
        init(_ looks: [Look], there: [Bool] = [true], ending: PrintSystem.Ending? = nil, took: Double = 60, isListed: Bool = true, isStopped: Bool = false, isReachable: Bool = true) {
            self.looks = looks; self.there = there; self.ending = ending; self.took = took; self.isListed = isListed; self.isStopped = isStopped; self.isReachable = isReachable
        }
        private func with<T>(_ body: () -> T) -> T { lock.withLock(body) }

        var system: PrintSystem {
            let created = Date.now.addingTimeInterval(-took)
            return PrintSystem(
                queue: { [self] in with { .found(.init(name: "Selphy", isStopped: isStopped, reasons: looks[0].reasons, address: "ipp://127.0.0.1")) } },
                knowsPaper: { _ in true },
                send: { [self] _, name, queue in with { sent.append((name, queue.name)); return 7 } },
                job: { [self] _, _ in with {
                    guard isListed else { return .none }
                    let look = looks.count > 1 ? looks.removeFirst() : looks[0]
                    return .found(.init(state: look.state, title: "Blatt", created: created, ended: look.state == .completed ? .now : nil))
                } },
                cancel: { [self] job, _ in with { cancelled.append(job) } },
                isThere: { [self] _ in with { there.count > 1 ? there.removeFirst() : there[0] } },
                ending: { [self] _, _ in with { askedForTheEnding += 1; return ending.map { .found($0) } ?? (isReachable ? .none : .silent) } })
        }
    }

    static let quick = SelphyPrinter.Tempo(look: 0.01, ask: 0.01, patience: 0.05, lastWord: 0.1, fastest: 35)
    private func run(_ stage: Stage) async -> [SheetState] {
        var states: [SheetState] = []
        for await state in SelphyPrinter(system: stage.system, tempo: Self.quick).states(of: 7) { states.append(state) }
        return states
    }
    private let smooth: [Stage.Look] = [(.pending, []), (.processing, ["connecting-to-device"]), (.processing, []), (.completed, [])]

    @Test func aSheetIsDoneWhenThePrinterSaysSo() async {
        #expect(await run(Stage(smooth, ending: .init(state: .completed, isTimed: true))) == [.printing, .finished(.confirmed)])
    }

    /// macOS calls all of these "completed". None of them may count as printed.
    @Test func macOSIsNotBelieved() async {
        #expect(await run(Stage(smooth, ending: .init(state: .cancelled, isTimed: true))).last == .finished(.cancelled), "am Drucker abgebrochen")
        #expect(await run(Stage(smooth, ending: .init(state: .aborted))).last == .finished(.failed("The printer stopped the sheet.")))
        #expect(await run(Stage(smooth, took: 20)).last == .finished(.unconfirmed), "viel zu schnell fertig")
        #expect(await run(Stage(smooth, there: [true, false])).last == .finished(.unconfirmed), "mittendrin ausgeschaltet")
        #expect(await run(Stage([(.processing, ["media-empty-error"]), (.completed, [])])).last == .finished(.unconfirmed), "fertig, obwohl gerade noch Papier fehlte")
    }

    @Test func aSmoothSheetNeedsNoWord() async {
        #expect(await run(Stage(smooth, there: [false])).last == .finished(.confirmed), "ein Drucker, der nie antwortet")
        #expect(await run(Stage(smooth)).last == .finished(.confirmed), "ein Drucker, der seine Aufträge nicht nennt")
    }

    /// The first real sheet waited 30 seconds for a printer that had not said a word all along.
    @Test func aPrinterThatNeverAnswersHoldsNothingUp() async {
        let silent = Stage(smooth, there: [false], isReachable: false)
        #expect(await run(silent).last == .finished(.confirmed) && silent.askedForTheEnding == 1)
        // One that did answer gets its time, and a sheet that was too quick stays in doubt.
        let known = Stage(smooth, there: [true, false], isReachable: false)
        #expect(await run(known).last == .finished(.unconfirmed) && known.askedForTheEnding > 1)
        #expect(await run(Stage(smooth, there: [false], took: 20, isReachable: false)).last == .finished(.unconfirmed))
    }

    /// Between the sheets of a series every further question is idle time. In doubt it is asked on.
    @Test func aSmoothSheetIsAskedAboutTwice() async {
        let smoothly = Stage(smooth), tooQuick = Stage(smooth, took: 20)
        #expect(await run(smoothly).last == .finished(.confirmed) && smoothly.askedForTheEnding == 2)
        #expect(await run(tooQuick).last == .finished(.unconfirmed) && tooQuick.askedForTheEnding == 4)
    }

    @Test func theLogGoesByTheClockOfTheMac() {
        let clock = DateFormatter(); clock.locale = .init(identifier: "en_US_POSIX"); clock.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let now = Date.now
        #expect(now.formatted(PrintLog.stamp) == clock.string(from: now))
    }

    @Test func whatSomebodyHasToDoIsSaidAtOnce() async {
        let looks: [Stage.Look] = [(.processing, ["marker-supply-empty-error"]), (.stopped, ["media-empty-error"]), (.processing, []), (.completed, [])]
        #expect(await run(Stage(looks, ending: .init(state: .completed, isTimed: true))) == [.attention(.noRibbon), .attention(.noPaper), .printing, .finished(.confirmed)])
        // An old message of an earlier sheet, while this one waits for its turn.
        #expect(await run(Stage([(.pending, ["media-empty-error"]), (.completed, [])], ending: .init(state: .completed, isTimed: true))) == [.printing, .finished(.confirmed)])
    }

    @Test func aPrinterThatIsOffIsNamedAfterAWhile() async {
        let long = Array(repeating: Stage.Look(.processing, ["offline-report"]), count: 40)
        #expect(await run(Stage(long + [(.cancelled, [])], there: [false])) == [.printing, .attention(.offline), .finished(.cancelled)])
        // It answers itself: then macOS is only slow.
        #expect(await run(Stage(long + [(.cancelled, [])])).contains(.attention(.offline)) == false)
        #expect(await run(Stage([(.pending, []), (.pending, []), (.cancelled, [])], isStopped: true)).first == .attention(.paused))
    }

    @Test func aLostJobIsNeverCalledPrinted() async { #expect(await run(Stage(smooth, isListed: false)) == [.finished(.unconfirmed)]) }

    @Test func reasonsAreUnderstood() {
        #expect(Attention.need(in: []) == nil && Attention.need(in: ["connecting-to-device", "cups-missing-filter-warning", "com.apple.x-error"]) == nil)
        #expect(Attention.need(in: ["input-tray-missing"]) == .noCassette && Attention.need(in: ["other-error"]) == .other)
        #expect(Attention.need(in: ["media-empty-warning", "media-jam-error"]) == .jam)
    }

    // MARK: Sending

    @Test func onlyAFinishedSheetIsSent() async throws {
        let stage = Stage(smooth), printer = SelphyPrinter(system: stage.system, tempo: Self.quick)
        await #expect(throws: SelphyPrinter.Refusal.badSheet) { try await printer.submit(Data([1, 2, 3]), title: "Falsch") }
        #expect(stage.sent.isEmpty)
        let sheet = try SheetJPEG.encode(MeasureSheet.sheet())
        #expect(try await printer.submit(sheet, title: "Bild") == 7)
        _ = try await printer.submit(sheet, title: "Bild")
        #expect(stage.sent.count == 2 && stage.sent[0].queue == "Selphy" && stage.sent[0].name.hasPrefix("Bild [") && stage.sent[0].name != stage.sent[1].name)
        await printer.cancel(7)
        #expect(stage.cancelled == [7])
    }

    @Test func aMissingPrinterIsExplained() async throws {
        let sheet = try SheetJPEG.encode(MeasureSheet.sheet()), stage = Stage(smooth)
        func refusal(_ change: (inout PrintSystem) -> Void) async -> SelphyPrinter.Refusal? {
            var system = stage.system
            change(&system)
            do { _ = try await SelphyPrinter(system: system).submit(sheet, title: "x"); return nil } catch { return error as? SelphyPrinter.Refusal }
        }
        #expect(await refusal { $0.queue = { .none } } == .noPrinter)
        #expect(await refusal { $0.queue = { .silent } } == .noAnswer)
        #expect(await refusal { $0.queue = { .found(.init(name: "x", isAccepting: false)) } } == .notAccepting)
        #expect(await refusal { $0.knowsPaper = { _ in false } } == .noPaper)
        #expect(stage.sent.isEmpty)
    }

    /// The queue, the real printer's logic and a cancelled sheet together: no tick.
    @MainActor @Test func aSheetCancelledAtThePrinterGetsNoTick() async {
        let stage = Stage(smooth, ending: .init(state: .cancelled, isTimed: true)), sheet = try! SheetJPEG.encode(MeasureSheet.sheet())
        let queue = PrintQueue(printer: SelphyPrinter(system: stage.system, tempo: Self.quick), file: nil, isTest: false, make: { _ in sheet })
        var records: [PrintRecord] = []
        queue.record = { record, _ in records.append(record) }
        queue.add([.measuring()])
        for _ in 0..<1000 where queue.phase != .halted(.failed("Printing was canceled.")) { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(queue.phase == .halted(.failed("Printing was canceled.")) && records.allSatisfy { !$0.counts } && queue.items.count == 1 && queue.items[0].title == "Test Chart")
    }

    @Test func everythingIsWrittenDown() async {
        let file = FileManager.default.temporaryDirectory.appending(path: "selphy-log-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: file) }
        for await _ in SelphyPrinter(system: Stage(smooth, ending: .init(state: .completed)).system, tempo: Self.quick, log: file).states(of: 7) {}
        let text = PrintLog(file: file).text
        try? await Task.sleep(for: .milliseconds(50))
        #expect((try? String(contentsOf: file, encoding: .utf8))?.contains("The printer says: completed") == true, "\(text)")
    }

    // MARK: On the network

    @Test func addressesAreRead() {
        #expect(PrinterAddress("dnssd://Canon%20SELPHY%20CP1500._ipps._tcp.local./?uuid=1") == .service(name: "Canon SELPHY CP1500", type: "_ipps._tcp", domain: "local"))
        #expect(PrinterAddress("ipp://192.168.1.5:8631/ipp/print") == .direct(host: "192.168.1.5", port: 8631, isEncrypted: false))
        #expect(PrinterAddress("ipps://selphy.local/ipp/print") == .direct(host: "selphy.local", port: 631, isEncrypted: true))
        #expect(PrinterAddress("usb://Canon/SELPHY") == nil && PrinterAddress("") == nil)
    }

    private func answer(_ id: (UInt8, UInt8), optimize: UInt8, finish: UInt8) -> [UInt8] {
        var status = [UInt8](repeating: 0, count: 512)
        status[43] = finish; status[44] = optimize
        return Array("CPNP".utf8) + [0x81, 0x20, 0, 0, id.0, id.1, 0, 0, 0, 0, 2, 0] + status
    }

    @Test func theMenuIsRead() {
        #expect(CanonStatus.question((9, 8)) == [0x43, 0x50, 0x4E, 0x50, 1, 0x20, 0, 0, 9, 8, 0, 0, 0, 0, 0, 0])
        #expect(CanonStatus.menu(in: answer((9, 8), optimize: 2, finish: 1), id: (9, 8)) == PrinterMenu(optimizes: true, finish: .glossy))
        #expect(CanonStatus.menu(in: answer((9, 8), optimize: 1, finish: 4), id: (9, 8)) == PrinterMenu(optimizes: false, finish: .satin))
        #expect(CanonStatus.menu(in: answer((9, 8), optimize: 7, finish: 9), id: (9, 8)) == PrinterMenu(optimizes: nil, finish: nil))
        #expect(CanonStatus.menu(in: answer((9, 7), optimize: 2, finish: 1), id: (9, 8)) == nil && CanonStatus.menu(in: Array("CPNP".utf8), id: (9, 8)) == nil)
    }

    /// A stand-in on this Mac that lets the first two questions fall, as the SELPHY does.
    @Test func lostQuestionsAreAskedAgain() async throws {
        let line = socket(AF_INET, SOCK_DGRAM, 0)
        defer { close(line) }
        var place = sockaddr_in()
        place.sin_family = sa_family_t(AF_INET); place.sin_addr.s_addr = inet_addr("127.0.0.1")
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let port = withUnsafeMutablePointer(to: &place) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(line, $0, size); getsockname(line, $0, &size) }; return UInt16(bigEndian: $0.pointee.sin_port) }
        var limit = timeval(tv_sec: 12, tv_usec: 0)
        setsockopt(line, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        async let menu = Waiting.run { CanonStatus.menu(of: "127.0.0.1", port: port, attempts: 40, wait: 0.25) }
        let make = answer
        await Waiting.run {
            var buffer = [UInt8](repeating: 0, count: 64), from = sockaddr(), length = socklen_t(MemoryLayout<sockaddr>.size)
            for _ in 0..<3 { guard recvfrom(line, &buffer, 64, 0, &from, &length) == 16 else { return } }
            let reply = make((buffer[8], buffer[9]), 2, 3)
            sendto(line, reply, reply.count, 0, &from, length)
        }
        #expect(await menu == PrinterMenu(optimizes: true, finish: .semiGloss))
    }

    @Test func aPrinterThatIsAwayIsNoError() async {
        #expect(await Waiting.run { CanonStatus.menu(of: "127.0.0.1", port: 9, attempts: 2, wait: 0.02) } == nil)
    }
}
