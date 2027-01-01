import Foundation
import Observation
import SelphyCore

/// Cards on their way to paper, one sheet after the other. Belongs to the app, not to a project: it goes on when another
/// project is opened. What it knows is written down at every step, so that nothing is lost or printed twice.
@MainActor @Observable
public final class PrintQueue {
    public nonisolated static let ribbons = [36, 54]

    /// A card as it was when it was sent off; later changes do not reach it.
    public struct Item: Codable, Equatable, Identifiable, Sendable {
        public var id = UUID()
        public var project: UUID, projectName: String?
        public var card: Card, photos: [Photo]
        public var copies: Int, done = 0
        /// Not a card but the sheet that shows how the paper lies in the printer.
        public var isMeasuring: Bool?

        /// The measuring sheet belongs to no project.
        public static func measuring() -> Item {
            var item = Item(project: Project(name: nil), card: Card(layout: .borderless, orientation: .portrait, slots: []))
            item.isMeasuring = true
            return item
        }
        public init(project: Project, card: Card) {
            self.project = project.id; projectName = project.name; self.card = card; copies = max(1, card.copies)
            photos = card.photoIDs.compactMap { id in project.photos.first { $0.id == id } }
        }
        public var left: Int { copies - done }
        public var title: String { isMeasuring == true ? "Test Chart" : photos.prefix(3).map { ($0.name as NSString).deletingPathExtension }.joined(separator: ", ") + (photos.count > 3 ? " …" : "") }
    }

    /// Why nothing goes on until somebody does something.
    public enum Halt: Codable, Equatable, Sendable {
        case byHand
        /// The app was closed while sheets were waiting.
        case restarted
        /// Did the last sheet come out?
        case unconfirmed
        case failed(String)
    }

    public enum Phase: Equatable, Sendable {
        case idle, preparing
        case printing(since: Date)
        case waiting(Attention)
        case halted(Halt)
    }

    private struct Sheet: Codable, Equatable { var item: UUID, job: Int?, start: Date }
    private struct Memory: Codable {
        var items: [Item] = [], sheet: Sheet?, halt: Halt?
        var ribbonSize = 36, sinceRibbon = 0, total: Int?
        var times: [Double] = [], done = 0

        init() {}
        init(from decoder: any Decoder) throws {
            let from = try decoder.container(keyedBy: CodingKeys.self)
            items = try from.decode([Item].self, forKey: .items); sheet = try from.decodeIfPresent(Sheet.self, forKey: .sheet)
            // An older version stopped for reasons that no longer exist: then it simply waits for a click.
            halt = from.contains(.halt) ? (try? from.decode(Halt.self, forKey: .halt)) ?? .restarted : nil
            ribbonSize = try from.decode(Int.self, forKey: .ribbonSize)
            sinceRibbon = try from.decodeIfPresent(Int.self, forKey: .sinceRibbon) ?? 0; total = try from.decodeIfPresent(Int.self, forKey: .total)
            times = try from.decode([Double].self, forKey: .times); done = try from.decode(Int.self, forKey: .done)
        }
    }

    private var memory: Memory { didSet { save() } }
    public private(set) var phase = Phase.idle
    /// Stop when the sheet being printed is finished.
    public private(set) var isPausing = false
    /// Simulated sheets: their ticks are not real.
    public let isTest: Bool

    /// Called for every sheet that ended, with the project it belongs to.
    @ObservationIgnored public var record: (PrintRecord, UUID) -> Void = { _, _ in }
    public enum Notice: Equatable, Sendable { case needs(Halt), printerWaits(Attention), finished(sheets: Int) }
    @ObservationIgnored public var notice: (Notice) -> Void = { _ in }

    @ObservationIgnored private let printer: any SheetPrinter
    @ObservationIgnored private let file: URL?
    @ObservationIgnored private let firstGuess: @Sendable () -> Double
    @ObservationIgnored private let make: @Sendable (Item) async throws -> Data
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var ready: (card: Card, photos: [Photo], sheet: Task<Data, any Error>)?
    @ObservationIgnored private var isDiscarding = false
    /// Something changed while the last step was ending: look once more.
    @ObservationIgnored private var isWanted = false

