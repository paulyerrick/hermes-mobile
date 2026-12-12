import Foundation
import Observation

/// A dangerous command, or a folder or site a sandboxed tool wants, waiting on the user's decision.
public struct ApprovalRequest: Sendable, Hashable, Identifiable {
    public var id: String
    /// The approval queue's own id for this entry.
    public var requestID: String?
    /// `command`, `access` (a folder) or `network` (a site).
    public var kind: String
    /// The command line, with secrets already redacted by the backend.
    public var command: String
    /// Why the backend flagged it.
    public var description: String
    /// The answers the backend will accept, in display order.
    public var choices: [ApprovalChoice]
    public var toolName: String?
    /// For `access`: the folder.
    public var path: String?
    /// For `network`: the site.
    public var host: String?
    public var label: String?
    /// One short line about the risk, when the backend has one.
    public var risk: String?
    var serverRequest: ServerRequest?

    public init(
        id: String, requestID: String? = nil, kind: String = "command", command: String = "", description: String = "",
        choices: [ApprovalChoice] = ApprovalChoice.allCases, toolName: String? = nil, path: String? = nil, host: String? = nil,
        label: String? = nil, risk: String? = nil
    ) {
        self.id = id
        self.requestID = requestID
        self.kind = kind
        self.command = command
        self.description = description
        self.choices = choices
        self.toolName = toolName
        self.path = path
        self.host = host
        self.label = label
        self.risk = risk
    }

    init(id: String, params: JSONValue, serverRequest: ServerRequest?) {
        self.id = id
        requestID = params["request_id"].stringValue?.nonEmpty
        kind = params["kind"].stringValue?.nonEmpty ?? "command"
        command = params["command"].stringValue ?? ""
        description = params["description"].stringValue ?? ""
        let offered = (params["choices"].arrayValue ?? []).compactMap { $0.stringValue.flatMap(ApprovalChoice.init(rawValue:)) }
        choices = offered.isEmpty ? ApprovalChoice.allCases : offered
        toolName = params["tool_name"].stringValue?.nonEmpty
        path = params["path"].stringValue?.nonEmpty
        host = params["host"].stringValue?.nonEmpty
        label = params["label"].stringValue?.nonEmpty
        risk = params["risk"].stringValue?.nonEmpty
        self.serverRequest = serverRequest
    }
}

public enum ApprovalChoice: String, Sendable, Hashable, CaseIterable {
    /// Allow this one time.
    case once
    /// Allow for the rest of this thread.
    case session
    /// Always allow (saved as a rule).
    case always
    case deny
}

/// One to five questions the agent is asking before it continues.
public struct ClarifyRequest: Sendable, Hashable, Identifiable {
    public var id: String
    public var questions: [ClarifyQuestion]
    var serverRequest: ServerRequest?

    public init(id: String, questions: [ClarifyQuestion]) {
        self.id = id
        self.questions = questions
    }

    init(serverRequest: ServerRequest) {
        id = serverRequest.id
        questions = (serverRequest.params["questions"].arrayValue ?? []).compactMap { value in
            guard let qid = value["qid"].stringValue, let question = value["question"].stringValue else { return nil }
            return ClarifyQuestion(
                id: qid, question: question, choices: (value["choices"].arrayValue ?? []).compactMap(\.stringValue),
                multiSelect: value["multi_select"].boolValue ?? false)
        }
        self.serverRequest = serverRequest
    }
}

public struct ClarifyQuestion: Sendable, Hashable, Identifiable {
    /// The question's id; the key its answer goes under.
    public var id: String
    public var question: String
    /// Suggested answers. Empty means free text.
    public var choices: [String]
    public var multiSelect: Bool

    public init(id: String, question: String, choices: [String] = [], multiSelect: Bool = false) {
        self.id = id
        self.question = question
        self.choices = choices
        self.multiSelect = multiSelect
    }
}

