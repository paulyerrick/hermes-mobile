import Foundation
import Testing

@testable import HermesKit

/// Sanitized copies of real API answers: real keys, shapes and enum values, synthetic content.
enum Fixture {
    static func data(_ name: String) throws -> Data {
        let parts = name.split(separator: ".", maxSplits: 1).map(String.init)
        let url = try #require(
            Bundle.module.url(forResource: parts[0], withExtension: parts.count > 1 ? parts[1] : "json", subdirectory: "Fixtures"),
            "missing fixture \(name)")
        return try Data(contentsOf: url)
    }

    static func decode<T: Decodable>(_ type: T.Type = T.self, from name: String) throws -> T {
        try JSONDecoder().decode(T.self, from: data(name))
    }

    static func json(_ name: String) throws -> JSONValue {
        try decode(JSONValue.self, from: name)
    }

    /// The frames of a recorded socket session, one JSON object per line.
    static func frames(_ name: String) throws -> [JSONValue] {
        try String(decoding: data(name), as: UTF8.self)
            .split(whereSeparator: \.isNewline)
            .map { try JSONDecoder().decode(JSONValue.self, from: Data($0.utf8)) }
    }
}

func json(_ text: String) -> JSONValue {
    try! JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
}

/// Polls until `condition` holds, so a test can wait for work that hops between actors.
@MainActor
func eventually(
    _ what: String = "condition", timeout: Duration = .seconds(3), sourceLocation: SourceLocation = #_sourceLocation,
    _ condition: @MainActor () -> Bool
) async {
    let deadline = ContinuousClock.now + timeout
    while !condition() {
        if ContinuousClock.now > deadline {
            Issue.record("timed out waiting for \(what)", sourceLocation: sourceLocation)
            return
        }
        try? await Task.sleep(for: .milliseconds(5))
    }
}

// MARK: - REST stub

/// One request the stub saw.
struct RecordedRequest: Sendable {
    var method: String
    var path: String
    var query: [String: String]
    var headers: [String: String]
    var body: JSONValue
}

/// A fake backend for `HermesClient`: each test gets its own host, so tests can run in parallel.
final class StubBackend: @unchecked Sendable {
    typealias Handler = @Sendable (RecordedRequest) -> (status: Int, body: String)

    let host = "stub-\(UUID().uuidString.lowercased()).test"
    private let lock = NSLock()
    private var handler: Handler
    private var recorded: [RecordedRequest] = []

    init(_ handler: @escaping Handler = { _ in (404, #"{"detail":"Not Found"}"#) }) {
        self.handler = handler
        StubURLProtocol.register(self)
    }

    deinit { StubURLProtocol.unregister(host) }

    var baseURL: URL { URL(string: "http://\(host)")! }
    var connection: HermesConnection { HermesConnection(name: "Stub", baseURLs: [baseURL], token: "stub-token") }

    var client: HermesClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        return HermesClient(connection: connection, baseURL: baseURL, urlSession: URLSession(configuration: configuration))
    }

    var requests: [RecordedRequest] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    func setHandler(_ handler: @escaping Handler) {
        lock.lock()
        self.handler = handler
        lock.unlock()
    }

    fileprivate func respond(to request: RecordedRequest) -> (status: Int, body: String) {
        lock.lock()
        recorded.append(request)
        let handler = handler
        lock.unlock()
        return handler(request)
    }
}

final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var backends: [String: StubBackend] = [:]

    static func register(_ backend: StubBackend) {
        lock.lock()
        backends[backend.host] = backend
        lock.unlock()
    }

    static func unregister(_ host: String) {
        lock.lock()
        backends[host] = nil
        lock.unlock()
    }

    private static func backend(for request: URLRequest) -> StubBackend? {
        lock.lock()
        defer { lock.unlock() }
        return request.url?.host.flatMap { backends[$0] }
    }

