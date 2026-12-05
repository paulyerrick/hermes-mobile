import Foundation
import Testing

@testable import HermesKit

/// `ChatSession` against a scripted socket and a stubbed REST backend.
@MainActor
@Suite struct ChatSessionTests {
    // MARK: Helpers

    /// A `/messages` answer with the given rows as `(id, role, content)`.
    nonisolated static func page(_ rows: [(Int, String, String)], limit: Int = 80, offset: Int = 0) -> String {
        let messages = rows.map { id, role, content in
            #"{"id": \#(id), "session_id": "s1", "role": "\#(role)", "content": "\#(content)", "timestamp": \#(1_790_000_000 + id)}"#
        }.joined(separator: ",")
        return #"{"session_id": "s1", "profile": "default", "messages": [\#(messages)], "pagination": {"limit": \#(limit), "offset": \#(offset), "order": "latest", "returned": \#(rows.count)}}"#
    }

    nonisolated static let history: [(Int, String, String)] = [(1, "user", "earlier question"), (2, "assistant", "earlier answer")]

    /// A transport whose session attaches as runtime `rt` and accepts prompts.
    func attachedTransport() -> FakeTransport {
        let transport = FakeTransport()
        transport.on("session.resume", result: ["session_id": "rt", "running": false, "info": ["model": "example-model"]])
        transport.on("session.create", result: ["session_id": "rt", "stored_session_id": "new-1", "info": ["model": "example-model"]])
        transport.on("prompt.submit", result: ["status": "streaming", "user_row_id": 90])
        transport.on("session.interrupt", result: ["status": "interrupted"])
        transport.on("approval.pending", result: ["approvals": []])
        return transport
    }

    func makeChat(
        _ transport: FakeTransport, backend: StubBackend? = nil, stored: String? = "s1", followLive: Bool = false, pageSize: Int = 80
    ) -> (ChatSession, StubBackend) {
        let backend = backend ?? StubBackend { _ in (200, Self.page(Self.history)) }
        let chat = ChatSession(
            client: backend.client, transport: transport, storedSessionID: stored, profile: "default", title: "Thread",
            followLive: followLive, pageSize: pageSize)
        return (chat, backend)
    }

    // MARK: Loading

    @Test func loadsTheStoredTranscript() async throws {
        let (chat, backend) = makeChat(attachedTransport())
        #expect(chat.hasLoaded == false)
        await chat.load()
        #expect(chat.hasLoaded)
        #expect(chat.phase == .idle)
        #expect(chat.items.map(\.id) == ["row-1", "row-2"])
        #expect(chat.hasEarlier == false)
        #expect(chat.isAttached == false, "reading a thread does not attach it")
        let request = try #require(backend.requests.first)
        #expect(request.path == "/api/sessions/s1/messages")
        #expect(request.query["order"] == "latest")
        #expect(request.query["profile"] == "default")
        #expect(request.query["inline_images"] == "false")
    }

