import AppKit
import SelphyCore
import SelphyPrinting
import SwiftUI
import UserNotifications

/// What must be asked before cards are sent off.
struct PrintQuestion {
    var fresh: [Card], again: [Card], missing: Int, withEmptyFields: Int
    /// How many of `again` are not printed yet, but already waiting.
    var waiting = 0
    /// The printer is set to change colours on its own.
    var optimizes = false

    static func sheets(_ cards: [Card]) -> Int { cards.reduce(0) { $0 + max(1, $1.copies) } }
    var needsAnswer: Bool { !again.isEmpty || missing > 0 || withEmptyFields > 0 || optimizes }
    var title: String { again.isEmpty ? optimizes ? "The printer changes your colors" : "Print anyway?" : counted(again.count, "card is", "cards are") + (waiting == 0 ? " already printed" : waiting == again.count ? " already in the queue" : " already printed or in the queue") }
    var message: String {
        var lines: [String] = []
        if optimizes { lines.append("“Image Optimize” is on at your SELPHY. Set it to “Off” there to keep your colors as you see them.") }
        if !again.isEmpty, !fresh.isEmpty { lines.append("\(counted(fresh.count, "card is", "cards are")) new.") }
        if withEmptyFields > 0 { lines.append("\(counted(withEmptyFields, "card has", "cards have")) empty frames. They stay empty.") }
        if missing > 0 { lines.append("\(counted(missing, "card is", "cards are")) skipped because photos are missing.") }
        return lines.joined(separator: "\n")
    }
}

extension AppModel {
    nonisolated static var testSeconds: Double {
        get { let own = UserDefaults.own.double(forKey: "testSeconds"); return own > 0 ? own : 6 }
        set { UserDefaults.own.set(newValue, forKey: "testSeconds") }
    }

    /// Off until it is switched on by hand. An update alone never makes the app use paper.
    nonisolated static var printsForReal: Bool {
        get { UserDefaults.own.bool(forKey: "printsForReal") }
        set { UserDefaults.own.set(newValue, forKey: "printsForReal") }
    }

    nonisolated static var savedShift: PaperShift {
        get { PaperShift(x: UserDefaults.own.double(forKey: "paperShiftX"), y: UserDefaults.own.double(forKey: "paperShiftY")) }
        set { UserDefaults.own.set(newValue.x, forKey: "paperShiftX"); UserDefaults.own.set(newValue.y, forKey: "paperShiftY") }
    }

    /// The queue for the simulated printer, or with nil for the SELPHY. The only place that takes hold of the real one.
    static func makeQueue(in base: URL, test: SimulatedPrinter?) -> PrintQueue {
        let make: @Sendable (PrintQueue.Item) async throws -> Data = { try await PrintQueue.sheet($0, printer: AppModel.loadPrinterProfile(), shift: AppModel.savedShift) }
        if let test { return PrintQueue(printer: test, file: base.appending(path: "Warteschlange-Test.json"), isTest: true, seconds: { AppModel.testSeconds }, make: make) }
        return PrintQueue(printer: SelphyPrinter(log: base.appending(path: "Print Log.txt")), file: base.appending(path: "Warteschlange.json"), isTest: false, make: make)
    }

    // MARK: The printer itself

    /// Asks what is set at the printer. It may be off: then nothing is known, and nothing depends on it.
    func readPrinterMenu() async {
        let menu = isTrial ? UserDefaults.own.string(forKey: "fakeMenu").map { PrinterMenu(optimizes: $0 == "on", finish: .glossy) } : await PrinterMenu.read()
        guard !Task.isCancelled else { return }
        printerMenu = menu; menuRead = .now
    }

    /// Before printing: what was read a moment ago, else a quick question. A printer that does not answer holds nothing up.
    private func optimizesNow() async -> Bool {
        if menuRead.map({ $0.timeIntervalSinceNow < -30 }) ?? true {
            await withTaskGroup(of: Void.self) { group in
                group.addTask { await self.readPrinterMenu() }
                group.addTask { try? await Task.sleep(for: .seconds(2.5)) }
                await group.next()
                group.cancelAll()
            }
        }
        return printerMenu?.optimizes == true
    }

    /// The shift the last measuring sheet was printed with: what is read off it is added to that one.
    var measuredShift: PaperShift {
        get { let own = UserDefaults.own; return own.object(forKey: "measuredShiftX") == nil ? paperShift : PaperShift(x: own.double(forKey: "measuredShiftX"), y: own.double(forKey: "measuredShiftY")) }
        set { UserDefaults.own.set(newValue.x, forKey: "measuredShiftX"); UserDefaults.own.set(newValue.y, forKey: "measuredShiftY") }
    }

    func printMeasuringSheet() {
        measuredShift = paperShift
        finishedSheets = nil
        queue.add([.measuring()])
    }

    func connectQueue() {
        queue.record = { [weak self] in self?.keep($0, of: $1) }
        queue.notice = { [weak self] in self?.tell($0) }
    }

    // MARK: Sending off

    /// From every tab: the chosen cards, after a question where one is due.
    func printChosen() { if let open { ask(open.chosenCards) } }