/// One thread, live: its transcript, what it is doing right now, and the
/// actions a chat screen needs. Bind SwiftUI directly to its properties.
///
/// The stored transcript comes over REST; sending attaches the thread to the
/// socket on first use and streams the reply in. Keep the object alive while
/// `phase` is not `.idle`: approvals and questions for a running turn are
/// delivered to it, and nothing else answers them.
@MainActor
@Observable
public final class ChatSession: Identifiable {
    public enum Phase: Sendable, Hashable {
        /// Nothing in progress.
        case idle
        /// Fetching the stored transcript.
        case loading
        /// A turn is running: sending, thinking, calling tools or writing.
        case streaming
        /// The turn is blocked on `pendingApproval` or `pendingClarify`.
        case waitingForApproval
        /// The last action failed. The transcript is still usable.
        case failed(HermesError)
    }

    public nonisolated let id = UUID()

    /// The transcript, oldest first.
    public private(set) var items: [TranscriptItem] = []
    public private(set) var phase: Phase = .idle
    public private(set) var pendingApproval: ApprovalRequest?
    public private(set) var pendingClarify: ClarifyRequest?
    public private(set) var title: String
    /// The backend's transient status ("synthesizing…"), nil when there is none.
    public private(set) var statusLine: String?
    public private(set) var usage: TurnUsage?
    /// The stored id; nil for a new thread until its first message is sent.
    public private(set) var storedSessionID: String?
    /// The model the thread runs on, once the backend has said.
    public private(set) var model: String?
    /// True when older rows exist that `loadEarlier()` can fetch.
    public private(set) var hasEarlier = false
    public private(set) var isLoadingEarlier = false
    /// True once the first `load()` has finished, whether it found rows or not.
    public private(set) var hasLoaded = false
    /// True for a thread this object created on the Mac (to switch its model, say)
    /// before anything was said in it: it is still a new chat.
    public private(set) var isNewHere = false
    /// The profile (bot) the thread belongs to; nil means the backend's own.
    public let profile: String?
    /// True for a conversation that never resets: a bot's Bot Chat. Sending
    /// `/new` or `/reset` then compacts it instead of starting over, and
    /// `/compact` compacts it (see `BotChatCommand`). Ordinary threads leave
    /// this off and send whatever is typed as a message.
    public var keepsOneConversation = false

    public var isStreaming: Bool { phase == .streaming || phase == .waitingForApproval }
    /// True once the thread is attached to the socket and receiving live events.
    public var isAttached: Bool { runtimeID != nil }
    /// The live session id on the backend while attached (what session-scoped RPCs take).
    public var runtimeSessionID: String? { runtimeID }

    @ObservationIgnored private let client: HermesClient
    @ObservationIgnored private let transport: any GatewayTransport
    @ObservationIgnored private let pageSize: Int
    @ObservationIgnored private let tasks = TaskBag()

    @ObservationIgnored private var reducer = TranscriptReducer()
    @ObservationIgnored private var storedRows: [StoredMessage] = []
    @ObservationIgnored private var nextEarlierOffset = 0
    @ObservationIgnored private var runtimeID: String?
    /// The last runtime id this thread held, kept across reconnects to tell "same live session" from "new one".
    @ObservationIgnored private var lastRuntimeID: String?
    @ObservationIgnored private var attachTask: Task<String, any Error>?
    @ObservationIgnored private var attachFoundRunning = false
    @ObservationIgnored private var attachInflightText: String?
    @ObservationIgnored private var isRecovering = false
    @ObservationIgnored private var unclaimedEvents: [GatewayEvent] = []
    @ObservationIgnored private var unclaimedRequests: [ServerRequest] = []
    @ObservationIgnored private var lastSeq = 0
    @ObservationIgnored private var replayEpoch: String?
    @ObservationIgnored private var wasDisconnected = false
    @ObservationIgnored private var isLoading = false
    @ObservationIgnored private var submitting = 0
    @ObservationIgnored private var failure: HermesError?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var followLiveOnLoad: Bool
    /// What was sent from here with each stored row, previews included.
    @ObservationIgnored private var sentAttachments: [Int: [MessageAttachment]] = [:]