    /// `file`: where the queue remembers itself. `seconds`: how long a sheet takes as long as none was timed.
    public init(printer: any SheetPrinter, file: URL?, isTest: Bool, seconds: @escaping @Sendable () -> Double = { 60 },
                make: @escaping @Sendable (Item) async throws -> Data = { try await PrintQueue.sheet($0) }) {
        self.printer = printer; self.file = file; self.isTest = isTest; firstGuess = seconds; self.make = make
        memory = file.flatMap { try? JSONDecoder().decode(Memory.self, from: Data(contentsOf: $0)) } ?? Memory()
        if let halt = memory.halt { phase = .halted(halt) } else if !memory.items.isEmpty {
            memory.halt = .restarted; phase = .halted(.restarted)
        }
        // A sheet that was under way is followed to its end; the others wait for a click.
        if memory.sheet != nil { run() }
    }

    private func save() { if let file { try? JSONEncoder().encode(memory).write(to: file, options: .atomic) } }

    /// The finished sheet of an item, exactly as the preview shows it.
    public nonisolated static func sheet(_ item: Item, printer: PrinterProfile? = nil, shift: PaperShift = .none) async throws -> Data {
        try await Task.detached(priority: .userInitiated) {
            if item.isMeasuring == true { return try SheetJPEG.encode(MeasureSheet.sheet(shift)) }
            let needsProfile = item.photos.contains { $0.printProfile != .neutral }
            guard printer != nil || !needsProfile else { throw QueueError.noProfile }
            let paper = try SheetRenderer.paper(item.card, printer: printer) { id in
                guard let photo = item.photos.first(where: { $0.id == id }) else { throw QueueError.missing("A photo") }
                guard let url = PhotoLocator.url(of: photo) else { throw QueueError.missing("“\(photo.name)”") }
                return .init(url: url, photo: photo)
            }
            return try SheetJPEG.encode(SheetRenderer.sheet(from: paper, origin: shift.origin))
        }.value
    }

    public enum QueueError: LocalizedError {
        case missing(String), noProfile
        public var errorDescription: String? {
            switch self {
            case .missing(let name): "\(name) could not be found."
            case .noProfile: "This photo needs the printer profile, which is missing. Choose it in the Color tab."
            }
        }
    }

    // MARK: What there is

    public var items: [Item] { memory.items }
    /// The item whose sheet is in the printer.
    public var currentID: UUID? { memory.sheet?.item }
    /// Only an estimate to look at. Nothing ever stops because of it: the printer knows better.
    public var ribbon: Int { max(0, memory.ribbonSize - memory.sinceRibbon) }
    /// Sheets that came out, ever and since the ribbon was changed.
    public var printedTotal: Int { memory.total ?? 0 }
    public var printedSinceRibbon: Int { memory.sinceRibbon }
    /// What was printed before the queue began to count.
    public func startTotal(at count: Int) { if memory.total == nil { memory.total = count } }
    public var ribbonSize: Int { memory.ribbonSize }
    public var isActive: Bool { !memory.items.isEmpty }
    public var sheetsLeft: Int { memory.items.reduce(0) { $0 + $1.left } }
    /// Of what was sent off since the queue was last empty.
    public var sheetsDone: Int { memory.done }
    public var sheetsTotal: Int { memory.done + sheetsLeft }

    /// Learned from the last sheets: the one in the middle, so that a single slow one does not count.
    public var secondsPerSheet: Double { memory.times.isEmpty ? firstGuess() : memory.times.sorted()[memory.times.count / 2] }
    /// How far the sheet in the printer is, by the clock. Never quite finished before it is.
    public func progress(at now: Date) -> Double {
        guard case .printing(let since) = phase else { return 0 }
        return min(0.97, max(0, now.timeIntervalSince(since) / secondsPerSheet))
    }
    public func secondsLeft(at now: Date) -> Double { max(0, (Double(sheetsLeft) - progress(at: now)) * secondsPerSheet) }

    // MARK: What can be done

