import Foundation

/// The REST half of a Hermes backend (`hermes serve`).
///
/// Every request carries the connection's session token. Methods throw
/// `HermesError`, whose descriptions are written to be shown as they are.
public actor HermesClient {
    public nonisolated let connection: HermesConnection
    /// The address this client talks to: one of `connection.baseURLs`.
    public nonisolated let baseURL: URL
    private let urlSession: URLSession

    public static let tokenHeader = "X-Hermes-Session-Token"

    public init(connection: HermesConnection, baseURL: URL, urlSession: URLSession = HermesClient.makeSession()) {
        self.connection = connection
        self.baseURL = baseURL
        self.urlSession = urlSession
    }

    /// A session tuned for a personal backend: no cookies, no cache, short connect timeout.
    public static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 120
        configuration.waitsForConnectivity = false
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }

    /// The first of the connection's addresses that answers `GET /api/health`.
    ///
    /// All candidates are probed at once. An earlier (more preferred) address
    /// wins over a later one whenever both answer within `timeout`.
    public static func firstReachableURL(
        for connection: HermesConnection, timeout: TimeInterval = 4, urlSession: URLSession? = nil
    ) async -> URL? {
        let candidates = connection.baseURLs
        guard !candidates.isEmpty else { return nil }
        let session = urlSession ?? makeSession()

        return await withTaskGroup(of: (Int, Bool).self) { group in
            for (index, url) in candidates.enumerated() {
                group.addTask {
                    var request = URLRequest(url: endpoint(base: url, path: "/api/health", query: [:]))
                    request.timeoutInterval = timeout
                    guard let (data, response) = try? await session.data(for: request),
                          (response as? HTTPURLResponse)?.statusCode == 200,
                          let health = try? JSONDecoder().decode(Health.self, from: data)
                    else { return (index, false) }
                    return (index, health.ok)
                }
            }
            var answered = [Bool?](repeating: nil, count: candidates.count)
            for await (index, ok) in group {
                answered[index] = ok
                // Settled once every address ahead of the best answer so far has reported.
                if let best = answered.firstIndex(where: { $0 == true }),
                   answered[..<best].allSatisfy({ $0 != nil })
                {
                    group.cancelAll()
                    return candidates[best]
                }
            }
            return nil
        }
    }

    // MARK: - Generic requests

    public enum HTTPMethod: String, Sendable {
        case get = "GET", post = "POST", put = "PUT", patch = "PATCH", delete = "DELETE"
    }

    public func get<T: Decodable>(_ path: String, query: [String: String?] = [:], as type: T.Type = T.self) async throws -> T {
        try await request(.get, path, query: query, body: JSONValue?.none)
    }

    public func post<T: Decodable>(
        _ path: String, query: [String: String?] = [:], body: (some Encodable & Sendable)? = JSONValue?.none, as type: T.Type = T.self
    ) async throws -> T {
        try await request(.post, path, query: query, body: body)
    }

    public func put<T: Decodable>(
        _ path: String, query: [String: String?] = [:], body: (some Encodable & Sendable)? = JSONValue?.none, as type: T.Type = T.self
    ) async throws -> T {
        try await request(.put, path, query: query, body: body)
    }

    public func patch<T: Decodable>(
        _ path: String, query: [String: String?] = [:], body: (some Encodable & Sendable)? = JSONValue?.none, as type: T.Type = T.self
    ) async throws -> T {
        try await request(.patch, path, query: query, body: body)
    }

    public func delete<T: Decodable>(
        _ path: String, query: [String: String?] = [:], body: (some Encodable & Sendable)? = JSONValue?.none, as type: T.Type = T.self
    ) async throws -> T {
        try await request(.delete, path, query: query, body: body)
    }

    /// Sends a request and decodes the JSON answer.
    public func request<T: Decodable>(
        _ method: HTTPMethod, _ path: String, query: [String: String?] = [:], body: (some Encodable & Sendable)? = JSONValue?.none,
        as type: T.Type = T.self
    ) async throws -> T {
        let data = try await send(method, path, query: query, body: body)
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw HermesError.decoding("\(path): \(HermesError.describe(decoding: error))")
        }
    }

    /// Sends a request and returns the raw body of a 2xx answer.
    public func send(
        _ method: HTTPMethod, _ path: String, query: [String: String?] = [:], body: (some Encodable & Sendable)? = JSONValue?.none
    ) async throws -> Data {
        var request = URLRequest(url: Self.endpoint(base: baseURL, path: path, query: query))
        request.httpMethod = method.rawValue
        request.setValue(connection.token, forHTTPHeaderField: Self.tokenHeader)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            do {
                request.httpBody = try JSONEncoder().encode(body)
            } catch {
                throw HermesError.decoding("could not encode the request for \(path)")
            }
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await urlSession.data(for: request)
        } catch {
            throw HermesError.wrap(error)
        }
        guard let http = response as? HTTPURLResponse else {
            throw HermesError.unreachable("no HTTP response")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw Self.error(status: http.statusCode, body: data)
        }
        return data
    }

    // MARK: - Helpers

    /// `base` + `path` + the non-nil query items, sorted by name.
    static func endpoint(base: URL, path: String, query: [String: String?]) -> URL {
        var components = URLComponents(url: base, resolvingAgainstBaseURL: false) ?? URLComponents()
        var basePath = components.percentEncodedPath
        while basePath.hasSuffix("/") { basePath.removeLast() }
        components.percentEncodedPath = basePath + (path.hasPrefix("/") ? path : "/" + path)
        let items = query
            .compactMap { key, value in value.map { URLQueryItem(name: key, value: $0) } }
            .sorted { $0.name < $1.name }
        components.queryItems = items.isEmpty ? nil : items
        // URLComponents leaves `+` alone, and the server reads it as a space.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return components.url ?? base
    }

    /// Percent-encodes one path segment (a profile name, a job id, a webhook name).
    static func segment(_ raw: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#%;")
        return raw.addingPercentEncoding(withAllowedCharacters: allowed) ?? raw
    }

    /// Maps a failure status and a FastAPI error body to a `HermesError`.
    static func error(status: Int, body: Data) -> HermesError {
        let message = detailMessage(in: body)
        switch status {
        case 401, 403: return .unauthorized
        case 409: return .conflict(message)
        case 408, 504: return .timeout
        default: return .http(status: status, message: message)
        }
    }

    /// The human sentence inside `{"detail": "…"}`, `{"detail": {"message": "…"}}`
    /// or a validation error list.
    static func detailMessage(in body: Data) -> String {
        guard let json = try? JSONDecoder().decode(JSONValue.self, from: body) else {
            let text = String(data: body.prefix(300), encoding: .utf8) ?? ""
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let detail = json["detail"]
        if let text = detail.stringValue { return text }
        if let text = detail["message"].stringValue ?? detail["error"].stringValue { return text }
        if let items = detail.arrayValue {
            return items.compactMap { item -> String? in
                guard let text = item["msg"].stringValue else { return item.stringValue }
                let field = (item["loc"].arrayValue ?? []).compactMap(\.stringValue).filter { $0 != "body" && $0 != "query" }
                return field.isEmpty ? text : "\(field.joined(separator: ".")): \(text)"
            }.joined(separator: "; ")
        }
        if let errors = detail["errors"].arrayValue {
            return errors.compactMap(\.stringValue).joined(separator: "; ")
        }
        return json["message"].stringValue ?? json["error"].stringValue ?? ""
    }
}

/// A `{"ok": true, …}` answer whose details the caller does not need.
public struct Acknowledgement: Decodable, Sendable, Hashable {
    public var ok: Bool
    /// The full answer, for the fields a caller does care about.
    public var body: JSONValue

    public init(from decoder: any Decoder) throws {
        body = (try? JSONValue(from: decoder)) ?? .null
        ok = body["ok"].boolValue ?? body["success"].boolValue ?? true
    }
}