    /// - Parameters:
    ///   - storedSessionID: the thread to open, or nil to start a new one on first send.
    ///   - profile: the owning profile, as the session row reports it.
    ///   - title: what to show until the backend supplies a title.
    ///   - followLive: attach to the socket during `load()` so a turn that is already
    ///     running here (`SessionSummary.isActive`) streams in and its approvals show up.
    ///   - pageSize: stored rows per page.
    public init(
        client: HermesClient, transport: any GatewayTransport, storedSessionID: String?, profile: String? = nil,
        title: String = "", followLive: Bool = false, pageSize: Int = 80
    ) {
        self.client = client
        self.transport = transport
        self.storedSessionID = storedSessionID
        self.profile = profile
        self.title = title
        self.followLiveOnLoad = followLive
        self.pageSize = max(pageSize, 10)
        hasLoaded = storedSessionID == nil

        let events = transport.events()
        let requests = transport.serverRequests()
        let states = transport.stateUpdates()
        tasks.add(Task { [weak self] in
            for await event in events {
                guard let self else { return }
                self.receive(event)
            }
        })
        tasks.add(Task { [weak self] in
            for await request in requests {
                guard let self else { return }
                self.receive(request)
            }
        })
        tasks.add(Task { [weak self] in
            for await state in states {
                guard let self else { return }
                await self.receive(state)
            }
        })
    }

    // MARK: - Transcript

    /// Loads the latest page of the stored transcript. Safe to call again to reload.
    public func load() async {
        guard let storedSessionID else {
            hasLoaded = true
            return
        }
        isLoading = true
        failure = nil
        publish()
        do {
            let page = try await client.messages(sessionID: storedSessionID, profile: profile, limit: pageSize)
            adopt(latest: page, keepingEarlier: false)
            hasLoaded = true
        } catch {
            failure = HermesError.wrap(error)
        }
        isLoading = false
        publish()

        if followLiveOnLoad, failure == nil {
            followLiveOnLoad = false
            _ = try? await attach()
            publish()
        }
    }

    /// Fetches the page before the oldest row shown.
    public func loadEarlier() async {
        guard let storedSessionID, hasEarlier, !isLoadingEarlier else { return }
        isLoadingEarlier = true
        defer { isLoadingEarlier = false }
        do {
            let page = try await client.messages(
                sessionID: storedSessionID, profile: profile, limit: pageSize, offset: nextEarlierOffset)
            let known = Set(storedRows.map(\.id))
            let fresh = page.messages.filter { !known.contains($0.id) }
            storedRows = fresh + storedRows
            reducer.prependStored(fresh)
            nextEarlierOffset += page.limit
            hasEarlier = page.returned > 0 && page.returned >= page.limit
            publish()
        } catch {
            failure = HermesError.wrap(error)
            publish()
        }
    }

    /// Re-reads the end of the stored transcript, picking up turns run elsewhere
    /// (Telegram, cron, the desktop app). Does nothing while a turn is streaming here.
    public func refresh() async {
        guard let storedSessionID, hasLoaded, !reducer.isStreaming, submitting == 0 else { return }
        do {
            let page = try await client.messages(sessionID: storedSessionID, profile: profile, limit: pageSize)
            guard !reducer.isStreaming, submitting == 0 else { return }
            adopt(latest: page, keepingEarlier: true)
            if let failure, failure.isConnectivity { self.failure = nil }
            publish()
        } catch {
            // A background refresh failing is not worth interrupting the reader for.
        }
    }

    // MARK: - Sending

    /// Sends a message, with any pictures and files. It appears in the transcript at
    /// once and is marked failed if the backend never takes it.
    public func send(_ text: String, attachments: [OutgoingAttachment] = []) async {
        await send(text, attachments: attachments, shownAs: nil)
    }

    /// Sends `text` while the transcript shows `shownAs` (a skill's expanded body goes
    /// to Hermes; the bubble keeps the `/skill` that was typed).
    func send(_ text: String, attachments: [OutgoingAttachment] = [], shownAs: String?) async {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !attachments.isEmpty else { return }
        if keepsOneConversation, attachments.isEmpty, case .compact(let focus, let rerouted) = BotChatCommand.interpret(text) {
            if rerouted {
                reducer.appendNotice("This chat never resets: it is one continuous conversation, so it was compacted instead.")
                publish()
            }
            await compact(focus: focus)
            return
        }
        failure = nil
        isNewHere = false
        let shown = attachments.map(\.shown)
        let itemID = reducer.appendUserMessage(shownAs ?? text, attachments: shown)
        let turnsBefore = reducer.completedTurns
        submitting += 1
        publish()
        do {
            let result = try await submit(text, attachments: attachments)
            let rowID = result["user_row_id"].intValue
            reducer.setDelivery(.sent, forItem: itemID, rowID: rowID)
            // The stored row names its attachments without the pictures; keep this phone's previews.
            if let rowID, !shown.isEmpty { sentAttachments[rowID] = shown }
            // Queued, steered and redirected prompts also end in a turn. A very fast
            // turn can finish before this answer is processed; don't reopen it.
            if result["status"].stringValue != nil, reducer.completedTurns == turnsBefore { reducer.markStreaming() }
        } catch {
            let error = HermesError.wrap(error)
            reducer.setDelivery(.failed(error.errorDescription ?? "Not sent."), forItem: itemID)
            failure = error
        }
        submitting -= 1
        publish()
    }