    public func add(_ items: [Item]) {
        guard !items.isEmpty else { return }
        if memory.items.isEmpty { memory.done = 0; memory.halt = nil; isPausing = false }
        memory.items += items
        run()
    }

    public func pause() {
        if memory.sheet != nil || task != nil { isPausing = true } else if isActive { halt(.byHand, tells: false) }
    }

    /// Goes on after a pause, or tries again after a failure.
    public func resume() {
        isPausing = false
        guard memory.halt != .unconfirmed else { return }
        memory.halt = nil
        run()
    }

    /// Corrects the estimate.
    public func setRibbon(left: Int, of size: Int) { memory.ribbonSize = size; memory.sinceRibbon = size - min(max(0, left), size) }
    public func ribbonChanged() { memory.sinceRibbon = 0 }

    public enum Answer: Sendable { case cameOut, again, skip }
    /// About the sheet that could not be confirmed, or that failed.
    public func answer(_ answer: Answer) {
        guard let item = memory.items.first else { return }
        switch answer {
        case .cameOut: record(entry(item, .byHand, job: nil), item.project); count(item.id)
        case .skip: count(item.id, isPrinted: false)
        case .again: break
        }
        memory.halt = nil; isPausing = false
        if memory.items.isEmpty { finish() } else { run() }
    }

    /// Takes an item out. Of the one being printed only the further copies.
    public func remove(_ id: UUID) {
        guard let index = memory.items.firstIndex(where: { $0.id == id }) else { return }
        if id == currentID { memory.items[index].copies = memory.items[index].done + 1 } else { memory.items.remove(at: index) }
        if memory.items.isEmpty { memory.halt = nil; phase = .idle } else { prepareNext() }
    }

    public func setCopies(_ copies: Int, of id: UUID) {
        guard let index = memory.items.firstIndex(where: { $0.id == id }) else { return }
        memory.items[index].copies = min(99, max(copies, memory.items[index].done + 1))
    }

    /// The one being printed stays first.
    public func move(_ id: UUID, to place: Int) {
        guard let from = memory.items.firstIndex(where: { $0.id == id }), id != currentID else { return }
        let item = memory.items.remove(at: from)
        memory.items.insert(item, at: min(max(place, currentID == nil ? 0 : 1), memory.items.count))
        prepareNext()
    }

    /// Everything that is not in the printer yet goes.
    public func discardWaiting() {
        guard let current = currentID, var item = memory.items.first(where: { $0.id == current }) else { memory.items = []; memory.halt = nil; isPausing = false; phase = task == nil ? .idle : phase; return }
        item.copies = item.done + 1
        memory.items = [item]
    }

    /// Stops the sheet in the printer as well; it is lost.
    public func cancelAll() {
        discardWaiting()
        guard let job = memory.sheet?.job else { return }
        isDiscarding = true
        Task { await printer.cancel(job) }
    }

    // MARK: Going on

    private func run() {
        isWanted = true
        // At once, so that nobody sees the old state after a click.
        if memory.sheet == nil, memory.halt == nil, !memory.items.isEmpty { phase = .preparing }
        guard task == nil else { return }
        task = Task { [weak self] in
            // A long wedding must not end because the Mac falls asleep.
            let awake = ProcessInfo.processInfo.beginActivity(options: [.idleSystemSleepDisabled, .userInitiatedAllowingIdleSystemSleep], reason: "Printing")
            while let self {
                self.isWanted = false
                let goesOn = await self.step()
                if !goesOn, !self.isWanted { self.task = nil; break }
            }
            ProcessInfo.processInfo.endActivity(awake)
        }
    }

