import Foundation
import Testing

@testable import HermesKit

@Suite struct PairingLinkTests {
    @Test func roundTripsThroughMakeAndParse() throws {
        let urls = [URL(string: "http://100.64.0.1:9119")!, URL(string: "http://192.168.1.20:9119")!]
        let link = PairingLink.make(name: "Mac Studio", baseURLs: urls, token: "abc-DEF_123")
        let connection = try PairingLink.parse(link.absoluteString)
        #expect(connection.name == "Mac Studio")
        #expect(connection.baseURLs == urls)
        #expect(connection.token == "abc-DEF_123")
    }

    @Test func parsesTheFormatTheMacToolEmits() throws {
        let text = "  hermesmobile://pair?v=1&name=Mac%20Studio&url=http%3A%2F%2F100.64.0.1%3A9119&token=tok_en-1\n"
        let connection = try PairingLink.parse(text)
        #expect(connection.name == "Mac Studio")
        #expect(connection.baseURLs.map(\.absoluteString) == ["http://100.64.0.1:9119"])
        #expect(connection.token == "tok_en-1")
    }

    @Test func normalizesAndDeduplicatesAddresses() throws {
        let text = "hermesmobile://pair?v=1&url=100.64.0.1:9119&url=http://100.64.0.1:9119/&url=https://mac.example.ts.net/hermes/&token=t"
        let connection = try PairingLink.parse(text)
        #expect(connection.baseURLs.map(\.absoluteString) == ["http://100.64.0.1:9119", "https://mac.example.ts.net/hermes"])
        #expect(connection.name == "100.64.0.1")
    }

    @Test func rejectsWhatIsNotAPairingLink() {
        #expect(throws: PairingLink.ParseError.notAPairingLink) { try PairingLink.parse("https://example.com") }
        #expect(throws: PairingLink.ParseError.notAPairingLink) { try PairingLink.parse("hello") }
        #expect(throws: PairingLink.ParseError.missingAddress) { try PairingLink.parse("hermesmobile://pair?v=1&token=t") }
        #expect(throws: PairingLink.ParseError.missingToken) {
            try PairingLink.parse("hermesmobile://pair?v=1&url=http://100.64.0.1:9119")
        }
        #expect(throws: PairingLink.ParseError.unsupportedVersion("2")) {
            try PairingLink.parse("hermesmobile://pair?v=2&url=http://100.64.0.1:9119&token=t")
        }
    }
}