    private func submit(_ text: String, attachments: [OutgoingAttachment]) async throws -> JSONValue {
        func attempt() async throws -> JSONValue {
            let runtime = try await attach()
            // Pictures wait on the live session for the next prompt; files land in its
            // workspace and are named in the prompt by an `@file:` reference.
            var stagedImages: [String] = []
            do {
                var references: [String] = []
                var notes: [String] = []
                for attachment in attachments {
                    switch attachment.kind {
                    case .image:
                        let result = try await transport.call(
                            "image.attach_bytes",
                            ["session_id": .string(runtime), "content_base64": .string(attachment.dataURL), "filename": .string(attachment.name)],
                            timeout: 120)
                        guard result["attached"].boolValue != false else {
                            throw HermesError.rpc(code: 0, message: "\(attachment.name) could not be attached.")
                        }
                        if let path = result["path"].stringValue { stagedImages.append(path) }
                        notes.append(result["text"].stringValue?.nonEmpty ?? "[User attached image: \(attachment.name)]")
                    case .file:
                        let result = try await transport.call(
                            "file.attach",
                            ["session_id": .string(runtime), "data_url": .string(attachment.dataURL), "name": .string(attachment.name)],
                            timeout: 120)
                        guard let reference = result["ref_text"].stringValue?.nonEmpty else {
                            throw HermesError.rpc(code: 0, message: "\(attachment.name) could not be attached.")
                        }
                        references.append(reference)
                    }
                }
                var prompt = text
                if !references.isEmpty { prompt += (prompt.isEmpty ? "" : "\n\n") + references.joined(separator: "\n") }
                if prompt.isEmpty { prompt = notes.joined(separator: "\n") }
                return try await transport.call("prompt.submit", ["session_id": .string(runtime), "text": .string(prompt)], timeout: 60)
            } catch {
                // Pictures left waiting would ride along with the next message.
                for path in stagedImages {
                    _ = try? await transport.call("image.detach", ["session_id": .string(runtime), "path": .string(path)], timeout: 10)
                }
                throw error
            }
        }
        do {
            return try await attempt()
        } catch let error as HermesError where Self.isStaleRuntime(error) {
            // The backend reaped the live session (idle too long, or it restarted). Attach again.
            runtimeID = nil
            return try await attempt()
        }
    }

    /// Stops the running turn.
    public func stop() async {
        guard let runtimeID else { return }
        do {
            let result = try await transport.call("session.interrupt", ["session_id": .string(runtimeID)], timeout: 15)
            if result["status"].stringValue == "not_interrupted", reducer.isStreaming {
                // Nothing was running on the backend, so no `message.complete` will come.
                reducer.endTurn()
                pendingApproval = nil
                pendingClarify = nil
                publish()
                await refresh()
            }
        } catch {
            failure = HermesError.wrap(error)
            publish()
        }
    }

    /// Compacts the conversation: Hermes summarises the earlier part so the
    /// thread carries on with a fresh working context, and says how it went.
    public func compact(focus: String? = nil) async {
        guard !reducer.isStreaming, submitting == 0 else { return }
        failure = nil
        submitting += 1
        publish()
        do {
            let runtime = try await attach()
            var params: [String: JSONValue] = ["session_id": .string(runtime)]
            if let focus = focus?.nonEmpty { params["focus_topic"] = .string(focus) }
            let result = try await transport.call("session.compress", .object(params), timeout: 300)
            // Compaction can continue the conversation under a new stored id.
            if let stored = result["info"]["stored_session_id"].stringValue?.nonEmpty { storedSessionID = stored }
            if let model = result["info"]["model"].stringValue?.nonEmpty { self.model = model }
            submitting -= 1
            await refresh()
            reducer.appendNotice(Self.compactionNotice(result))
        } catch {
            submitting -= 1
            failure = HermesError.wrap(error)
        }
        publish()
    }

