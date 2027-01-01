import Foundation
import SelphyCore

/// The real SELPHY. Sends a sheet through the print system of the Mac and follows it until the printer itself says how
/// it ended. The way of reasoning is adapted from selphyC1500print, MIT, (c) 2026 Michele Spinolo, see LICENSES/.
public struct SelphyPrinter: SheetPrinter {
    /// Why a sheet is not even sent.
    public enum Refusal: LocalizedError, Equatable {
        case locked, noAnswer, noPrinter, noPaper, notAccepting, badSheet, notSent(String)
        public var errorDescription: String? {
            switch self {
            case .locked: "Nothing is ever really printed in practice mode."
            case .noAnswer: "The macOS print system is not responding. Restart your Mac if this continues."
            case .noPrinter: "No SELPHY is set up on this Mac. Add it in System Settings under “Printers & Scanners”."
            case .noPaper: "macOS does not offer borderless postcards for your SELPHY. Remove it under “Printers & Scanners” and add it again."
            case .notAccepting: "macOS is not accepting print jobs for your SELPHY right now. Check “Printers & Scanners” in System Settings."
            case .badSheet: "The finished sheet has the wrong size."
            case .notSent(let why): "macOS did not accept the sheet" + (why.isEmpty ? "." : ": \(why)")
            }
        }
    }

    /// How long things take. Tests are in more of a hurry.
    struct Tempo: Sendable {
        /// Between two looks at the job.
        var look = 2.0
        /// Between two questions to the printer whether it is there.
        var ask = 10.0
        /// So long nothing is said about a printer that does not answer: it is often just waking up.
        var patience = 30.0
        /// So long the printer's own word is waited for at the end, when it had answered before.
        var lastWord = 45.0
        /// No sheet is faster. Canon says 41 seconds.
        var fastest = 35.0
    }

    private let system: PrintSystem, tempo: Tempo, log: PrintLog?

    /// `log`: a small text file with everything the printer said, to understand what went wrong.
    public init(log: URL?) { self.init(system: .mac, log: log) }
    init(system: PrintSystem, tempo: Tempo = Tempo(), log: URL? = nil) { self.system = system; self.tempo = tempo; self.log = log.map(PrintLog.init) }

    public func submit(_ jpeg: Data, title: String) async throws -> Int {
        guard SheetJPEG.isSheet(jpeg) else { throw Refusal.badSheet }
        let system = system, name = Self.name(for: title)
        let result = await Waiting.run { () -> Result<Int, any Error> in
            Result {
                let queue: PrintSystem.Queue
                switch system.queue() { case .found(let found): queue = found; case .none: throw Refusal.noPrinter; case .silent: throw Refusal.noAnswer }
                guard queue.isAccepting else { throw Refusal.notAccepting }
                guard system.knowsPaper(queue) != false else { throw Refusal.noPaper }
                return try system.send(jpeg, name, queue)
            }
        }
        switch result {
        case .success(let job): log?.write("Job \(job) sent: \(name)")
        case .failure(let error): log?.write("Not sent: \(error.localizedDescription)")
        }
        return try result.get()
    }

    /// Every sheet has a name of its own, so that the printer's word about it cannot be taken for another's.
    static func name(for title: String) -> String {
        let plain = title.filter { !$0.isNewline }.prefix(50), code = String((0..<6).map { _ in "ABCDEFGHJKLMNPQRSTUVWXYZ23456789".randomElement()! })
        return "\(plain) [\(code)]"
    }

    public func cancel(_ job: Int) async {
        let system = system
        log?.write("Canceling job \(job)")
        await Waiting.run { if case .found(let queue) = system.queue() { system.cancel(job, queue) } }
    }

