import Foundation

/// The live JSON-RPC socket to a Hermes backend (`/api/ws`).
///
/// Call `connect()` once. The socket then keeps itself alive: it pings every
/// 15 seconds, treats 45 seconds of silence as a dead link, and reconnects
/// with a capped backoff until `disconnect()` is called or the backend rejects
/// the token or address (which only re-pairing can fix).
public actor GatewaySocket: GatewayTransport {
    public typealias State = GatewayState

    public nonisolated let connection: HermesConnection
    public nonisolated let baseURL: URL

    /// The identity this client announces in `client.capabilities`.
    public static let clientName = "hermes-mobile"
    public static let clientVersion = "1.0"

    private let urlSession: URLSession
    private let heartbeatInterval: Duration
    private let silenceLimit: Duration
    private let handshakeLimit: Duration
    private let backoffSteps: [Double]

    private let eventBroadcaster = Broadcaster<GatewayEvent>()
    private let requestBroadcaster = Broadcaster<ServerRequest>()
    private let stateBroadcaster = Broadcaster<GatewayState>(replaysLatest: true, initial: .idle)

    private var state: GatewayState = .idle
    private var wantsConnection = false
    private var hasConnectedOnce = false
    private var generation = 0
    private var runLoop: Task<Void, Never>?
    private var backoffSleep: Task<Void, Never>?
    private var heartbeat: Task<Void, Never>?
    private var task: URLSessionWebSocketTask?
    private var isReady = false
    private var skipNextBackoff = false
    private var lastActivity = ContinuousClock.now

    private struct PendingCall {
        let continuation: CheckedContinuation<JSONValue, any Error>
        let timer: Task<Void, Never>
    }

    private var nextID = 1
    private var pending: [Int: PendingCall] = [:]
    private var connectWaiters: [UUID: CheckedContinuation<Void, any Error>] = [:]

    public init(connection: HermesConnection, baseURL: URL) {
        self.init(connection: connection, baseURL: baseURL, urlSession: Self.makeSession())
    }

    init(
        connection: HermesConnection, baseURL: URL, urlSession: URLSession, heartbeatInterval: Duration = .seconds(15),
        silenceLimit: Duration = .seconds(45), handshakeLimit: Duration = .seconds(15),
        backoffSteps: [Double] = [0.5, 1, 2, 4, 8, 15]
    ) {
        self.connection = connection
        self.baseURL = baseURL
        self.urlSession = urlSession
        self.heartbeatInterval = heartbeatInterval
        self.silenceLimit = silenceLimit
        self.handshakeLimit = handshakeLimit
        self.backoffSteps = backoffSteps
    }

    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForRequest = 60
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }

    /// `ws(s)://host[:port][/prefix]/api/ws?token=…`
    public nonisolated var socketURL: URL {
        var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) ?? URLComponents()
        components.scheme = components.scheme?.lowercased() == "https" ? "wss" : "ws"
        var path = components.percentEncodedPath
        while path.hasSuffix("/") { path.removeLast() }
        components.percentEncodedPath = path + "/api/ws"
        components.queryItems = [URLQueryItem(name: "token", value: connection.token)]
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return components.url ?? baseURL
    }

    // MARK: - GatewayTransport

    public nonisolated func events() -> AsyncStream<GatewayEvent> { eventBroadcaster.stream() }

    public nonisolated func serverRequests() -> AsyncStream<ServerRequest> { requestBroadcaster.stream() }

    public nonisolated func stateUpdates() -> AsyncStream<GatewayState> { stateBroadcaster.stream() }

    /// The state right now.
    public var currentState: GatewayState { state }

    /// Opens the socket and returns once it is ready for calls.
    ///
    /// Safe to call repeatedly. If the first attempt fails this throws the
    /// reason, and the socket keeps retrying in the background unless the
    /// failure needs re-pairing (`HermesError.needsRepairing`).
    public func connect() async throws {
        if case .connected = state { return }
        if case .failed = state { setState(.idle) }
        wantsConnection = true
        startRunLoopIfNeeded()
        try await waitUntilConnected(timeout: nil)
    }

    /// Closes the socket and stops reconnecting. In-flight calls fail with `.notConnected`.
    public func disconnect() {
        wantsConnection = false
        generation += 1
        runLoop?.cancel()
        runLoop = nil
        backoffSleep?.cancel()
        heartbeat?.cancel()
        heartbeat = nil
        task?.cancel(with: .normalClosure, reason: nil)
        task = nil
        isReady = false
        failPending(.notConnected)
        resumeConnectWaiters(throwing: .notConnected)
        setState(.idle)
    }

    /// Drops the current socket, if any, and connects again right away.
    ///
    /// Use it when the app returns to the foreground: iOS suspends sockets in
    /// the background and this skips the wait for the heartbeat to notice.
    public func reconnect() {
        guard wantsConnection else { return }
        skipNextBackoff = true
        if let task {
            task.cancel(with: .goingAway, reason: nil)
        } else {
            backoffSleep?.cancel()
        }
        startRunLoopIfNeeded()
    }

    /// Sends a JSON-RPC request and returns its result.
    ///
    /// While the socket is (re)connecting this waits briefly for it instead of failing at once.
    public func call(_ method: String, _ params: JSONValue = [:], timeout: TimeInterval = 30) async throws -> JSONValue {
        if !isReady {
            guard wantsConnection else { throw HermesError.notConnected }
            try await waitUntilConnected(timeout: min(timeout, 12))
        }
        return try await perform(method, params, timeout: timeout)
    }

    public func respond(to request: ServerRequest, result: JSONValue) async throws {
        try await sendFrame(["jsonrpc": "2.0", "id": request.rawID, "result": result])
    }

    public func reject(_ request: ServerRequest, message: String) async throws {
        try await sendFrame([
            "jsonrpc": "2.0", "id": request.rawID, "error": ["code": -32601, "message": .string(message)],
        ])
    }

    // MARK: - Connection loop

    private func startRunLoopIfNeeded() {
        guard runLoop == nil else { return }
        generation += 1
        let mine = generation
        runLoop = Task { [weak self] in await self?.run(generation: mine) }
    }

    private func run(generation mine: Int) async {
        var attempt = 0
        var reason = ""
        while wantsConnection, generation == mine, !Task.isCancelled {
            setState(hasConnectedOnce || attempt > 0 ? .reconnecting(reason) : .connecting)
            let (error, wasReady) = await serveOneConnection()
            guard wantsConnection, generation == mine, !Task.isCancelled else { break }

            failPending(.notConnected)
            if error.needsRepairing {
                wantsConnection = false
                setState(.failed(error))
                resumeConnectWaiters(throwing: error)
                break
            }
            resumeConnectWaiters(throwing: error)
            reason = Self.shortReason(error)
            setState(.reconnecting(reason))

            attempt = wasReady ? 1 : attempt + 1
            if skipNextBackoff {
                skipNextBackoff = false
                continue
            }
            let step = backoffSteps[min(attempt - 1, backoffSteps.count - 1)]
            let delay = step * Double.random(in: 1.0...1.2)
            let sleep = Task<Void, Never> { try? await Task.sleep(for: .seconds(delay)) }
            backoffSleep = sleep
            await sleep.value
            backoffSleep = nil
            skipNextBackoff = false
        }
        if generation == mine { runLoop = nil }
    }

    /// Opens one socket and reads it until it ends. Returns why it ended and
    /// whether it had become ready first.
    private func serveOneConnection() async -> (HermesError, Bool) {
        var request = URLRequest(url: socketURL)
        request.timeoutInterval = 15
        let socket = urlSession.webSocketTask(with: request)
        // Transcripts and tool results arrive as single frames; the 1 MB default is far too small.
        socket.maximumMessageSize = 64 * 1024 * 1024
        task = socket
        isReady = false
        lastActivity = .now
        socket.resume()

        let limit = handshakeLimit
        let handshakeTimer = Task { [weak self] in
            try? await Task.sleep(for: limit)
            guard !Task.isCancelled else { return }
            await self?.abandonHandshake(socket)
        }
        defer { handshakeTimer.cancel() }

        var failure: any Error = HermesError.notConnected
        do {
            while true {
                let message = try await socket.receive()
                lastActivity = .now
                switch message {
                case .string(let text): handle(frame: Data(text.utf8), on: socket)
                case .data(let data): handle(frame: data, on: socket)
                @unknown default: break
                }
            }
        } catch {
            failure = error
        }

        let wasReady = isReady && task === socket
        let mapped = await classify(failure, socket: socket, wasReady: wasReady)
        if task === socket {
            task = nil
            isReady = false
            heartbeat?.cancel()
            heartbeat = nil
        }
        return (mapped, wasReady)
    }

    private func abandonHandshake(_ socket: URLSessionWebSocketTask) {
        guard task === socket, !isReady else { return }
        socket.cancel(with: .goingAway, reason: nil)
    }

    private func handle(frame data: Data, on socket: URLSessionWebSocketTask) {
        guard let message = try? JSONDecoder().decode(JSONValue.self, from: data) else { return }

        if let method = message["method"].stringValue {
            if method == "event" {
                guard let event = GatewayEvent(params: message["params"]) else { return }
                if event.type == "gateway.ready" {
                    let ready = GatewayReady(payload: event.payload)
                    Task { [weak self] in await self?.completeHandshake(ready, on: socket) }
                }
                eventBroadcaster.send(event)
            } else if !message["id"].isNull {
                let rawID = message["id"]
                let params = message["params"]
                requestBroadcaster.send(ServerRequest(
                    id: rawID.stringValue ?? rawID.intValue.map(String.init) ?? "",
                    method: method,
                    sessionID: params["session_id"].stringValue?.nonEmpty,
                    params: params,
                    rawID: rawID))
            }
            return
        }

        guard let id = message["id"].intValue else { return }
        if case .object(let object) = message, let error = object["error"], !error.isNull {
            finish(id, .failure(.rpc(code: error["code"].intValue ?? -1, message: error["message"].stringValue ?? "")))
        } else {
            finish(id, .success(message["result"]))
        }
    }

    private func completeHandshake(_ ready: GatewayReady, on socket: URLSessionWebSocketTask) async {
        guard task === socket, !isReady else { return }
        // Opt in to approval and clarify requests. Without this the backend
        // fails them fast for this connection instead of asking.
        _ = try? await perform(
            "client.capabilities",
            [
                "server_requests": true,
                "client": ["name": .string(Self.clientName), "version": .string(Self.clientVersion), "kind": "mobile"],
            ],
            timeout: 10)
        guard task === socket, !isReady else { return }
        isReady = true
        hasConnectedOnce = true
        setState(.connected(ready))
        resumeConnectWaiters(throwing: nil)
        startHeartbeat(on: socket)
    }

    private func startHeartbeat(on socket: URLSessionWebSocketTask) {
        heartbeat?.cancel()
        let interval = heartbeatInterval
        heartbeat = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled, let self else { return }
                await self.beat(on: socket)
            }
        }
    }

    private func beat(on socket: URLSessionWebSocketTask) {
        guard task === socket, isReady else { return }
        if ContinuousClock.now - lastActivity > silenceLimit {
            socket.cancel(with: .goingAway, reason: nil)
            return
        }
        Task { [weak self] in _ = try? await self?.perform("gateway.ping", [:], timeout: 10) }
    }

    /// Turns the error that ended a socket into something the UI can act on.
    private func classify(_ error: any Error, socket: URLSessionWebSocketTask, wasReady: Bool) async -> HermesError {
        switch socket.closeCode.rawValue {
        case 4401: return .unauthorized
        case 4403: return .hostRejected
        default: break
        }
        if !wasReady, let status = (socket.response as? HTTPURLResponse)?.statusCode {
            switch status {
            case 401: return .unauthorized
            case 403:
                // The gate refuses a bad token and a refused host the same way
                // before the upgrade. REST tells the two apart.
                switch await tokenCheck() {
                case .accepted: return .hostRejected
                case .rejected: return .unauthorized
                case .unknown: break
                }
            default: break
            }
        }
        return HermesError.wrap(error)
    }

    private enum TokenCheck { case accepted, rejected, unknown }

    private func tokenCheck() async -> TokenCheck {
        var request = URLRequest(url: HermesClient.endpoint(base: baseURL, path: "/api/profiles/active", query: [:]))
        request.timeoutInterval = 5
        request.setValue(connection.token, forHTTPHeaderField: HermesClient.tokenHeader)
        guard let (_, response) = try? await urlSession.data(for: request),
              let status = (response as? HTTPURLResponse)?.statusCode
        else { return .unknown }
        switch status {
        case 200..<300: return .accepted
        case 401, 403: return .rejected
        default: return .unknown
        }
    }

    private static func shortReason(_ error: HermesError) -> String {
        switch error {
        case .unreachable(let reason): reason.isEmpty ? "can't reach your Mac" : reason
        case .timeout: "the connection timed out"
        case .notConnected: "the connection dropped"
        default: error.errorDescription ?? "the connection dropped"
        }
    }

    // MARK: - Calls

    private func perform(_ method: String, _ params: JSONValue, timeout: TimeInterval) async throws -> JSONValue {
        guard let socket = task else { throw HermesError.notConnected }
        let id = nextID
        nextID += 1
        let frame: JSONValue = [
            "jsonrpc": "2.0", "id": .number(Double(id)), "method": .string(method), "params": params.isNull ? [:] : params,
        ]
        guard let data = try? JSONEncoder().encode(frame), let text = String(data: data, encoding: .utf8) else {
            throw HermesError.decoding("could not encode \(method)")
        }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<JSONValue, any Error>) in
                if Task.isCancelled {
                    continuation.resume(throwing: HermesError.cancelled)
                    return
                }
                let timer = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(timeout))
                    guard !Task.isCancelled else { return }
                    await self?.finish(id, .failure(.timeout))
                }
                pending[id] = PendingCall(continuation: continuation, timer: timer)
                Task { [weak self] in
                    do {
                        try await socket.send(.string(text))
                    } catch {
                        await self?.finish(id, .failure(.notConnected))
                    }
                }
            }
        } onCancel: {
            Task { [weak self] in await self?.finish(id, .failure(.cancelled)) }
        }
    }

    private func finish(_ id: Int, _ result: Result<JSONValue, HermesError>) {
        guard let call = pending.removeValue(forKey: id) else { return }
        call.timer.cancel()
        call.continuation.resume(with: result.mapError { $0 as any Error })
    }

    private func failPending(_ error: HermesError) {
        let calls = pending
        pending.removeAll()
        for call in calls.values {
            call.timer.cancel()
            call.continuation.resume(throwing: error)
        }
    }

    private func sendFrame(_ frame: JSONValue) async throws {
        guard let socket = task, isReady else { throw HermesError.notConnected }
        guard let data = try? JSONEncoder().encode(frame), let text = String(data: data, encoding: .utf8) else {
            throw HermesError.decoding("could not encode the reply")
        }
        do {
            try await socket.send(.string(text))
        } catch {
            throw HermesError.notConnected
        }
    }

    // MARK: - State and waiters

    private func setState(_ new: GatewayState) {
        guard new != state else { return }
        state = new
        stateBroadcaster.send(new)
    }

    private func waitUntilConnected(timeout: TimeInterval?) async throws {
        if case .connected = state { return }
        if case .failed(let error) = state { throw error }
        let id = UUID()
        let timer = timeout.map { limit in
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(limit))
                guard !Task.isCancelled else { return }
                await self?.resumeConnectWaiter(id, throwing: .notConnected)
            }
        }
        defer { timer?.cancel() }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                if Task.isCancelled {
                    continuation.resume(throwing: HermesError.cancelled)
                } else {
                    connectWaiters[id] = continuation
                }
            }
        } onCancel: {
            Task { [weak self] in await self?.resumeConnectWaiter(id, throwing: .cancelled) }
        }
    }

    private func resumeConnectWaiter(_ id: UUID, throwing error: HermesError) {
        connectWaiters.removeValue(forKey: id)?.resume(throwing: error)
    }

    private func resumeConnectWaiters(throwing error: HermesError?) {
        let waiters = connectWaiters
        connectWaiters.removeAll()
        for waiter in waiters.values {
            if let error { waiter.resume(throwing: error) } else { waiter.resume() }
        }
    }
}
