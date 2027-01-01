import CoreGraphics
import Dispatch
import Foundation

/// Photos in the size of their frames, already prepared by their print profile. Reading and scaling takes most of the time
/// and does not change while a slider moves. Holds only what the last card needed. Never used for printing.
public final class PhotoCache: @unchecked Sendable {
    struct Key: Hashable { var url: URL, orientation: UInt32, part: PixelRect, size: PixelSize, profile: PrintProfile, printer: ObjectIdentifier? }
    private let lock = NSLock()
    private var kept: [Key: [UInt16]] = [:], used: Set<Key> = []
    public init() {}

    func numbers(_ key: Key, make: () throws -> [UInt16]) rethrows -> [UInt16] {
        if let found = lock.withLock({ used.insert(key); return kept[key] }) { return found }
        let made = try make()
        lock.withLock { kept[key] = made }
        return made
    }

    /// At the end of a card: what it did not need goes.
    func tidy() { lock.withLock { kept = kept.filter { used.contains($0.key) }; used = [] } }
}

/// The rows of a picture in bands, on all cores at once. Each dot is worked out on its own, so the result is the same as in one go.
func inBands(_ height: Int, _ body: @Sendable (Range<Int>) throws -> Void) throws {
    let bands = min(max(1, height / 48), 32), lock = NSLock()
    nonisolated(unsafe) var failure: (any Error)?
    DispatchQueue.concurrentPerform(iterations: bands) { band in
        do { try body(height * band / bands ..< height * (band + 1) / bands) } catch { lock.withLock { failure = error } }
    }
    if let failure { throw failure }
}