    public func states(of job: Int) -> AsyncStream<SheetState> {
        AsyncStream { stream in
            let task = Task {
                var last: SheetState?
                func tell(_ state: SheetState) { if state != last { stream.yield(state); last = state; log?.write("Job \(job): \(state)") } }
                let outcome = await follow(job, tell: tell)
                if !Task.isCancelled { tell(.finished(outcome)) }
                stream.finish()
            }
            stream.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: Following a sheet

    private func follow(_ number: Int, tell: (SheetState) -> Void) async -> SheetOutcome {
        let system = system, evidence = Evidence()
        var queue: PrintSystem.Queue?, lost = 0, unreachableSince: Date?, reasons: [String]?
        let asking = Task {
            while !Task.isCancelled {
                if let queue = await evidence.queue { await evidence.note(isThere: Waiting.run { system.isThere(queue) }) }
                try? await Task.sleep(for: .seconds(await evidence.queue == nil ? tempo.look : tempo.ask))
            }
        }
        defer { asking.cancel() }

        while !Task.isCancelled {
            let known = queue
            let (nowQueue, found) = await Waiting.run { () -> (PrintSystem.Queue?, PrintSystem.Answer<PrintSystem.Job>) in
                // A queue that was removed meanwhile may still know the job.
                var now = known
                if case .found(let found) = system.queue() { now = found }
                return (now, now.map { system.job(number, $0) } ?? .silent)
            }
            queue = nowQueue
            if let nowQueue { await evidence.know(nowQueue) }
            guard let queue, case .found(let job) = found else {
                // Once may be bad luck; if it stays that way nobody can say anything about the sheet.
                lost += 1
                if lost >= 5 { return .unconfirmed }
                try? await Task.sleep(for: .seconds(tempo.look))
                continue
            }
            lost = 0
            if queue.reasons != reasons { reasons = queue.reasons; log?.write("Job \(number): \(job.state), reported: \(queue.reasons.isEmpty ? "nothing" : queue.reasons.joined(separator: ", "))") }

            switch job.state {
            case .cancelled: return .cancelled
            case .aborted: return .failed("macOS canceled the print.")
            case .completed: return await lastWord(on: job, queue: queue, evidence: evidence, tell: tell)
            case .pending, .held, .processing, .stopped:
                // While it waits for its turn the queue only remembers what was wrong with an earlier sheet.
                let isInPrinter = job.state == .processing || job.state == .stopped
                var need = isInPrinter ? Attention.need(in: queue.reasons) : nil
                if need != nil { await evidence.needed() }
                let (isAnswering, isSilent) = await evidence.presence
                if isSilent || !isAnswering && queue.reasons.contains(where: Attention.isUnreachable) {
                    let since = unreachableSince ?? .now
                    unreachableSince = since
                    if need == nil, Date.now.timeIntervalSince(since) >= tempo.patience { need = .offline }
                } else { unreachableSince = nil }
                if need == nil, queue.isStopped || job.state == .stopped { need = .paused }
                tell(need.map { .attention($0) } ?? .printing)
            }
            try? await Task.sleep(for: .seconds(tempo.look))
        }
        return .unconfirmed
    }

    /// The print system calls the job done. That alone means little: it says so too when the sheet was cancelled at the
    /// printer, or lost because somebody switched it off. The printer's own word decides, and in doubt the person in front of it.
    private func lastWord(on job: PrintSystem.Job, queue: PrintSystem.Queue, evidence: Evidence, tell: (SheetState) -> Void) async -> SheetOutcome {
        let system = system, ended = job.ended ?? .now, start = Date.now
        var tries = 0, why = ""
        // Only a sheet that went smoothly and took as long as a sheet takes is believed without the printer's word.
        func course() async -> (seconds: Double, isSmooth: Bool) {
            let seconds = ended.timeIntervalSince(max(job.created, await evidence.lastNeed ?? .distantPast))
            return (seconds, await !evidence.wentSilent && seconds >= tempo.fastest)
        }
        while !Task.isCancelled {
            // Both at once: each takes seconds when nobody answers.
            async let there = Waiting.run { system.isThere(queue) }
            let word = await Waiting.run { system.ending(job.title, queue) }
            if case .found(let ending) = word {
                log?.write("The printer says: \(ending.state)\(ending.isTimed ? ", with a time" : "")")
                switch ending.state {
                case .cancelled: return .cancelled
                case .aborted: return .failed("The printer stopped the sheet.")
                case .completed:
                    // Without a time it may speak of what it knew before it was switched off.
                    let wentSilent = await evidence.wentSilent
                    return ending.isTimed || !wentSilent ? .confirmed : .unconfirmed
                default: break
                }
            }
            // It may list the job a moment later, or be out of reach for a moment.
            tries += 1
            let isThere = await there
            await evidence.note(isThere: isThere)
            let hasAnswered = await evidence.hasAnswered
            why = if case .silent = word { hasAnswered ? "does not answer the question about the sheet" : "cannot be reached directly" } else { "does not list the sheet" }
            // Each question takes seconds and holds up the next sheet. After a smooth one a second is enough, in doubt it is asked on.
            let enough = await course().isSmooth ? 2 : 4
            if isThere ? tries >= enough : Date.now.timeIntervalSince(start) >= tempo.lastWord { break }
            if !hasAnswered {
                // It was asked all through the print and never said a word: asking on would only hold up the next sheet.
                if case .silent = word { break }
                if tries >= enough { break }
            }
            try? await Task.sleep(for: .seconds(tempo.look))
        }
        let (seconds, isSmooth) = await course()
        log?.write("No word from the printer, it \(why) (asked \(tries) times). Took \(Int(seconds)) s, \(isSmooth ? "went smoothly" : "doubtful")")
        return isSmooth ? .confirmed : .unconfirmed
    }

    /// What was seen while the sheet was printed.
    private actor Evidence {
        private(set) var queue: PrintSystem.Queue?
        private(set) var hasAnswered = false, wentSilent = false, lastNeed: Date?
        private var misses = 0

        func know(_ queue: PrintSystem.Queue) { self.queue = queue }
        func needed() { lastNeed = .now }
        /// One lost question means nothing, and a printer that never answered (a cable, no permission) cannot fall silent.
        func note(isThere: Bool) {
            misses = isThere ? 0 : misses + 1
            hasAnswered = hasAnswered || isThere
            wentSilent = wentSilent || isSilent
        }
        private var isSilent: Bool { hasAnswered && misses >= 2 }
        var presence: (isAnswering: Bool, isSilent: Bool) { (hasAnswered && misses == 0, isSilent) }
    }
}

extension Attention {
    /// A reason without the severity IPP adds to it ("media-empty-error").
    private static func plain(_ reason: String) -> String {
        for end in ["-error", "-warning", "-report"] where reason.hasSuffix(end) { return String(reason.dropLast(end.count)) }
        return reason
    }

    /// Over Wi-Fi these show up for some seconds in most prints.
    static func isUnreachable(_ reason: String) -> Bool { ["connecting-to-device", "offline", "timed-out", "shutdown"].contains(plain(reason)) }

    /// What somebody has to do at the printer; nil when none of the reasons asks for it.
    static func need(in reasons: [String]) -> Attention? {
        let known: [(Attention, [String])] = [
            (.jam, ["media-jam"]), (.noCassette, ["input-tray-missing"]), (.noPaper, ["media-empty", "media-needed"]),
            (.noRibbon, ["marker-supply-empty", "marker-supply-missing", "toner-empty"]), (.coverOpen, ["door-open", "cover-open", "interlock-open"]),
            (.wrongPaper, ["media-size-mismatch", "media-type-mismatch", "media-mismatch"]),
        ]
        let plain = Set(reasons.map(plain))
        if let found = known.first(where: { !plain.isDisjoint(with: $0.1) }) { return found.0 }
        // Not one known here, but it stops the printer. Those of the print system itself are no use to anybody.
        return reasons.contains { $0.hasSuffix("-error") && !isUnreachable($0) && !$0.hasPrefix("cups-") && !$0.hasPrefix("com.apple.") } ? .other : nil
    }
}

/// Lines with a time, in a text file that never grows large.
final class PrintLog: Sendable {
    private let file: URL
    private let queue = DispatchQueue(label: "print-log")
    init(file: URL) { self.file = file }

    /// "2026-12-31 18:12:32", by the clock of the Mac.
    static var stamp: Date.ISO8601FormatStyle { .init(timeZone: .current).year().month().day().dateSeparator(.dash).dateTimeSeparator(.space).time(includingFractionalSeconds: false) }

    func write(_ line: String) {
        let now = Date.now
        queue.async { [file] in
            let text = "\(now.formatted(Self.stamp))  \(line)\n"
            var old = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
            if old.count > 200_000 { old = String(old.suffix(100_000)) }
            try? (old + text).write(to: file, atomically: true, encoding: .utf8)
        }
    }
    /// For tests.
    var text: String { queue.sync { (try? String(contentsOf: file, encoding: .utf8)) ?? "" } }
}
