import Foundation
import Testing
@testable import SelphyCore

@Suite struct VersionTests {
    @Test(arguments: [("1.0", "1.1"), ("1.9", "1.10"), ("1.1", "2"), ("1.0", "1.0.1"), ("0.9.9", "1.0")])
    func newerComesLater(_ old: String, _ new: String) throws {
        let old = try #require(AppVersion(old)), new = try #require(AppVersion(new))
        #expect(old < new && !(new < old) && old != new)
    }

    @Test func theSameIsNotNewer() throws {
        let short = try #require(AppVersion("1")), long = try #require(AppVersion("1.0.0"))
        #expect(short == long && !(short < long))
    }

    @Test(arguments: ["", ".", "1.", "v1.1", "1.1 beta", "-1", "1.2.3.4.5", "123456", "1.1\n"])
    func anythingElseIsNoVersion(_ text: String) { #expect(AppVersion(text) == nil) }

    @Test func theFileOfTheWebsite() {
        #expect(AppVersion(file: Data(#"{"version":"1.1"}"#.utf8))?.description == "1.1")
        // Not released yet, a page with an error, something far too long.
        #expect(AppVersion(file: Data(#"{"version":""}"#.utf8)) == nil)
        #expect(AppVersion(file: Data("<!DOCTYPE html>".utf8)) == nil)
        #expect(AppVersion(file: Data((#"{"version":"1.1"}"# + String(repeating: " ", count: 20_000)).utf8)) == nil)
    }
}
