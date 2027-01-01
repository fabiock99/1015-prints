import Foundation
import Testing
@testable import SelphyPrinting

/// A sheet costs paper and ribbon: there is one way to the real printer, and it is closed to tests and to practice.
@Suite struct SafetyTests {
    private let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// The files in which a word is used.
    private func files(with word: String, in folders: [String] = ["Kern/Sources", "SelphyPrints"]) throws -> [String] {
        var found: [String] = []
        for folder in folders {
            let files = FileManager.default.enumerator(at: root.appending(path: folder), includingPropertiesForKeys: nil)
            while let file = files?.nextObject() as? URL {
                guard ["swift", "c", "h", "m"].contains(file.pathExtension) else { continue }
                if try String(contentsOf: file, encoding: .utf8).contains(word) { found.append(file.lastPathComponent) }
            }
        }
        return found.sorted()
    }

    @Test func thereIsOneWayToThePrinter() throws {
        for word in ["cupsPrintFile", "NSPrintOperation", "PMPrinter", "/usr/bin/lp"] { #expect(try files(with: word) == [], "\(word)") }
        #expect(try files(with: "cupsCreateJob") == ["print_queue.c"])
        #expect(try files(with: "selphy_send_sheet") == ["PrintSystem.swift", "print_queue.c", "print_queue.h"])
        #expect(try files(with: "SelphyPrinter(" + "log:") == ["PrintCenter.swift"])
        // No test may ever hold the real thing.
        #expect(try files(with: "SelphyPrinter(" + "log:", in: ["Kern/Tests"]) == [] && files(with: "PrintSystem" + ".mac", in: ["Kern/Tests"]) == [])
    }

    @Test func thatWayIsClosedHere() throws {
        #expect(!PrintSystem.mayPrint)
        let text = try String(contentsOf: root.appending(path: "Kern/Sources/SelphyPrinting/PrintSystem.swift"), encoding: .utf8)
        let lock = try #require(text.range(of: "guard mayPrint else")), send = try #require(text.range(of: "selphy_send_sheet("))
        #expect(lock.lowerBound < send.lowerBound)
    }

    /// Canon's protocol is only partly known: exactly one harmless question may be sent.
    @Test func theSelphyIsOnlyAsked() throws {
        let text = try String(contentsOf: root.appending(path: "Kern/Sources/SelphyPrinting/CanonStatus.swift"), encoding: .utf8)
        #expect(text.components(separatedBy: " send(").count == 2 && text.contains("send(line, question, question.count, 0)"))
        #expect(try files(with: "8609") == ["CanonStatus.swift"])
    }
}

/// The app speaks English. One German word left behind would look like a mistake.
@Suite struct LanguageTests {
    @Test func noGermanIsLeft() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        // File names and old placeholders are allowed: they belong to data that already exists.
        let allowed = ["Testdrucke", "Projekte", "Vorschau", "Warteschlange", "{Datum}", "{Ort}", "{Dateiname}"]
        let german = try Regex(#""[^"]*([äöüßÄÖÜ„]|\b(der|die|das|und|nicht|ein|eine|ist|sind|wird|werden|auf|mit|von|zum|Bild|Bilder|Karte|Karten|Blatt|Drucker|Druck|Farbe|Abbrechen|Fertig|Rand|Datei)\b)[^"]*""#)
        for folder in ["Kern/Sources", "SelphyPrints"] {
            let files = FileManager.default.enumerator(at: root.appending(path: folder), includingPropertiesForKeys: nil)
            while let file = files?.nextObject() as? URL {
                guard file.pathExtension == "swift", file.lastPathComponent != "ClickScript.swift" else { continue }
                for line in try String(contentsOf: file, encoding: .utf8).split(separator: "\n") where !line.trimmingPrefix(while: \.isWhitespace).hasPrefix("//") {
                    #expect(!line.contains(german) || allowed.contains { line.contains($0) }, "\(file.lastPathComponent): \(line)")
                }
            }
        }
    }
}