    static func compactionNotice(_ result: JSONValue) -> String {
        if result["lock_held"].boolValue == true {
            return result["message"].stringValue?.nonEmpty ?? "It is already being compacted. Try again in a moment."
        }
        let before = result["before_messages"].intValue
        let after = result["after_messages"].intValue
        if result["status"].stringValue == "aborted" || before == after {
            return "Nothing to compact yet."
        }
        if let before, let after {
            return "Compacted: \(before) messages summarised into \(after)."
        }
        return "Compacted."
    }

    // MARK: - Approvals and questions

    /// Answers the pending approval. `all` applies the choice to every approval waiting in this thread.
    public func answerApproval(_ choice: ApprovalChoice, all: Bool = false, reason: String? = nil) async {
        guard let approval = pendingApproval else { return }
        pendingApproval = nil
        publish()
        var result: [String: JSONValue] = ["choice": .string(choice.rawValue)]
        if all { result["all"] = true }
        if let reason = reason?.nonEmpty { result["reason"] = .string(reason) }
        do {
            if let request = approval.serverRequest {
                try await transport.respond(to: request, result: .object(result))
            } else {
                guard let runtimeID else { throw HermesError.notConnected }
                result["session_id"] = .string(runtimeID)
                if let requestID = approval.requestID { result["request_id"] = .string(requestID) }
                _ = try await transport.call("approval.respond", .object(result), timeout: 15)
            }
        } catch {
            pendingApproval = approval
            failure = HermesError.wrap(error)
            publish()
        }
    }

    /// Answers the pending questions. Keys are question ids; a question left out is skipped.
    public func answerClarify(_ answers: [String: String]) async {
        guard let clarify = pendingClarify, let request = clarify.serverRequest else { return }
        pendingClarify = nil
        publish()
        var wire: [String: JSONValue] = [:]
        for question in clarify.questions {
            wire[question.id] = answers[question.id]?.nonEmpty.map(JSONValue.string) ?? .null
        }
        do {
            try await transport.respond(to: request, result: ["answers": .object(wire), "outcome": "submitted"])
        } catch {
            pendingClarify = clarify
            failure = HermesError.wrap(error)
            publish()
        }
    }

    /// Dismisses the pending questions without answering; the agent carries on without them.
    public func cancelClarify() async {
        guard let clarify = pendingClarify, let request = clarify.serverRequest else { return }
        pendingClarify = nil
        publish()
        try? await transport.respond(to: request, result: ["outcome": "cancelled"])
    }

    /// Releases the thread's live session on the backend. Call it when leaving an
    /// idle thread; it does nothing while a turn is running.
    public func detach() async {
        guard let runtimeID, !reducer.isStreaming, submitting == 0 else { return }
        self.runtimeID = nil
        _ = try? await transport.call("session.close", ["session_id": .string(runtimeID)], timeout: 10)
    }

    // MARK: - Attaching

    // MARK: - For commands and the model menu (ChatCommands.swift)

    var gateway: any GatewayTransport { transport }

    /// The live session's id, attaching (or creating the thread) first if needed.
    func liveSession() async throws -> String {
        do {
            return try await attach()
        } catch let error as HermesError where Self.isStaleRuntime(error) {
            runtimeID = nil
            return try await attach()
        }
    }

    func noteModel(_ model: String) {
        self.model = model
    }

    func addNotice(_ text: String, style: Notice.Style = .info) {
        reducer.appendNotice(text, style: style)
        publish()
    }

    func beginCommand() {
        failure = nil
        submitting += 1
        publish()
    }

    func endCommand() {
        submitting = max(0, submitting - 1)
        publish()
    }

