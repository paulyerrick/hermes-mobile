import Foundation

/// A paired Hermes backend: where it lives and the credential that opens it.
///
/// One Mac can be reachable at several addresses (its Tailscale address away
/// from home, a LAN address at home), so a connection carries every candidate
/// in preference order and the app uses the first one that answers.
public struct HermesConnection: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    /// What the user calls this Mac, e.g. "Mac Studio".
    public var name: String
    /// Candidate base URLs, most preferred first. Never empty.
    public var baseURLs: [URL]
    /// The Hermes session token (`HERMES_DASHBOARD_SESSION_TOKEN` on the host).
    public var token: String
    /// The install's own id (`install_id` in `GET /api/status`), once the app has
    /// seen it. Two pairings with the same one are the same Hermes install.
    public var installID: String?

    public init(id: UUID = UUID(), name: String, baseURLs: [URL], token: String, installID: String? = nil) {
        self.id = id
        self.name = name
        self.baseURLs = baseURLs
        self.token = token
        self.installID = installID
    }

    /// The host of the most preferred address, e.g. `100.64.0.1`.
    public var host: String? {
        baseURLs.first?.host()
    }

    /// A name for each connection that tells it apart from the others.
    ///
    /// Usually that is the name it was paired with. When two share a name ("Mac"
    /// and "Mac"), each of those gets its address added, and if even that is
    /// shared, a number.
    public static func distinctNames(for connections: [HermesConnection]) -> [UUID: String] {
        func key(_ name: String) -> String { name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        let nameCounts = Dictionary(grouping: connections, by: { key($0.name) }).mapValues(\.count)
        var names: [UUID: String] = [:]
        for connection in connections {
            guard nameCounts[key(connection.name), default: 0] > 1, let host = connection.host else {
                names[connection.id] = connection.name
                continue
            }
            names[connection.id] = "\(connection.name) (\(host))"
        }
        // Same name and the same first address: number them in their saved order.
        let labelCounts = Dictionary(grouping: connections, by: { key(names[$0.id] ?? $0.name) }).mapValues(\.count)
        var seen: [String: Int] = [:]
        for connection in connections {
            let label = names[connection.id] ?? connection.name
            guard labelCounts[key(label), default: 0] > 1 else { continue }
            let number = seen[key(label), default: 0] + 1
            seen[key(label)] = number
            if number > 1 { names[connection.id] = "\(label) \(number)" }
        }
        return names
    }
}

/// The pairing link the Mac-side `hermes-mobile pair` command encodes in its QR code.
///
///     hermesmobile://pair?v=1&name=Mac%20Studio&url=http%3A%2F%2F100.64.0.1%3A9119&url=…&token=…
///
/// `url` repeats once per candidate address, most preferred first.
public enum PairingLink {
    public static let scheme = "hermesmobile"
    public static let host = "pair"
    public static let version = 1

    public enum ParseError: Error, LocalizedError, Sendable, Equatable {
        case notAPairingLink
        case unsupportedVersion(String)
        case missingAddress
        case missingToken

        public var errorDescription: String? {
            switch self {
            case .notAPairingLink:
                "That isn’t a Hermes Mobile pairing code. On your Mac, run “hermes-mobile pair” and scan the code it shows."
            case .unsupportedVersion(let version):
                "This pairing code is version \(version), which this app doesn’t understand yet. Update the app, or run “hermes-mobile pair” again."
            case .missingAddress:
                "The pairing code has no address for your Mac. Run “hermes-mobile pair” again."
            case .missingToken:
                "The pairing code has no access token. Run “hermes-mobile pair” again."
            }
        }
    }

    /// Parses a scanned or pasted pairing link. Surrounding whitespace is ignored.
    public static func parse(_ text: String) throws -> HermesConnection {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed),
              components.scheme?.lowercased() == scheme,
              components.host?.lowercased() == host
        else { throw ParseError.notAPairingLink }

        let items = components.queryItems ?? []
        func first(_ name: String) -> String? {
            items.first { $0.name == name }?.value.flatMap { $0.isEmpty ? nil : $0 }
        }

        if let version = first("v"), version != String(Self.version) {
            throw ParseError.unsupportedVersion(version)
        }

        var seen = Set<String>()
        let urls = items
            .filter { $0.name == "url" }
            .compactMap { $0.value.flatMap(normalizedBaseURL) }
            .filter { seen.insert($0.absoluteString).inserted }
        guard !urls.isEmpty else { throw ParseError.missingAddress }
        guard let token = first("token") else { throw ParseError.missingToken }

        return HermesConnection(name: first("name") ?? urls[0].host ?? "Hermes", baseURLs: urls, token: token)
    }

    /// Builds the link a QR code carries. The Mac tool produces the same format.
    public static func make(name: String, baseURLs: [URL], token: String) -> URL {
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        components.queryItems =
            [URLQueryItem(name: "v", value: String(version)), URLQueryItem(name: "name", value: name)]
            + baseURLs.map { URLQueryItem(name: "url", value: $0.absoluteString) }
            + [URLQueryItem(name: "token", value: token)]
        // `+` is legal in a query but decodes as a space in many parsers; a
        // base64url token never contains one, a hand-typed name might.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return components.url!
    }

    /// Accepts `host:port`, `http://host:port` and `https://host/prefix/`; returns
    /// an http(s) URL with no trailing slash, query or fragment.
    public static func normalizedBaseURL(_ raw: String) -> URL? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains("://") { text = "http://" + text }
        guard var components = URLComponents(string: text),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty
        else { return nil }
        components.scheme = scheme
        components.query = nil
        components.fragment = nil
        while components.path.hasSuffix("/") { components.path.removeLast() }
        return components.url
    }
}
