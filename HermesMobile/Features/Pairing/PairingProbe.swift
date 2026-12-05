import Foundation
import HermesKit

/// Checks that a scanned connection really works before the app saves it.
///
/// This is the one place the pairing flow touches the network, on plain
/// `URLSession`. When HermesKit's REST client is ready, swap the two private
/// requests below for it; `verify(_:)`'s contract is all the UI depends on.
nonisolated struct PairingProbe: Sendable {
    /// A connection that answered and accepted the token.
    struct Success: Sendable, Equatable {
        var connection: HermesConnection
        /// The candidate address that answered (the most preferred one that did).
        var baseURL: URL
        /// The Hermes version the Mac reported, e.g. "0.23.5".
        var hermesVersion: String?
    }

    enum Failure: Error, Sendable, Equatable {
        /// Nothing answered at any candidate address.
        case unreachable(tried: [URL])
        /// The Mac answered but rejected the token (rotated, or copied wrong).
        case unauthorized(baseURL: URL)
        /// Something answered, but it isn't a Hermes backend.
        case notHermes(baseURL: URL)
        /// Hermes answered the authenticated check with an unexpected status.
        case serverError(baseURL: URL, status: Int)
    }

    static let live = PairingProbe()

    private let session: URLSession

    init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            // Short on purpose: a Mac that is asleep or off the tailnet should
            // fail fast, and the user can simply try again.
            configuration.timeoutIntervalForRequest = 5
            configuration.timeoutIntervalForResource = 8
            configuration.waitsForConnectivity = false
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            self.session = URLSession(configuration: configuration)
        }
    }

    /// Finds the first candidate address that answers, then proves the token opens it.
    func verify(_ connection: HermesConnection) async -> Result<Success, Failure> {
        guard let (baseURL, health) = await firstReachable(connection.baseURLs) else {
            return .failure(.unreachable(tried: connection.baseURLs))
        }
        guard let health else { return .failure(.notHermes(baseURL: baseURL)) }

        // `/api/status` answers 200 even with a wrong token (it only redacts its
        // body), so the token is proven against an endpoint that requires it.
        switch await status(of: "api/profiles", at: baseURL, token: connection.token) {
        case 200?:
            return .success(Success(connection: connection, baseURL: baseURL, hermesVersion: health.displayVersion ?? health.version))
        case 401?, 403?:
            return .failure(.unauthorized(baseURL: baseURL))
        case let status?:
            return .failure(.serverError(baseURL: baseURL, status: status))
        case nil:
            return .failure(.unreachable(tried: [baseURL]))
        }
    }

    // MARK: Requests

    private struct Health: Decodable, Sendable {
        var ok: Bool?
        var version: String?
        var displayVersion: String?
    }

    private enum Reach: Sendable {
        case pending
        case silent
        /// Answered; `nil` health means it answered with something that isn't Hermes.
        case answered(Health?)
    }

    /// Probes every candidate at once and returns the most preferred one that
    /// answered, without waiting on slower, less preferred candidates.
    private func firstReachable(_ urls: [URL]) async -> (URL, Health?)? {
        await withTaskGroup(of: (Int, Reach).self) { group in
            for (index, url) in urls.enumerated() {
                group.addTask { (index, await health(at: url)) }
            }
            var outcomes = [Reach](repeating: .pending, count: urls.count)
            for await (index, outcome) in group {
                outcomes[index] = outcome
                // Walk in preference order: stop at the first answer, keep
                // waiting if a more preferred candidate is still pending.
                candidates: for (candidate, reach) in outcomes.enumerated() {
                    switch reach {
                    case .pending: break candidates
                    case .silent: continue
                    case .answered(let health):
                        group.cancelAll()
                        return (urls[candidate], health)
                    }
                }
            }
            return nil
        }
    }

    private func health(at baseURL: URL) async -> Reach {
        var request = URLRequest(url: baseURL.appending(path: "api/health"))
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse
        else { return .silent }
        guard http.statusCode == 200,
              let health = try? JSONDecoder().decode(Health.self, from: data),
              health.ok != nil
        else { return .answered(nil) }
        return .answered(health)
    }

    private func status(of path: String, at baseURL: URL, token: String) async -> Int? {
        var request = URLRequest(url: baseURL.appending(path: path))
        request.setValue(token, forHTTPHeaderField: "X-Hermes-Session-Token")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (_, response) = try? await session.data(for: request) else { return nil }
        return (response as? HTTPURLResponse)?.statusCode
    }
}
