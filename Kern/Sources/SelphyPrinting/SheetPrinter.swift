import Foundation
import SelphyCore

/// What the printer waits for. It goes on by itself once that is done.
public enum Attention: String, Codable, Equatable, Sendable { case noPaper, noRibbon, noCassette, coverOpen, wrongPaper, jam, offline, paused, other }

/// How a sheet ended. Only `confirmed` means that it really came out.
public enum SheetOutcome: Codable, Equatable, Sendable {
    case confirmed
    /// The job is gone, but nobody can say whether the sheet came out.
    case unconfirmed
    case cancelled
    case failed(String)
}

public enum SheetState: Equatable, Sendable {
    case printing
    case attention(Attention)
    case finished(SheetOutcome)
}

/// Whatever takes a finished sheet: the SELPHY (`SelphyPrinter`), or a folder in test mode (`SimulatedPrinter`).
public protocol SheetPrinter: Sendable {
    /// Hands over one finished sheet (JPEG, 1248 x 1872). Returns the number of the job.
    func submit(_ jpeg: Data, title: String) async throws -> Int
    /// Follows a job until it is finished, also one from before the app was started.
    func states(of job: Int) -> AsyncStream<SheetState>
    func cancel(_ job: Int) async
}