    func printOpenOnes() {
        guard let open else { return }
        // What is waiting already is on its way.
        let waiting = waitingCards(of: open.project)
        open.chooseForPrinting { !open.project.isPrinted($0) && !waiting.contains($0.id) }
        if open.chosenCards.isEmpty { problem = "All unprinted cards are already in the queue." } else { ask(open.chosenCards) }
    }

    private func waitingCards(of project: Project) -> Set<UUID> { Set(queue.items.filter { $0.project == project.id }.map(\.card.id)) }

    private func ask(_ cards: [Card]) {
        guard !isAsking else { return }
        guard !queue.isTest else { ask(cards, optimizes: false); return }
        isAsking = true
        Task { let optimizes = await optimizesNow(); isAsking = false; ask(cards, optimizes: optimizes) }
    }

    private func ask(_ cards: [Card], optimizes: Bool) {
        guard let open else { return }
        let waiting = waitingCards(of: open.project), whole = cards.filter { card in !card.photoIDs.isEmpty && !card.photoIDs.contains(where: open.missing.contains) }
        let again = whole.filter { open.project.isPrinted($0) || waiting.contains($0.id) }, known = Set(again.map(\.id))
        let question = PrintQuestion(fresh: whole.filter { !known.contains($0.id) }, again: again, missing: cards.count - whole.count, withEmptyFields: whole.count { $0.slots.contains { $0.photoID == nil } }, waiting: again.count { !open.project.isPrinted($0) }, optimizes: optimizes)
        if printerProfile == nil, whole.contains(where: { $0.photoIDs.contains { open.photo($0)?.printProfile != .neutral } }) { problem = "Some photos use a print profile, but the printer’s color profile is missing. Choose it in the Color tab or set the photos to “Neutral”."; return }
        if whole.isEmpty { problem = cards.isEmpty ? "No card selected." : "Photos are missing on the selected cards. You can locate them in the Photos tab." } else if question.needsAnswer { printQuestion = question } else { send(whole) }
    }

    func send(_ cards: [Card]) {
        guard let project = open?.project else { return }
        // In the order of the project, not of the question.
        let ids = Set(cards.map(\.id))
        finishedSheets = nil
        open?.saveNow()
        queue.add(project.cards.filter { ids.contains($0.id) }.map { PrintQueue.Item(project: project, card: $0) })
        if !isTrial { UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in } }
    }

    // MARK: Coming back

    /// Writes a print into its project, open or not.
    private func keep(_ record: PrintRecord, of id: UUID) {
        if let open, open.project.id == id { open.project.prints.append(record); open.saveNow(); return }
        guard var project = try? store.load(id) else { return }
        project.prints.append(record)
        store.save(project); store.finish(); reload()
        open?.printedElsewhere = printedElsewhere(than: open?.project.id)
    }

    /// Photos printed in other projects, by file, with the name of the project.
    func printedElsewhere(than id: UUID?) -> [String: String] {
        var found: [String: String] = [:]
        for project in projects where project.id != id {
            let printed = project.prints.reduce(into: Set<UUID>()) { if $1.counts { $0.formUnion($1.photoIDs) } }
            for photo in project.photos where printed.contains(photo.id) && found[photo.path] == nil { found[photo.path] = project.name ?? "Quick Print" }
        }
        return found
    }

    private func tell(_ notice: PrintQueue.Notice) {
        let text: (String, String)? = switch notice {
        case .needs(.unconfirmed): ("Please check", "Did the last sheet come out right?")
        case .needs(.failed(let why)): ("Printing Stopped", why)
        case .needs: nil
        case .printerWaits(let what): (what.label, what.help(sheets: queue.sheetsLeft))
        case .finished(let sheets): ("Printing Finished", counted(sheets, "sheet", "sheets"))
        }
        if case .finished(let sheets) = notice { finishedSheets = sheets }
        guard let text, !isTrial, !NSApp.isActive else { return }
        let content = UNMutableNotificationContent()
        content.title = text.0 + (queue.isTest ? " (Test)" : ""); content.body = text.1; content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "queue", content: content, trigger: nil))
    }
}

extension Attention {
    /// What the printer reports.
    var label: String {
        switch self {
        case .noPaper: "Out of paper"
        case .noRibbon: "The ink cassette is empty or missing"
        case .noCassette: "The paper cassette is missing"
        case .coverOpen: "A cover on the printer is open"
        case .wrongPaper: "Paper and ink cassette do not match"
        case .paused: "The SELPHY is paused in macOS"
        case .jam: "Paper jam"
        case .offline: "The printer cannot be reached"
        case .other: "The printer needs your attention"
        }
    }

    func help(sheets: Int) -> String {
        let left = "\(counted(sheets, "sheet", "sheets")) left."
        return switch self {
        case .noPaper: "Add paper to continue. " + left
        case .noRibbon: "Insert a new one to continue. " + left
        case .noCassette: "Put it back in to continue. " + left
        case .coverOpen: "Close it to continue. " + left
        case .wrongPaper: "Insert postcard paper and the matching ink cassette. " + left
        case .paused: "Open “Printers & Scanners” in System Settings and resume it. " + left
        case .jam, .other: "Please check the printer’s display. " + left
        case .offline: "Is it turned on and connected to Wi-Fi? " + left
        }
    }
}