    @Test func aFailedLoadIsReportedAndCanBeRetried() async {
        let backend = StubBackend { _ in (500, #"{"detail": "storage_unavailable"}"#) }
        let (chat, _) = makeChat(attachedTransport(), backend: backend)
        await chat.load()
        #expect(chat.phase == .failed(.http(status: 500, message: "storage_unavailable")))
        #expect(chat.hasLoaded == false)
        backend.setHandler { _ in (200, Self.page(Self.history)) }
        await chat.load()
        #expect(chat.phase == .idle)
        #expect(chat.items.count == 2)
    }

    @Test func earlierPagesArePrependedUntilTheStart() async {
        let backend = StubBackend { request in
            request.query["offset"] == "0"
                ? (200, Self.page((11...20).map { ($0, $0 % 2 == 1 ? "user" : "assistant", "m\($0)") }, limit: 10))
                : (200, Self.page((5...10).map { ($0, $0 % 2 == 1 ? "user" : "assistant", "m\($0)") }, limit: 10, offset: 10))
        }
        let (chat, _) = makeChat(attachedTransport(), backend: backend, pageSize: 10)
        await chat.load()
        #expect(chat.items.count == 10)
        #expect(chat.hasEarlier)

        await chat.loadEarlier()
        #expect(chat.items.map(\.id) == (5...20).map { "row-\($0)" })
        #expect(chat.hasEarlier == false, "a short page means the start was reached")
        #expect(backend.requests.last?.query["offset"] == "10")

        await chat.loadEarlier()
        #expect(backend.requests.count == 2, "nothing more to fetch")
    }

    // MARK: Sending

    @Test func sendingAttachesStreamsAndCompletes() async throws {
        let transport = attachedTransport()
        let (chat, _) = makeChat(transport)
        await chat.load()

        await chat.send("  What's new?  ")
        #expect(chat.phase == .streaming)
        #expect(chat.isAttached)
        #expect(chat.runtimeSessionID == "rt")
        #expect(chat.model == "example-model")
        let sent = try #require(chat.items.last)
        #expect(sent.userMessage == UserMessage(text: "What's new?", delivery: .sent))
        #expect(sent.rowID == 90)

        let resume = try #require(transport.calls(to: "session.resume").first)
        #expect(resume["session_id"].stringValue == "s1")
        #expect(resume["omit_messages"].boolValue == true)
        #expect(resume["profile"].stringValue == "default")
        #expect(transport.calls(to: "prompt.submit") == [["session_id": "rt", "text": "What's new?"]])

        transport.emit("message.start", session: "rt", seq: 1, ["turn_id": "t1"])
        transport.emit("thinking.delta", session: "rt", seq: 2, ["text": "synthesizing..."])
        transport.emit("message.delta", session: "rt", seq: 3, ["text": "Not ", "segment": 0, "offset": 0])
        transport.emit("message.delta", session: "other", seq: 9, ["text": "someone else's thread"])
        transport.emit("message.delta", session: "rt", seq: 4, ["text": "much.", "segment": 0, "offset": 4])
        await eventually("streamed text") { chat.items.last?.assistantMessage?.text == "Not much." }
        #expect(chat.statusLine == "synthesizing...")
        #expect(chat.items.last?.assistantMessage?.isStreaming == true)
        #expect(chat.isStreaming)

        transport.emit("session.title", session: "rt", seq: 5, ["session_id": "s1", "title": "What's new"])
        transport.emit("message.complete", session: "rt", seq: 6, ["text": "Not much.", "status": "complete", "usage": ["model": "example-model", "total": 42]])
        await eventually("completion") { chat.phase == .idle }
        #expect(chat.title == "What's new")
        #expect(chat.statusLine == nil)
        #expect(chat.usage?.totalTokens == 42)
        #expect(chat.items.count == 4)
        #expect(chat.items.last?.assistantMessage == AssistantMessage(text: "Not much.", isStreaming: false))

        // A second message reuses the attachment.
        await chat.send("And now?")
        #expect(transport.calls(to: "session.resume").count == 1)
        #expect(transport.calls(to: "prompt.submit").count == 2)
    }

    @Test func aNewThreadIsCreatedOnFirstSend() async throws {
        let transport = attachedTransport()
        let (chat, backend) = makeChat(transport, stored: nil)
        #expect(chat.hasLoaded, "a new thread has nothing to load")
        await chat.load()
        #expect(backend.requests.isEmpty)

        await chat.send("Start something")
        #expect(chat.storedSessionID == "new-1")
        let create = try #require(transport.calls(to: "session.create").first)
        #expect(create["source"].stringValue == "gui")
        #expect(create["profile"].stringValue == "default")
        #expect(transport.calls(to: "session.resume").isEmpty)
        #expect(chat.phase == .streaming)
    }

    @Test func eventsThatBeatTheAttachAnswerAreNotLost() async {
        let transport = attachedTransport()
        transport.on("session.create") { _ in
            // The backend starts talking about the new session before the client knows its id.
            transport.emit("session.info", session: "rt", seq: 1, ["model": "fast-model"])
            try? await Task.sleep(for: .milliseconds(30))
            return ["session_id": "rt", "stored_session_id": "new-1"]
        }
        transport.on("prompt.submit") { _ in
            transport.emit("message.start", session: "rt", seq: 2, ["turn_id": "t1"])
            transport.emit("message.delta", session: "rt", seq: 3, ["text": "Quick", "segment": 0, "offset": 0])
            transport.emit("message.complete", session: "rt", seq: 4, ["text": "Quick", "status": "complete"])
            try? await Task.sleep(for: .milliseconds(30))
            return ["status": "streaming"]
        }
        let (chat, _) = makeChat(transport, stored: nil)
        await chat.send("go")
        await eventually("the buffered model") { chat.model == "fast-model" }
        // The turn finished before the submit answer arrived; it must not be reopened.
        await eventually("idle") { chat.phase == .idle }
        #expect(chat.items.last?.assistantMessage?.text == "Quick")
    }

    @Test func aSendThatFailsMarksTheMessage() async {
        let transport = attachedTransport()
        transport.on("prompt.submit") { _ in throw HermesError.notConnected }
        let (chat, _) = makeChat(transport)
        await chat.send("hello?")
        #expect(chat.phase == .failed(.notConnected))
        guard case .failed(let reason) = chat.items.last?.userMessage?.delivery else {
            Issue.record("expected a failed delivery")
            return
        }
        #expect(reason.contains("Not connected"))

        // Trying again clears the failure.
        transport.on("prompt.submit", result: ["status": "streaming"])
        await chat.send("hello again")
        #expect(chat.phase == .streaming)
    }

    @Test func aReapedLiveSessionIsAttachedAgain() async {
        let transport = attachedTransport()
        let attempts = Counter()
        transport.on("prompt.submit") { _ in
            if attempts.increment() == 1 { throw HermesError.rpc(code: 4007, message: "session not found") }
            return ["status": "streaming"]
        }
        let (chat, _) = makeChat(transport)
        await chat.send("still there?")
        #expect(transport.calls(to: "session.resume").count == 2)
        #expect(chat.phase == .streaming)
        #expect(chat.items.last?.userMessage?.delivery == .sent)
    }

    @Test func stoppingInterruptsTheTurn() async {
        let transport = attachedTransport()
        let (chat, _) = makeChat(transport)
        await chat.send("write a novel")
        transport.emit("message.delta", session: "rt", seq: 1, ["text": "Chapter one", "segment": 0, "offset": 0])
        await eventually("text") { chat.items.last?.assistantMessage != nil }

        await chat.stop()
        #expect(transport.calls(to: "session.interrupt") == [["session_id": "rt"]])
        transport.emit("message.complete", session: "rt", seq: 2, ["text": "", "status": "interrupted"])
        await eventually("idle") { chat.phase == .idle }
        #expect(chat.items.last?.notice?.text == "Stopped.")
        #expect(chat.items.contains { $0.assistantMessage?.text == "Chapter one" })
    }

    @Test func stoppingWhenNothingRunsUnsticksTheThread() async {
        let transport = attachedTransport()
        transport.on("session.interrupt", result: ["status": "not_interrupted"])
        let (chat, _) = makeChat(transport)
        await chat.send("hello")
        #expect(chat.phase == .streaming)
        await chat.stop()
        #expect(chat.phase == .idle, "no completion will come, so the thread ends the turn itself")
    }

    // MARK: Approvals and questions

    @Test func anApprovalRoundTrip() async throws {
        let transport = attachedTransport()
        let (chat, _) = makeChat(transport)
        await chat.send("clean up the build folder")

        let request = ServerRequest(id: "srq-1", method: "approval", sessionID: "rt", params: [
            "session_id": "rt", "request_id": "ap-1", "command": "rm -rf build", "description": "recursive delete",
            "choices": ["once", "session", "deny"], "tool_name": "terminal",
        ])
        transport.ask(ServerRequest(id: "srq-0", method: "approval", sessionID: "another-thread", params: ["command": "ls"]))
        transport.ask(request)
        await eventually("the approval") { chat.pendingApproval != nil }
        let approval = try #require(chat.pendingApproval)
        #expect(chat.phase == .waitingForApproval)
        #expect(chat.isStreaming)
        #expect(approval.id == "srq-1")
        #expect(approval.command == "rm -rf build")
        #expect(approval.description == "recursive delete")
        #expect(approval.choices == [.once, .session, .deny])
        #expect(approval.kind == "command")
        #expect(approval.toolName == "terminal")

        await chat.answerApproval(.once)
        #expect(chat.pendingApproval == nil)
        #expect(chat.phase == .streaming)
        let response = try #require(transport.responses.first)
        #expect(response.request.id == "srq-1")
        #expect(response.result == ["choice": "once"])

        // A second approval, withdrawn by the backend before the user answers.
        transport.ask(ServerRequest(id: "srq-2", method: "approval", sessionID: "rt", params: ["command": "sudo reboot"]))
        await eventually("the second approval") { chat.pendingApproval?.id == "srq-2" }
        #expect(chat.pendingApproval?.choices == ApprovalChoice.allCases, "no list means every choice")
        transport.emit("request.cancel", session: "rt", seq: 1, ["id": "srq-2", "method": "approval", "reason": "timeout"])
        await eventually("withdrawal") { chat.pendingApproval == nil }
        #expect(chat.phase == .streaming)

        // Denying with a reason, for all waiting approvals.
        transport.ask(ServerRequest(id: "srq-3", method: "approval", sessionID: "rt", params: ["kind": "network", "host": "example.com"]))
        await eventually("the third approval") { chat.pendingApproval?.id == "srq-3" }
        #expect(chat.pendingApproval?.host == "example.com")
        await chat.answerApproval(.deny, all: true, reason: "not now")
        #expect(transport.responses.last?.result == ["choice": "deny", "all": true, "reason": "not now"])
    }

    @Test func aClarifyRoundTrip() async throws {
        let transport = attachedTransport()
        let (chat, _) = makeChat(transport)
        await chat.send("book a table")
        transport.ask(ServerRequest(id: "srq-9", method: "clarify", sessionID: "rt", params: [
            "session_id": "rt",
            "questions": [
                ["qid": "q1", "question": "Which night?", "choices": ["Friday", "Saturday"], "multi_select": false],
                ["qid": "q2", "question": "Any allergies?"],
            ],
        ]))
        await eventually("the questions") { chat.pendingClarify != nil }
        let clarify = try #require(chat.pendingClarify)
        #expect(chat.phase == .waitingForApproval)
        #expect(clarify.questions.map(\.id) == ["q1", "q2"])
        #expect(clarify.questions[0].choices == ["Friday", "Saturday"])
        #expect(clarify.questions[1].choices.isEmpty)

        await chat.answerClarify(["q1": "Friday"])
        #expect(chat.pendingClarify == nil)
        #expect(transport.responses.last?.result == ["answers": ["q1": "Friday", "q2": nil], "outcome": "submitted"])

        transport.ask(ServerRequest(id: "srq-10", method: "clarify", sessionID: "rt", params: ["questions": [["qid": "q1", "question": "Sure?"]]]))
        await eventually("more questions") { chat.pendingClarify?.id == "srq-10" }
        await chat.cancelClarify()
        #expect(transport.responses.last?.result == ["outcome": "cancelled"])
        #expect(chat.phase == .streaming)
    }

    @Test func questionsThePhoneCannotShowAreDeclinedNotLeftHanging() async {
        let transport = attachedTransport()
        let (chat, _) = makeChat(transport)
        await chat.send("install it")
        transport.ask(ServerRequest(id: "srq-1", method: "sudo", sessionID: "rt", params: [:]))
        transport.ask(ServerRequest(id: "srq-2", method: "theme.pick", sessionID: "rt", params: [:]))
        await eventually("both answered") { transport.responses.count == 1 && transport.rejections.count == 1 }
        #expect(transport.responses.first?.result == ["value": ""])
        #expect(transport.rejections.first?.method == "theme.pick")
        #expect(chat.items.last?.notice?.style == .warning)
        #expect(chat.pendingApproval == nil)
    }

    // MARK: Following and recovering

    @Test func openingAThreadThatIsMidTurnShowsItAndItsApproval() async throws {
        let transport = attachedTransport()
        transport.on("session.resume", result: [
            "session_id": "rt", "running": true, "inflight": ["assistant": "So far so", "streaming": true],
        ])
        transport.on("approval.pending", result: ["approvals": [["request_id": "ap-7", "command": "git push --force", "choices": ["once", "deny"]]]])
        transport.on("approval.respond", result: ["resolved": true])
        let (chat, _) = makeChat(transport, followLive: true)
        await chat.load()

        #expect(chat.isAttached)
        #expect(chat.phase == .waitingForApproval)
        #expect(chat.items.last?.assistantMessage == AssistantMessage(text: "So far so", isStreaming: true))
        #expect(chat.pendingApproval?.command == "git push --force")

        // Recovered approvals have no request frame to answer, so they go through the RPC.
        await chat.answerApproval(.once)
        #expect(transport.calls(to: "approval.respond") == [["session_id": "rt", "choice": "once", "request_id": "ap-7"]])
        #expect(chat.phase == .streaming)

        // Later chunks say where they start, so the snapshot is not doubled.
        transport.emit("message.delta", session: "rt", seq: 40, ["text": " good.", "segment": 0, "offset": 9])
        await eventually("more text") { chat.items.last?.assistantMessage?.text == "So far so good." }
    }

    @Test func aDroppedConnectionReplaysWhatWasMissed() async throws {
        let transport = attachedTransport()
        let (chat, _) = makeChat(transport)
        await chat.send("tell me a story")
        transport.emit("message.start", session: "rt", seq: 1, ["turn_id": "t1"])
        transport.emit("message.delta", session: "rt", seq: 2, ["text": "Once ", "segment": 0, "offset": 0])
        await eventually("first chunk") { chat.items.last?.assistantMessage?.text == "Once " }

        transport.on("session.resume", result: ["session_id": "rt", "running": true, "inflight": ["assistant": "Once upon a time."]])
        transport.on("session.events.since", result: [
            "events": [
                ["type": "message.delta", "session_id": "rt", "seq": 2, "payload": ["text": "Once ", "segment": 0, "offset": 0]],
                ["type": "message.delta", "session_id": "rt", "seq": 3, "payload": ["text": "upon a time.", "segment": 0, "offset": 5]],
                ["type": "message.complete", "session_id": "rt", "seq": 4, "payload": ["text": "Once upon a time.", "status": "complete"]],
            ],
            "latest_seq": 4, "truncated": false, "count": 3, "epoch": "epoch-1", "open_requests": [],
        ])
        transport.setState(.reconnecting("the connection dropped"))
        transport.setState(.connected(FakeTransport.ready))

        await eventually("recovery") { chat.phase == .idle }
        #expect(chat.items.last?.assistantMessage == AssistantMessage(text: "Once upon a time.", isStreaming: false))
        #expect(chat.items.filter { $0.assistantMessage != nil }.count == 1, "nothing was doubled")
        let since = try #require(transport.calls(to: "session.events.since").first)
        #expect(since == ["session_id": "rt", "last_seen": 2])
        #expect(transport.calls(to: "session.resume").count == 2)
    }

    @Test func aReconnectReDeliversAnOpenApproval() async {
        let transport = attachedTransport()
        let (chat, _) = makeChat(transport)
        await chat.send("deploy")
        transport.emit("message.start", session: "rt", seq: 1, ["turn_id": "t1"])
        await eventually("streaming") { chat.isAttached }

        transport.on("session.resume", result: ["session_id": "rt", "running": true])
        transport.on("session.events.since", result: [
            "events": [], "latest_seq": 1, "truncated": false, "count": 0, "epoch": "epoch-1",
            "open_requests": [["id": "srq-5", "method": "approval", "params": ["session_id": "rt", "command": "kubectl apply"]]],
        ])
        transport.setState(.reconnecting("offline"))
        transport.setState(.connected(FakeTransport.ready))
        await eventually("the re-delivered approval") { chat.pendingApproval?.id == "srq-5" }
        #expect(chat.phase == .waitingForApproval)
        await chat.answerApproval(.session)
        #expect(transport.responses.last?.request.id == "srq-5")
    }

    @Test func aBackendRestartFallsBackToTheStoredTranscript() async {
        let transport = attachedTransport()
        let backend = StubBackend { _ in (200, Self.page(Self.history)) }
        let (chat, _) = makeChat(transport, backend: backend)
        await chat.load()
        await chat.send("long job")
        transport.emit("message.delta", session: "rt", seq: 1, ["text": "Working", "segment": 0, "offset": 0])
        await eventually("partial text") { chat.items.last?.assistantMessage != nil }

        // The backend restarted: new process epoch, new live session, the turn is gone but its rows were saved.
        backend.setHandler { _ in (200, Self.page(Self.history + [(3, "user", "long job"), (4, "assistant", "Done before the restart.")])) }
        transport.on("session.resume", result: ["session_id": "rt-2", "running": false])
        transport.setState(.reconnecting("the connection dropped"))
        transport.setState(.connected(GatewayReady(payload: ["replay_epoch": "epoch-2"])))

        await eventually("reload") { chat.phase == .idle && chat.items.count == 4 }
        #expect(chat.items.map(\.id) == ["row-1", "row-2", "row-3", "row-4"])
        #expect(transport.calls(to: "session.events.since").isEmpty, "a new process has nothing to replay")
        #expect(chat.runtimeSessionID == "rt-2")
    }

    @Test func turnsRunElsewhereShowUpOnTheirOwn() async {
        let transport = attachedTransport()
        let backend = StubBackend { _ in (200, Self.page(Self.history)) }
        let (chat, _) = makeChat(transport, backend: backend)
        await chat.load()

        // Telegram delivered a message and the gateway answered it; this thread is only being read.
        backend.setHandler { _ in (200, Self.page(Self.history + [(3, "user", "from telegram"), (4, "assistant", "answered there")])) }
        transport.emit("sessions.changed")
        await eventually("the new rows") { chat.items.count == 4 }
        #expect(chat.items.last?.assistantMessage?.text == "answered there")
        #expect(chat.phase == .idle)
        #expect(chat.isAttached == false)
    }

    @Test func aTurnStreamedHereIsNotRebuiltWhenItsRowsLand() async {
        let transport = attachedTransport()
        let backend = StubBackend { _ in (200, Self.page(Self.history)) }
        let (chat, _) = makeChat(transport, backend: backend)
        await chat.load()
        await chat.send("ping")
        transport.emit("message.delta", session: "rt", seq: 1, ["text": "pong", "segment": 0, "offset": 0])
        transport.emit("message.complete", session: "rt", seq: 2, ["text": "pong", "status": "complete"])
        await eventually("idle") { chat.phase == .idle }
        let before = chat.items.map(\.id)
        #expect(before.suffix(2).allSatisfy { $0.hasPrefix("live-") })

        // The rows for that turn are now stored; the refresh sees the same conversation.
        backend.setHandler { _ in (200, Self.page(Self.history + [(3, "user", "ping"), (4, "assistant", "pong")])) }
        transport.emit("sessions.changed")
        try? await Task.sleep(for: .milliseconds(600))
        #expect(chat.items.map(\.id) == before, "same content keeps the rows the reader is looking at")

        // Something genuinely new replaces them with the stored rows.
        backend.setHandler { _ in (200, Self.page(Self.history + [(3, "user", "ping"), (4, "assistant", "pong"), (5, "user", "from elsewhere")])) }
        await chat.refresh()
        #expect(chat.items.map(\.id) == ["row-1", "row-2", "row-3", "row-4", "row-5"])
    }

    @Test func aRefreshNeverInterruptsALiveTurn() async {
        let transport = attachedTransport()
        let backend = StubBackend { _ in (200, Self.page(Self.history)) }
        let (chat, _) = makeChat(transport, backend: backend)
        await chat.load()
        await chat.send("ping")
        let requestsBefore = backend.requests.count
        transport.emit("sessions.changed")
        await chat.refresh()
        try? await Task.sleep(for: .milliseconds(500))
        #expect(backend.requests.count == requestsBefore)
        #expect(chat.phase == .streaming)
    }

    @Test func detachingReleasesAnIdleThreadOnly() async {
        let transport = attachedTransport()
        transport.on("session.close", result: ["closed": true])
        let (chat, _) = makeChat(transport)
        await chat.send("hi")
        await chat.detach()
        #expect(transport.calls(to: "session.close").isEmpty, "a running turn keeps its live session")

        transport.emit("message.complete", session: "rt", seq: 1, ["text": "hello", "status": "complete"])
        await eventually("idle") { chat.phase == .idle }
        await chat.detach()
        #expect(transport.calls(to: "session.close") == [["session_id": "rt"]])
        #expect(chat.isAttached == false)
    }
}