    /// Attaches the thread to the socket (once) and returns its runtime id.
    private func attach() async throws -> String {
        if let runtimeID { return runtimeID }
        if let attachTask { return try await attachTask.value }
        let task = Task { try await self.performAttach() }
        attachTask = task
        defer { attachTask = nil }
        do {
            let runtime = try await task.value
            claimBufferedTraffic()
            return runtime
        } catch {
            unclaimedEvents.removeAll()
            unclaimedRequests.removeAll()
            throw error
        }
    }

    private func performAttach() async throws -> String {
        var params: [String: JSONValue] = ["source": "gui"]
        if let profile { params["profile"] = .string(profile) }

        let result: JSONValue
        if let storedSessionID {
            params["session_id"] = .string(storedSessionID)
            params["omit_messages"] = true
            result = try await transport.call("session.resume", .object(params), timeout: 60)
        } else {
            result = try await transport.call("session.create", .object(params), timeout: 60)
            storedSessionID = result["stored_session_id"].stringValue?.nonEmpty
            isNewHere = true
        }
        guard let runtime = result["session_id"].stringValue?.nonEmpty else {
            throw HermesError.decoding("the backend did not return a session id")
        }
        if runtime != lastRuntimeID { lastSeq = 0 }
        runtimeID = runtime
        lastRuntimeID = runtime
        if let model = result["info"]["model"].stringValue?.nonEmpty { self.model = model }

        attachFoundRunning = result["running"].boolValue == true
        attachInflightText = result["inflight"]["assistant"].stringValue?.nonEmpty
        if attachFoundRunning {
            // A turn is already going (started before this object attached). A thread
            // that was streaming here keeps its own text; a fresh one starts from the
            // backend's snapshot of the reply so far.
            if !reducer.isStreaming { showRunningTurn() }
            await restorePendingApprovals(runtime: runtime)
        }
        return runtime
    }

    private func showRunningTurn() {
        reducer.markStreaming()
        if let partial = attachInflightText {
            reducer.apply(GatewayEvent(type: "message.delta", payload: ["text": .string(partial)]))
        }
    }

    private func restorePendingApprovals(runtime: String) async {
        guard pendingApproval == nil,
              let result = try? await transport.call("approval.pending", ["session_id": .string(runtime)], timeout: 10),
              let first = result["approvals"].arrayValue?.first
        else { return }
        let id = first["request_id"].stringValue ?? UUID().uuidString
        pendingApproval = ApprovalRequest(id: id, params: first, serverRequest: nil)
    }

    /// Applies the session traffic that arrived while the runtime id was still unknown.
    private func claimBufferedTraffic() {
        guard !isRecovering else { return }  // recovery replays first, then calls this itself
        let events = unclaimedEvents
        let requests = unclaimedRequests
        unclaimedEvents.removeAll()
        unclaimedRequests.removeAll()
        for event in events where event.sessionID == runtimeID { process(event) }
        for request in requests where request.sessionID == runtimeID { process(request) }
    }

    private static func isStaleRuntime(_ error: HermesError) -> Bool {
        guard case .rpc(let code, let message) = error else { return false }
        return code == 4007 || message.lowercased().contains("session not found")
    }

    // MARK: - Incoming traffic

    private func receive(_ event: GatewayEvent) {
        guard let sessionID = event.sessionID else {
            receiveGlobal(event)
            return
        }
        if isRecovering || attachTask != nil {
            // Events can beat the answer to `session.create`, and after a reconnect the
            // missed ones must be replayed first. Hold everything until the id is settled.
            if unclaimedEvents.count < 2000 { unclaimedEvents.append(event) }
            return
        }
        guard sessionID == runtimeID else { return }
        process(event)
    }

    private func process(_ event: GatewayEvent) {
        if let seq = event.seq {
            guard seq > lastSeq else { return }  // already applied (a replay overlap)
            lastSeq = seq
        }

        switch event.type {
        case "session.title":
            if let title = event.payload["title"].stringValue?.nonEmpty { self.title = title }
        case "session.info":
            if let model = event.payload["model"].stringValue?.nonEmpty { self.model = model }
        case "request.cancel":
            let id = event.payload["id"].stringValue
            if pendingApproval?.serverRequest?.id == id { pendingApproval = nil }
            if pendingClarify?.id == id { pendingClarify = nil }
        case "approval.cancelled":
            pendingApproval = nil
        default:
            guard reducer.apply(event) else { return }
            if event.type == "message.complete" || event.type == "error" {
                pendingApproval = nil
                pendingClarify = nil
            }
        }
        publish()
    }