    override class func canInit(with request: URLRequest) -> Bool { backend(for: request) != nil }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let backend = Self.backend(for: request), let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
            return
        }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        var query: [String: String] = [:]
        for item in components?.queryItems ?? [] { query[item.name] = item.value ?? "" }
        let recorded = RecordedRequest(
            method: request.httpMethod ?? "GET", path: url.path, query: query, headers: request.allHTTPHeaderFields ?? [:],
            body: Self.bodyJSON(of: request))
        let (status, body) = backend.respond(to: recorded)
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func bodyJSON(of request: URLRequest) -> JSONValue {
        var data = request.httpBody ?? Data()
        if data.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 16 * 1024)
            while stream.hasBytesAvailable {
                let read = stream.read(&buffer, maxLength: buffer.count)
                if read <= 0 { break }
                data.append(buffer, count: read)
            }
        }
        return (try? JSONDecoder().decode(JSONValue.self, from: data)) ?? .null
    }
}

// MARK: - Socket fake

/// A scriptable stand-in for `GatewaySocket`.
final class FakeTransport: GatewayTransport, @unchecked Sendable {
    typealias Handler = @Sendable (JSONValue) async throws -> JSONValue

    private let lock = NSLock()
    private var handlers: [String: Handler] = [:]
    private var recordedCalls: [(method: String, params: JSONValue)] = []
    private var recordedResponses: [(request: ServerRequest, result: JSONValue)] = []
    private var recordedRejections: [ServerRequest] = []
    private let eventBroadcaster = Broadcaster<GatewayEvent>()
    private let requestBroadcaster = Broadcaster<ServerRequest>()
    private let stateBroadcaster: Broadcaster<GatewayState>

    static let ready = GatewayReady(payload: ["replay_epoch": "epoch-1", "change_events": true])

    init(state: GatewayState = .connected(FakeTransport.ready)) {
        stateBroadcaster = Broadcaster(replaysLatest: true, initial: state)
    }

    /// Scripts the answer to one RPC method.
    func on(_ method: String, _ handler: @escaping Handler) {
        lock.lock()
        handlers[method] = handler
        lock.unlock()
    }

    func on(_ method: String, result: JSONValue) {
        on(method) { _ in result }
    }

    var calls: [(method: String, params: JSONValue)] {
        lock.lock()
        defer { lock.unlock() }
        return recordedCalls
    }

    func calls(to method: String) -> [JSONValue] { calls.filter { $0.method == method }.map(\.params) }

    var responses: [(request: ServerRequest, result: JSONValue)] {
        lock.lock()
        defer { lock.unlock() }
        return recordedResponses
    }

    var rejections: [ServerRequest] {
        lock.lock()
        defer { lock.unlock() }
        return recordedRejections
    }

    func emit(_ type: String, session: String? = nil, seq: Int? = nil, _ payload: JSONValue = [:]) {
        eventBroadcaster.send(GatewayEvent(type: type, sessionID: session, seq: seq, payload: payload))
    }

    func ask(_ request: ServerRequest) { requestBroadcaster.send(request) }

    func setState(_ state: GatewayState) { stateBroadcaster.send(state) }

    // GatewayTransport

    func call(_ method: String, _ params: JSONValue, timeout: TimeInterval) async throws -> JSONValue {
        let handler = lock.withLock {
            recordedCalls.append((method, params))
            return handlers[method]
        }
        guard let handler else { throw HermesError.rpc(code: -32601, message: "unknown method: \(method)") }
        return try await handler(params)
    }

    func events() -> AsyncStream<GatewayEvent> { eventBroadcaster.stream() }
    func serverRequests() -> AsyncStream<ServerRequest> { requestBroadcaster.stream() }
    func stateUpdates() -> AsyncStream<GatewayState> { stateBroadcaster.stream() }

    func respond(to request: ServerRequest, result: JSONValue) async throws {
        lock.withLock { recordedResponses.append((request, result)) }
    }

    func reject(_ request: ServerRequest, message: String) async throws {
        lock.withLock { recordedRejections.append(request) }
    }
}
