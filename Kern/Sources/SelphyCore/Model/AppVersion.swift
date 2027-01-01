import Foundation

/// "1.10" comes after "1.9": version numbers are compared part by part.
public struct AppVersion: Comparable, Sendable, CustomStringConvertible {
    private let parts: [Int]
    public let description: String

    /// Only digits and dots, so nothing else from outside is ever shown.
    public init?(_ text: String) {
        let pieces = text.split(separator: ".", omittingEmptySubsequences: false)
        let numbers = pieces.compactMap { piece in piece.allSatisfy { $0.isASCII && $0.isNumber } && piece.count < 6 ? Int(piece) : nil }
        guard (1...4).contains(pieces.count), numbers.count == pieces.count else { return nil }
        parts = numbers; description = text
    }

    /// From the small file on the website: {"version":"1.1"}
    public init?(file: Data) {
        struct File: Decodable { let version: String }
        guard file.count < 10_000, let file = try? JSONDecoder().decode(File.self, from: file) else { return nil }
        self.init(file.version)
    }

    private func part(_ index: Int) -> Int { index < parts.count ? parts[index] : 0 }
    public static func == (a: Self, b: Self) -> Bool { (0..<4).allSatisfy { a.part($0) == b.part($0) } }
    public static func < (a: Self, b: Self) -> Bool {
        for index in 0..<4 where a.part(index) != b.part(index) { return a.part(index) < b.part(index) }
        return false
    }
}
