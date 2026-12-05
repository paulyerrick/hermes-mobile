import Foundation
import Testing

@testable import HermesKit

/// Live tests talk to a real `hermes serve`. They run only when both
/// `HERMES_LIVE_BASE_URL` and `HERMES_LIVE_TOKEN_FILE` are set, e.g.
///
///     HERMES_LIVE_BASE_URL=http://127.0.0.1:9777 HERMES_LIVE_TOKEN_FILE=/path/to/token swift test
enum Live {
    static let baseURL: URL? = ProcessInfo.processInfo.environment["HERMES_LIVE_BASE_URL"].flatMap(PairingLink.normalizedBaseURL)

    static let token: String? = ProcessInfo.processInfo.environment["HERMES_LIVE_TOKEN_FILE"]
        .flatMap { try? String(contentsOfFile: $0, encoding: .utf8) }?
        .trimmingCharacters(in: .whitespacesAndNewlines)

    static var isEnabled: Bool { baseURL != nil && !(token ?? "").isEmpty }

    static var connection: HermesConnection {
        HermesConnection(name: "Live test backend", baseURLs: [baseURL!], token: token!)
    }

    static var client: HermesClient { HermesClient(connection: connection, baseURL: baseURL!) }

    /// The title every session these tests create carries, so cleanup can find them.
    static let testSessionTitle = "Hermes Mobile connection test"
    static let testCronName = "Hermes Mobile test (safe to delete)"
}
