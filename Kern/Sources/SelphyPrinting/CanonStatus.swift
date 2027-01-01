import Foundation

/// What is set in the menu of the SELPHY itself. It can be read, not changed.
public struct PrinterMenu: Equatable, Sendable {
    public enum Finish: UInt8, Sendable { case glossy = 1, semiGloss = 3, satin = 4 }
    /// "Image Optimize": the printer changes colours on its own. Nil: a value nobody has seen yet.
    public var optimizes: Bool?
    public var finish: Finish?
    public init(optimizes: Bool?, finish: Finish?) { self.optimizes = optimizes; self.finish = finish }

    /// Asks the SELPHY set up on this Mac. Nil: it does not answer, which is no reason not to print.
    public static func read() async -> PrinterMenu? {
        await Waiting.run {
            guard case .found(let queue) = PrintSystem.mac.queue(), let host = PrinterAddress(queue.address)?.host() else { return nil }
            return CanonStatus.menu(of: host)
        }
    }
}

/// Canon's own network protocol (CPNP), as far as it is used here: one question, "how are you?", which prints and
/// changes nothing. NO OTHER COMMAND may ever be sent. Adapted from selphyC1500print, MIT, (c) 2026 Michele Spinolo.
enum CanonStatus {
    static let port: UInt16 = 8609

    static func question(_ id: (UInt8, UInt8)) -> [UInt8] { Array("CPNP".utf8) + [1, 0x20, 0, 0, id.0, id.1, 0, 0, 0, 0, 0, 0] }

    /// Nil when it is not the answer to this very question.
    static func menu(in answer: [UInt8], id: (UInt8, UInt8)) -> PrinterMenu? {
        guard answer.count >= 16 + 72, answer.starts(with: Array("CPNP".utf8)), Array(answer[4..<10]) == [0x81, 0x20, 0, 0, id.0, id.1] else { return nil }
        let status = answer[16...]
        let optimizes: Bool? = switch status[16 + 44] { case 1: false; case 2: true; default: nil }
        return PrinterMenu(optimizes: optimizes, finish: .init(rawValue: status[16 + 43]))
    }

    /// The printer lets some questions fall: it is asked up to four times, a second apart. Blocks.
    static func menu(of host: String, port: UInt16 = port, attempts: Int = 4, wait: Double = 1) -> PrinterMenu? {
        var hints = addrinfo(), list: UnsafeMutablePointer<addrinfo>?
        hints.ai_family = AF_INET; hints.ai_socktype = SOCK_DGRAM
        guard getaddrinfo(host, String(port), &hints, &list) == 0, let first = list else { return nil }
        defer { freeaddrinfo(list) }
        let line = socket(AF_INET, SOCK_DGRAM, 0)
        guard line >= 0 else { return nil }
        defer { close(line) }
        // Without permission for the local network macOS answers a question with a signal that would end the app.
        var on: Int32 = 1
        setsockopt(line, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        guard connect(line, first.pointee.ai_addr, first.pointee.ai_addrlen) == 0 else { return nil }
        let id = (UInt8.random(in: 0...255), UInt8.random(in: 1...255)), question = question(id)
        var buffer = [UInt8](repeating: 0, count: 2048)
        for _ in 0..<attempts {
            _ = send(line, question, question.count, 0)
            let end = ContinuousClock.now + .seconds(wait)
            while case let left = (end - ContinuousClock.now) / .milliseconds(1), left > 0 {
                var ready = pollfd(fd: line, events: Int16(POLLIN), revents: 0)
                guard poll(&ready, 1, Int32(left.rounded(.up))) > 0 else { continue }
                let count = recv(line, &buffer, buffer.count, 0)
                // Refused: the rest of this attempt is waited for, not spent asking again and again.
                guard count > 0 else { Thread.sleep(forTimeInterval: max(0, left / 1000)); break }
                if let menu = menu(in: Array(buffer[..<count]), id: id) { return menu }
            }
        }
        return nil
    }
}
