import CPrintQueue
import Foundation

/// Everything outside the app that a sheet depends on: the print system of the Mac, and the SELPHY itself. Every
/// question waits for somebody else, so it is never asked on the main thread. Tests put their own answers here.
struct PrintSystem: Sendable {
    struct Queue: Equatable, Sendable {
        var name: String
        /// Stopped in macOS, or by the printer.
        var isStopped = false
        var isAccepting = true
        /// What the printer reports (IPP printer-state-reasons), without "none".
        var reasons: [String] = []
        /// Where the queue sends its jobs.
        var address = ""
    }

    struct Job: Equatable, Sendable {
        enum State: Int32, Sendable { case pending = 3, held, processing, stopped, cancelled, aborted, completed }
        var state: State, title: String, created: Date, ended: Date?
    }

    /// The printer's own word about a job.
    struct Ending: Equatable, Sendable {
        var state: Job.State
        /// It says when that was.
        var isTimed = false
    }

    enum Answer<Value: Sendable>: Sendable {
        case found(Value), none
        /// Nobody answered: nothing is known.
        case silent
    }

    var queue: @Sendable () -> Answer<Queue>
    /// Whether the queue knows the borderless Postcard; nil: not known.
    var knowsPaper: @Sendable (Queue) -> Bool?
    var send: @Sendable (_ jpeg: Data, _ title: String, Queue) throws -> Int
    var job: @Sendable (Int, Queue) -> Answer<Job>
    var cancel: @Sendable (Int, Queue) -> Void
    /// Whether the printer itself is there right now.
    var isThere: @Sendable (Queue) -> Bool
    /// `none`: it answers, but does not list the sheet.
    var ending: @Sendable (_ title: String, Queue) -> Answer<Ending>
}

extension PrintSystem {
    /// Only the app itself prints, and never while it is started for trying things out. Tests have another bundle.
    static var mayPrint: Bool {
        ["com.fabiojock.SelphyPrints", "com.fabiojock.SelphyPrints.beta"].contains(Bundle.main.bundleIdentifier) && ProcessInfo.processInfo.environment["SELPHY_DATA_DIR"] == nil
    }

    /// The real thing. The only place in the code that can print.
    static let mac = PrintSystem(
        queue: {
            var info = selphy_queue_info()
            guard selphy_find_queue(&info) == 1 else { return .silent }
            guard info.found == 1 else { return .none }
            let reasons = text(info.reasons).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && $0 != "none" }
            return .found(Queue(name: text(info.queue), isStopped: info.state == 5, isAccepting: info.accepting != 0, reasons: reasons, address: text(info.device_uri)))
        },
        knowsPaper: { switch selphy_queue_borderless($0.name) { case 1: true; case 0: false; default: nil } },
        send: { jpeg, title, queue in
            guard mayPrint else { throw SelphyPrinter.Refusal.locked }
            var problem = [CChar](repeating: 0, count: 512)
            let job = jpeg.withUnsafeBytes { selphy_send_sheet(queue.name, $0.baseAddress, $0.count, title, &problem, problem.count) }
            guard job > 0 else { throw SelphyPrinter.Refusal.notSent(text(problem)) }
            return Int(job)
        },
        job: { number, queue in
            var buffer = [selphy_job_info](repeating: selphy_job_info(), count: 200)
            func look(_ ask: (UnsafePointer<CChar>, UnsafeMutablePointer<selphy_job_info>, Int32) -> Int32) -> Answer<Job> {
                let count = ask(queue.name, &buffer, Int32(buffer.count))
                guard count >= 0 else { return .silent }
                guard let info = buffer.prefix(Int(count)).first(where: { $0.id == number }), let state = Job.State(rawValue: info.state) else { return .none }
                return .found(Job(state: state, title: text(info.title), created: Date(timeIntervalSince1970: Double(info.creation_time)),
                                  ended: info.completed_time > 0 ? Date(timeIntervalSince1970: Double(info.completed_time)) : nil))
            }
            // The whole history is only read once the job has left the short list.
            if case .found(let job) = look({ selphy_queue_active_jobs($0, $1, $2) }) { return .found(job) }
            return look { selphy_queue_jobs($0, $1, $2) }
        },
        cancel: { _ = selphy_cancel_job($1.name, Int32(clamping: $0)) },
        isThere: { PrinterAddress($0.address)?.host().flatMap { CanonStatus.menu(of: $0) } != nil },
        ending: { title, queue in
            guard let place = PrinterAddress(queue.address)?.endpoint() else { return .silent }
            var state: Int32 = 0, ago: Int32 = -1
            let answer = selphy_printer_finished_job(place.host, Int32(clamping: place.port), place.isEncrypted ? 1 : 0, "/ipp/print", title, 4000, &state, &ago)
            guard answer >= 0 else { return .silent }
            guard answer == 1, let state = Job.State(rawValue: state) else { return .none }
            return .found(Ending(state: state, isTimed: ago >= 0))
        })

    /// A fixed array of C characters.
    private static func text<T>(_ characters: T) -> String { withUnsafeBytes(of: characters) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) } }
    private static func text(_ characters: [CChar]) -> String { characters.withUnsafeBytes { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) } }
}

/// Work that waits for others: on threads of its own, not on those the app computes with.
enum Waiting {
    private static let threads = DispatchQueue(label: "selphy-waiting", qos: .userInitiated, attributes: .concurrent)
    static func run<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { waiting in threads.async { waiting.resume(returning: work()) } }
    }
}
