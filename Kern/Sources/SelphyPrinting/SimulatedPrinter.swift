import Foundation

/// Takes sheets like a printer, but writes them into a folder. Remembers its jobs in a file, so that they go on
/// after the app was closed, as they would on paper.
public actor SimulatedPrinter: SheetPrinter {
    public enum Fault: String, Codable, CaseIterable, Sendable { case noPaper, noRibbon, failure, cancelledAtPrinter, unconfirmed }

    private struct Job: Codable { var number: Int, start: Date, seconds: Double, fault: Fault?, isDone = false, isCancelled = false }

    public nonisolated let folder: URL
    private let seconds: @Sendable () -> Double
    private var jobs: [Job]
    private var next: Fault?
    private var file: URL { folder.appending(path: ".testdrucker.json") }

    /// `seconds`: how long a sheet takes.
    public init(folder: URL, seconds: @escaping @Sendable () -> Double) {
        self.folder = folder; self.seconds = seconds
        jobs = (try? JSONDecoder().decode([Job].self, from: Data(contentsOf: folder.appending(path: ".testdrucker.json")))) ?? []
    }

    /// Happens halfway through the sheet being printed, else through the next one.
    public func provoke(_ fault: Fault) {
        if let index = jobs.lastIndex(where: { !$0.isDone && !$0.isCancelled && $0.fault == nil }) { jobs[index].fault = fault; save() } else { next = fault }
    }

    public func submit(_ jpeg: Data, title: String) throws -> Int {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let number = (jobs.last?.number ?? 0) + 1
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX"); format.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let name = title.map { "/:\\".contains($0) ? "-" : String($0) }.joined().prefix(80)
        try jpeg.write(to: folder.appending(path: "\(format.string(from: .now)) Sheet \(number) \(name).jpg"), options: .atomic)
        jobs = jobs.suffix(20) + [Job(number: number, start: .now, seconds: seconds(), fault: next)]
        next = nil
        save()
        return number
    }

    private func save() { try? JSONEncoder().encode(jobs).write(to: file, options: .atomic) }

    private func state(of number: Int) -> SheetState {
        guard let index = jobs.firstIndex(where: { $0.number == number }) else { return .finished(.unconfirmed) }
        let job = jobs[index], elapsed = Date.now.timeIntervalSince(job.start)
        func end(_ outcome: SheetOutcome) -> SheetState { if !jobs[index].isDone { jobs[index].isDone = true; save() }; return .finished(outcome) }
        if job.isCancelled { return end(.cancelled) }
        if elapsed >= job.seconds / 2 {
            switch job.fault {
            case .noPaper: return .attention(.noPaper)
            case .noRibbon: return .attention(.noRibbon)
            case .failure: return end(.failed("Simulated error"))
            case .cancelledAtPrinter: return end(.cancelled)
            case .unconfirmed where elapsed >= job.seconds: return end(.unconfirmed)
            default: break
            }
        }
        return elapsed >= job.seconds ? end(.confirmed) : .printing
    }

    public nonisolated func states(of job: Int) -> AsyncStream<SheetState> {
        AsyncStream { stream in
            let task = Task {
                var last: SheetState?
                while !Task.isCancelled {
                    let now = await self.state(of: job)
                    if now != last { stream.yield(now); last = now }
                    if case .finished = now { break }
                    try? await Task.sleep(for: .milliseconds(max(5, min(200, self.seconds() * 20))))
                }
                stream.finish()
            }
            stream.onTermination = { _ in task.cancel() }
        }
    }

    public func cancel(_ job: Int) { if let index = jobs.firstIndex(where: { $0.number == job }) { jobs[index].isCancelled = true; save() } }

    /// Paper or ribbon was put in: the waiting sheet starts anew. The real printer notices that itself.
    public func supplied() {
        for index in jobs.indices where [.noPaper, .noRibbon].contains(jobs[index].fault) && !jobs[index].isDone { jobs[index].fault = nil; jobs[index].start = .now }
        save()
    }
}