    private func receiveGlobal(_ event: GatewayEvent) {
        switch event.type {
        case "sessions.changed":
            scheduleRefresh()
        case "session.title":
            // Broadcast copies carry the stored id in the payload.
            if event.payload["session_id"].stringValue == storedSessionID, storedSessionID != nil,
               let title = event.payload["title"].stringValue?.nonEmpty
            {
                self.title = title
            }
        default:
            break
        }
    }

    private func receive(_ request: ServerRequest) {
        guard request.sessionID != nil else { return }
        if isRecovering || attachTask != nil {
            if unclaimedRequests.count < 100 { unclaimedRequests.append(request) }
            return
        }
        guard request.sessionID == runtimeID else { return }
        process(request)
    }

    private func process(_ request: ServerRequest) {
        switch request.method {
        case "approval":
            pendingApproval = ApprovalRequest(id: request.id, params: request.params, serverRequest: request)
        case "clarify":
            pendingClarify = ClarifyRequest(serverRequest: request)
        case "sudo", "secret", "display.install.sudo", "vault.code", "vault.unlock_prompt":
            // One-string prompts: an empty value means "declined".
            reducer.appendNotice("Hermes asked for a password or secret. Answer that one on your Mac.", style: .warning)
            let transport = transport
            Task { try? await transport.respond(to: request, result: ["value": ""]) }
        default:
            let transport = transport
            Task { try? await transport.reject(request, message: "Hermes Mobile cannot show \(request.method)") }
        }
        publish()
    }

    private func receive(_ state: GatewayState) async {
        switch state {
        case .connected(let ready):
            let previousEpoch = replayEpoch
            replayEpoch = ready.replayEpoch
            guard wasDisconnected else { return }
            wasDisconnected = false
            await recover(previousEpoch: previousEpoch, ready: ready)
        case .reconnecting, .failed, .idle:
            if runtimeID != nil || attachTask != nil { wasDisconnected = true }
        case .connecting:
            break
        }
    }

    /// After the socket comes back: re-attach, then replay what was missed or reload.
    private func recover(previousEpoch: String?, ready: GatewayReady) async {
        guard let oldRuntime = runtimeID, storedSessionID != nil else {
            runtimeID = nil
            return
        }
        let seen = lastSeq
        isRecovering = true
        runtimeID = nil
        do {
            let runtime = try await attach()
            var replayed = false
            if runtime == oldRuntime, let previousEpoch, previousEpoch == ready.replayEpoch {
                let result = try await transport.call(
                    "session.events.since", ["session_id": .string(runtime), "last_seen": .number(Double(seen))], timeout: 20)
                if result["truncated"].boolValue != true, result["epoch"].stringValue == previousEpoch {
                    for params in result["events"].arrayValue ?? [] {
                        if let event = GatewayEvent(params: params), event.sessionID == runtime { process(event) }
                    }
                    for open in result["open_requests"].arrayValue ?? [] {
                        guard let method = open["method"].stringValue else { continue }
                        let rawID = open["id"]
                        process(ServerRequest(
                            id: rawID.stringValue ?? rawID.intValue.map(String.init) ?? "", method: method, sessionID: runtime,
                            params: open["params"], rawID: rawID))
                    }
                    replayed = true
                } else if let latest = result["latest_seq"].intValue {
                    lastSeq = max(lastSeq, latest)
                }
            }
            if !replayed {
                // The missed events are gone (a new backend process, a new live session, or
                // the replay buffer rolled over). The stored transcript is the truth, and the
                // resume answer says whether a turn is still going.
                await reloadAfterGap()
            }
            isRecovering = false
            claimBufferedTraffic()
        } catch {
            isRecovering = false
            unclaimedEvents.removeAll()
            unclaimedRequests.removeAll()
            failure = HermesError.wrap(error)
        }
        publish()
    }

