#if DEBUG
import Foundation
import HermesKit

/// Canned conversations for the Bots tab's sample routes: Bot Chats, side chats
/// and the bots' other threads. Transcripts come from a stand-in for the Mac's
/// REST API and replies from a stand-in for its socket, so nothing here leaves
/// the phone.
enum BotsSampleChat {
    /// Answers the transcript reads. Its requests never leave the phone.
    static let client: HermesClient = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [BotsSampleURLProtocol.self]
        let address = URL(string: "http://bots-sample.invalid") ?? URL(fileURLWithPath: "/")
        return HermesClient(
            connection: HermesConnection(name: "Sample Mac", baseURLs: [address], token: ""), baseURL: address,
            urlSession: URLSession(configuration: configuration))
    }()

    private static var chats: [String: ChatSession] = [:]

    /// The same controller for the same thread, as `AppModel.chat(for:)` gives.
    static func chat(for session: SessionSummary, botName: String) -> ChatSession {
        if let existing = chats[session.id] { return existing }
        let chat = ChatSession(
            client: client, transport: BotsSampleTransport(botName: botName), storedSessionID: session.id, profile: session.profile,
            title: session.displayTitle)
        chats[session.id] = chat
        return chat
    }

    static func newChat(bot: String, botName: String) -> ChatSession {
        ChatSession(client: client, transport: BotsSampleTransport(botName: botName), storedSessionID: nil, profile: bot)
    }
}

/// Stored transcripts by thread id. Every name and message is made up.
nonisolated enum BotsSampleTranscripts {
    static func rows(for id: String) -> [(role: String, text: String)] {
        switch id {
        case "bc-default":
            [
                ("user", "Can you find a time for the dentist next week? Mornings are bad for Sam."),
                ("assistant", "Thursday at 3:30 PM and Friday at 2:00 PM are both open at the clinic, and neither clashes with the family calendar. Want me to book Thursday?"),
                ("user", "Thursday works. Book it and put it in the family calendar."),
                ("assistant", "Done. The dentist is on Thursday at 3:30 PM and it’s in the family calendar, with a reminder the evening before."),
            ]
        case "bc-workshop":
            [
                ("user", "Take a look at #412 when you get a minute."),
                ("assistant", "On it. It touches the retry logic in the uploader, so I’ll run the flaky test suite twice before I say anything."),
                ("assistant", "Approved #412. Two small notes on the error handling are in the review: the timeout is swallowed in one branch, and the log line repeats the token prefix."),
            ]
        case "bc-showcase":
            [
                ("user", "Can we get the big studio on Thursday afternoon for the client review?"),
                ("assistant", "Booked the studio for Thursday at 2:00 PM and sent the invite to the three of you. The projector is reserved too."),
            ]
        case "side-default-1":
            [
                ("user", "What do we still need for the weekend trip?"),
                ("assistant", "From the packing list: sunscreen, the spare charger and snacks for the drive. Everything else is ticked off."),
            ]
        case "side-workshop-1":
            [
                ("user", "Draft the release notes for 2.8."),
                ("assistant", "Here’s a draft: three fixes, one new setting for upload retries, and a note about the dropped legacy flag."),
            ]
        default:
            []
        }
    }

    /// What the stand-in REST API says to `request`.
    static func answer(to request: URLRequest) -> (status: Int, body: JSONValue) {
        let parts = (request.url?.path ?? "").split(separator: "/").map(String.init)
        // /api/sessions/{id}/messages
        guard parts.count == 4, parts[0] == "api", parts[1] == "sessions", parts[3] == "messages" else {
            return (404, ["detail": "Not Found"])
        }
        let id = parts[2]
        let start = Date().addingTimeInterval(-3 * 3600).timeIntervalSince1970
        let rows = rows(for: id).enumerated().map { index, row -> JSONValue in
            [
                "id": .number(Double(index + 1)), "session_id": .string(id), "role": .string(row.role), "content": .string(row.text),
                "timestamp": .number(start + Double(index) * 240),
            ]
        }
        return (200, [
            "session_id": .string(id), "messages": .array(rows),
            "pagination": ["limit": 80, "offset": 0, "order": "latest", "returned": .number(Double(rows.count))],
        ])
    }
}