    /// One sheet. False: nothing more to do for now.
    private func step() async -> Bool {
        if let sheet = memory.sheet { return await follow(sheet) }
        guard let item = memory.items.first else { phase = .idle; return false }
        if let halt = memory.halt { phase = .halted(halt); return false }
        if isPausing { return halt(.byHand, tells: false) }

        phase = .preparing
        let data: Data
        do { data = try await prepared(item).value } catch {
            ready = nil
            return memory.items.first?.id == item.id ? halt(.failed((error as? LocalizedError)?.errorDescription ?? "The sheet could not be prepared.")) : true
        }
        // In the meantime it may have been moved, removed or paused.
        guard memory.items.first?.id == item.id, memory.halt == nil, !isPausing else { return true }
        // Written down before it is sent: if the app dies now, it asks instead of printing twice.
        memory.sheet = Sheet(item: item.id, job: nil, start: .now)
        do {
            let job = try await printer.submit(data, title: item.title)
            memory.sheet?.job = job
        } catch {
            memory.sheet = nil
            return halt(.failed((error as? LocalizedError)?.errorDescription ?? "The printer did not accept the sheet: \(error.localizedDescription)"))
        }
        prepareNext()
        return true
    }

    private func follow(_ sheet: Sheet) async -> Bool {
        guard let item = memory.items.first(where: { $0.id == sheet.item }) else { memory.sheet = nil; return true }
        var outcome = SheetOutcome.unconfirmed, start = sheet.start, wasSmooth = true, needsRibbon = false
        if let job = sheet.job {
            phase = .printing(since: start)
            for await state in printer.states(of: job) {
                switch state {
                case .printing:
                    if case .waiting = phase { start = .now }
                    phase = .printing(since: start)
                case .attention(let what):
                    wasSmooth = false
                    if what == .noRibbon { needsRibbon = true }
                    phase = .waiting(what); notice(.printerWaits(what))
                case .finished(let end): outcome = end
                }
            }
        }
        // It went on, so there is a new ribbon in it.
        if needsRibbon, outcome == .confirmed { memory.sinceRibbon = 0 }
        memory.sheet = nil
        let wasDiscarded = isDiscarding
        isDiscarding = false
        switch outcome {
        case .confirmed:
            if wasSmooth { memory.times = (memory.times + [Date.now.timeIntervalSince(start)]).suffix(9) }
            record(entry(item, .confirmed, job: sheet.job), item.project); count(item.id)
            if memory.items.isEmpty { finish(); return false }
            return true
        case .unconfirmed: return halt(.unconfirmed)
        case .cancelled, .failed:
            record(entry(item, .failed, job: sheet.job), item.project)
            // Stopped here in the app: nothing to ask.
            if wasDiscarded { memory.items.removeAll { $0.id == item.id }; if memory.items.isEmpty { phase = .idle; return false }; return true }
            if case .failed(let text) = outcome { return halt(.failed(text)) }
            return halt(.failed("Printing was canceled."))
        }
    }

    private func entry(_ item: Item, _ outcome: PrintRecord.Outcome, job: Int?) -> PrintRecord {
        PrintRecord(cardID: item.card.id, photoIDs: item.card.photoIDs, date: .now, layout: item.card.layout, job: job, outcome: outcome, isTest: isTest)
    }

    private func count(_ id: UUID, isPrinted: Bool = true) {
        guard let index = memory.items.firstIndex(where: { $0.id == id }) else { return }
        if isPrinted { memory.items[index].done += 1; memory.done += 1; memory.sinceRibbon += 1; memory.total = (memory.total ?? 0) + 1 } else { memory.items[index].copies -= 1 }
        if memory.items[index].left <= 0 { memory.items.remove(at: index) }
    }

    private func finish() { phase = .idle; ready = nil; isPausing = false; notice(.finished(sheets: memory.done)) }

    @discardableResult private func halt(_ why: Halt, tells: Bool = true) -> Bool {
        memory.halt = why; isPausing = false; phase = .halted(why)
        if tells { notice(.needs(why)) }
        return false
    }

    // MARK: Preparing ahead

    private func prepared(_ item: Item) -> Task<Data, any Error> {
        if let ready, ready.card == item.card, ready.photos == item.photos { return ready.sheet }
        ready?.sheet.cancel()
        let make = make, sheet = Task { try await make(item) }
        ready = (item.card, item.photos, sheet)
        return sheet
    }

    /// The next sheet is made while this one is printed.
    private func prepareNext() {
        guard memory.sheet != nil, let first = memory.items.first else { return }
        let next = first.id == currentID && first.left <= 1 ? memory.items.dropFirst().first : first
        if let next { _ = prepared(next) }
    }
}
