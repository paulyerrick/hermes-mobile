import Foundation

/// One event the backend pushed over the live socket.
///
/// Session events carry the *runtime* session id (from `session.create` /
/// `session.resume`) and a per-session `seq`. Global events (`sessions.changed`,
/// `cron.changed`, …) carry neither.
public struct GatewayEvent: Sendable, Hashable {
    /// `message.delta`, `tool.start`, `sessions.changed`, …
    public var type: String
    public var sessionID: String?
    public var seq: Int?
    public var payload: JSONValue

    public init(type: String, sessionID: String? = nil, seq: Int? = nil, payload: JSONValue = .null) {
        self.type = type
        self.sessionID = sessionID
        self.seq = seq
        self.payload = payload
    }

    /// Reads the `params` object of an `event` frame (also the shape `session.events.since` replays).
    public init?(params: JSONValue) {
        guard let type = params["type"].stringValue else { return nil }
        self.type = type
        sessionID = params["session_id"].stringValue?.nonEmpty
        seq = params["seq"].intValue
        payload = params["payload"]
    }
}

/// A question the backend asks this client and waits on: an approval, a clarify card, …
public struct ServerRequest: Sendable, Hashable, Identifiable {
    /// The JSON-RPC id to echo, as text (`srq-…`).
    public var id: String
    /// `approval`, `clarify`, `sudo`, `secret`, …
    public var method: String
    /// The runtime session the question belongs to.
    public var sessionID: String?
    public var params: JSONValue
    /// The id exactly as the backend sent it.
    public var rawID: JSONValue

    public init(id: String, method: String, sessionID: String? = nil, params: JSONValue = .null, rawID: JSONValue? = nil) {
        self.id = id
        self.method = method
        self.sessionID = sessionID
        self.params = params
        self.rawID = rawID ?? .string(id)
    }
}

/// What the backend announces when the socket opens.
public struct GatewayReady: Sendable, Hashable {
    /// The active skin's name, e.g. `daylight`.
    public var skinName: String?
    /// The skin's palette as `#RRGGBB` strings: `ui_accent`, `ui_ok`, `ui_error`, `ui_warn`, `banner_title`, …
    public var colors: [String: String]
    /// The agent's display name, e.g. "Hermes Agent".
    public var agentName: String?
    public var welcome: String?
    public var responseLabel: String?
    public var promptSymbol: String?
    /// Identifies this backend process; when it changes, replay cursors are void.
    public var replayEpoch: String?
    /// True when the backend pushes `sessions.changed`, `cron.changed` and friends.
    public var changeEvents: Bool
    /// The untouched ready payload.
    public var payload: JSONValue

    public init(payload: JSONValue = .null) {
        self.payload = payload
        let skin = payload["skin"]
        skinName = skin["name"].stringValue?.nonEmpty
        colors = (skin["colors"].objectValue ?? [:]).compactMapValues(\.stringValue)
        let branding = skin["branding"]
        agentName = branding["agent_name"].stringValue?.nonEmpty
        welcome = branding["welcome"].stringValue?.nonEmpty
        responseLabel = branding["response_label"].stringValue?.trimmingCharacters(in: .whitespaces).nonEmpty
        promptSymbol = branding["prompt_symbol"].stringValue?.nonEmpty
        replayEpoch = payload["replay_epoch"].stringValue?.nonEmpty
        changeEvents = payload["change_events"].boolValue ?? false
    }

    /// One palette entry, e.g. `color("ui_accent")` → `#2563EB`.
    public func color(_ name: String) -> String? { colors[name] }
}

/// Where the live socket stands.
public enum GatewayState: Sendable, Hashable {
    /// Not asked to connect.
    case idle
    /// First connection attempt in progress.
    case connecting
    /// Open and ready for calls.
    case connected(GatewayReady)
    /// The connection dropped (or never opened) and is being retried. The text says why.
    case reconnecting(String)
    /// Stopped for a reason retrying cannot fix: a rejected token or address.
    case failed(HermesError)

    public var isConnected: Bool { if case .connected = self { true } else { false } }
    public var ready: GatewayReady? { if case .connected(let ready) = self { ready } else { nil } }
}

/// The live half of a Hermes backend, as the chat engine sees it.
///
/// `GatewaySocket` is the real one; tests substitute a fake.
public protocol GatewayTransport: Sendable {
    /// Sends a JSON-RPC request and returns its result.
    func call(_ method: String, _ params: JSONValue, timeout: TimeInterval) async throws -> JSONValue
    /// Every event from now on. Each call returns an independent stream.
    func events() -> AsyncStream<GatewayEvent>
    /// Every question the backend asks from now on.
    func serverRequests() -> AsyncStream<ServerRequest>
    /// The current state, then every change.
    func stateUpdates() -> AsyncStream<GatewayState>
    /// Answers a question from the backend.
    func respond(to request: ServerRequest, result: JSONValue) async throws
    /// Declines a question this client cannot show.
    func reject(_ request: ServerRequest, message: String) async throws
}

extension GatewayTransport {
    public func call(_ method: String, _ params: JSONValue = [:]) async throws -> JSONValue {
        try await call(method, params, timeout: 30)
    }

    /// Calls a method and decodes its result.
    public func call<T: Decodable>(_ method: String, _ params: JSONValue = [:], as type: T.Type, timeout: TimeInterval = 30) async throws -> T {
        let result = try await call(method, params, timeout: timeout)
        do {
            return try result.decode(T.self)
        } catch {
            throw HermesError.decoding("\(method): \(HermesError.describe(decoding: error))")
        }
    }
}

/// Fans one source out to any number of `AsyncStream` subscribers.
final class Broadcaster<Element: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuations: [UUID: AsyncStream<Element>.Continuation] = [:]
    private var latest: Element?
    private let replaysLatest: Bool

    /// - Parameter replaysLatest: hand each new subscriber the most recent value first.
    init(replaysLatest: Bool = false, initial: Element? = nil) {
        self.replaysLatest = replaysLatest
        latest = initial
    }

    func stream() -> AsyncStream<Element> {
        AsyncStream(bufferingPolicy: .unbounded) { continuation in
            let id = UUID()
            // Yielding under the lock keeps the replayed value ahead of any concurrent send.
            lock.lock()
            continuations[id] = continuation
            if replaysLatest, let latest { continuation.yield(latest) }
            lock.unlock()
            continuation.onTermination = { [weak self] _ in
                guard let self else { return }
                self.lock.lock()
                self.continuations[id] = nil
                self.lock.unlock()
            }
        }
    }

    func send(_ element: Element) {
        lock.lock()
        if replaysLatest { latest = element }
        for continuation in continuations.values { continuation.yield(element) }
        lock.unlock()
    }

    func finish() {
        lock.lock()
        let targets = Array(continuations.values)
        continuations.removeAll()
        lock.unlock()
        for continuation in targets { continuation.finish() }
    }
}