nonisolated final class BotsSampleURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let answer = BotsSampleTranscripts.answer(to: request)
        let body = (try? JSONEncoder().encode(answer.body)) ?? Data("{}".utf8)
        if let url = request.url,
           let response = HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])
        {
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        }
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

/// Stands in for the live socket on a sample chat: replies with a short
/// streamed answer, and compacts when asked.
nonisolated final class BotsSampleTransport: GatewayTransport, @unchecked Sendable {
    private let botName: String
    private let runtimeID = "bots-sample-\(UUID().uuidString)"
    private let lock = NSLock()
    private var eventSinks: [AsyncStream<GatewayEvent>.Continuation] = []

    init(botName: String) {
        self.botName = botName
    }

    func call(_ method: String, _ params: JSONValue, timeout: TimeInterval) async throws -> JSONValue {
        switch method {
        case "session.resume":
            return ["session_id": .string(runtimeID), "running": false, "info": ["model": "sample-model"]]
        case "session.create":
            return ["session_id": .string(runtimeID), "stored_session_id": .string("side-new-\(UUID().uuidString.prefix(8))"), "info": ["model": "sample-model"]]
        case "prompt.submit":
            let text = params["text"].stringValue ?? ""
            Task { try? await self.reply(to: text) }
            return ["status": "streaming"]
        case "session.compress":
            emit("status.update", ["kind": "compressing", "text": "compressing 24 messages…"])
            try await Task.sleep(for: .seconds(1.5))
            emit("status.update", ["kind": "ready", "text": ""])
            return ["status": "compressed", "before_messages": 24, "after_messages": 5, "info": ["model": "sample-model"]]
        case "session.interrupt":
            emit("message.complete", ["status": "interrupted"])
            return ["status": "interrupted"]
        case "approval.pending":
            return ["approvals": []]
        default:
            return [:]
        }
    }

    func events() -> AsyncStream<GatewayEvent> {
        AsyncStream { continuation in lock.withLock { eventSinks.append(continuation) } }
    }

    func serverRequests() -> AsyncStream<ServerRequest> {
        AsyncStream { _ in }
    }

    func stateUpdates() -> AsyncStream<GatewayState> {
        AsyncStream { continuation in continuation.yield(.connected(GatewayReady())) }
    }

    func respond(to request: ServerRequest, result: JSONValue) async throws {}
    func reject(_ request: ServerRequest, message: String) async throws {}

    private func reply(to text: String) async throws {
        emit("message.start", [:])
        emit("thinking.delta", ["text": "thinking…"])
        try await Task.sleep(for: .seconds(0.8))
        let answer = text == BotChat.kickoff
            ? "Hi! I’m \(botName). I keep my own memory and skills on your Mac, and this chat is where we’ll talk: it never starts over, so anything you tell me here stays with me. What should I look at first?"
            : "Got it. (This is a sample reply: nothing was sent to your Mac.)"
        var rest = Substring(answer)
        while !rest.isEmpty {
            let chunk = rest.prefix(7)
            rest = rest.dropFirst(7)
            emit("message.delta", ["text": .string(String(chunk))])
            try await Task.sleep(for: .seconds(0.03))
        }
        emit("message.complete", [
            "status": "complete",
            "usage": ["model": "sample-model", "input": 1820, "output": 96, "total": 1916, "calls": 1],
        ])
    }

    private func emit(_ type: String, _ payload: JSONValue) {
        let event = GatewayEvent(type: type, sessionID: runtimeID, payload: payload)
        for sink in lock.withLock({ eventSinks }) { sink.yield(event) }
    }
}
#endif