    private func reloadAfterGap() async {
        guard let storedSessionID else { return }
        guard let page = try? await client.messages(sessionID: storedSessionID, profile: profile, limit: pageSize) else { return }
        storedRows = page.messages
        nextEarlierOffset = page.limit
        hasEarlier = page.returned > 0 && page.returned >= page.limit
        reducer.setStored(page.messages)
        if attachFoundRunning {
            showRunningTurn()
        } else {
            pendingApproval = nil
            pendingClarify = nil
        }
    }

    // MARK: - Stored rows

    /// Takes a freshly fetched latest page. With `keepingEarlier`, earlier pages
    /// already loaded stay in front of it when the two still join up.
    private func adopt(latest page: MessagePage, keepingEarlier: Bool) {
        let incoming = page.messages
        var merged = incoming
        var keptEarlier = false
        if keepingEarlier, let firstIncoming = incoming.first?.id, let lastKnown = storedRows.last?.id {
            let older = storedRows.filter { $0.id < firstIncoming }
            // They join up when the new page reaches back to rows we already have.
            if firstIncoming <= lastKnown || page.returned < page.limit {
                merged = older + incoming
                keptEarlier = !older.isEmpty
            }
        }

        let known = Set(storedRows.map(\.id))
        let unchanged = merged.map(\.id) == storedRows.map(\.id)
        storedRows = merged
        if keptEarlier {
            // Offsets count from the end, so every new row pushes the earlier pages further back.
            nextEarlierOffset += incoming.filter { !known.contains($0.id) }.count
        } else {
            nextEarlierOffset = page.limit
            hasEarlier = page.returned > 0 && page.returned >= page.limit
        }
        guard !reducer.isStreaming else { return }  // never rebuild the list under a live turn
        guard !unchanged || reducer.items.isEmpty else { return }

        // After a turn streamed here, the stored rows say the same thing as the
        // live items. Keep the live ones so the list does not rebuild under the reader.
        let stored = TranscriptReducer.items(from: merged)
        if Self.conversation(stored) == Self.conversation(reducer.items), !reducer.items.isEmpty { return }
        reducer.setStored(merged)
    }

    /// The user and assistant text of a transcript, for telling "same conversation" apart from "new rows".
    private static func conversation(_ items: [TranscriptItem]) -> [String] {
        items.compactMap { item in
            switch item.kind {
            case .user(let message): "u:" + message.text.trimmingCharacters(in: .whitespacesAndNewlines)
            case .assistant(let message): "a:" + message.text.trimmingCharacters(in: .whitespacesAndNewlines)
            case .tool(let call): "t:" + call.name
            default: nil
            }
        }
    }

    private func scheduleRefresh() {
        guard hasLoaded, storedSessionID != nil, !reducer.isStreaming, submitting == 0 else { return }
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            await self?.refresh()
        }
    }

    // MARK: - Publishing

    /// The items with the attachments this phone sent put back on their stored rows.
    private func withSentAttachments(_ items: [TranscriptItem]) -> [TranscriptItem] {
        guard !sentAttachments.isEmpty else { return items }
        return items.map { item in
            guard let rowID = item.rowID, let sent = sentAttachments[rowID], case .user(var message) = item.kind else { return item }
            message.attachments = sent
            var item = item
            item.kind = .user(message)
            return item
        }
    }

    /// Copies the reducer's state into the observed properties and recomputes `phase`.
    private func publish() {
        let current = withSentAttachments(reducer.items)
        if items != current { items = current }
        if statusLine != reducer.statusLine { statusLine = reducer.statusLine }
        if let latest = reducer.usage, latest != usage { usage = latest }

        let next: Phase
        if pendingApproval != nil || pendingClarify != nil {
            next = .waitingForApproval
        } else if reducer.isStreaming || submitting > 0 {
            next = .streaming
        } else if isLoading {
            next = .loading
        } else if let failure {
            next = .failed(failure)
        } else {
            next = .idle
        }
        if next != phase { phase = next }
    }
}

/// Cancels its tasks when the owner goes away.
final class TaskBag: @unchecked Sendable {
    private let lock = NSLock()
    private var tasks: [Task<Void, Never>] = []

    func add(_ task: Task<Void, Never>) {
        lock.lock()
        tasks.append(task)
        lock.unlock()
    }

    deinit {
        for task in tasks { task.cancel() }
    }
}
