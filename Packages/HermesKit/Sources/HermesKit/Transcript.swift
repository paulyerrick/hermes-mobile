import Foundation

/// One thing shown in a thread: a message, a block of reasoning, a tool call or a notice.
public struct TranscriptItem: Identifiable, Sendable, Hashable {
    /// Stable while the item is on screen. Stored rows are `row-<id>` (and
    /// `row-<id>-reasoning`), tool calls are `tool-<call id>`, live items are `live-<n>`.
    public let id: String
    public var kind: Kind
    public var timestamp: Date?
    /// The stored row this item came from, once known.
    public var rowID: Int?

    public enum Kind: Sendable, Hashable {
        case user(UserMessage)
        case assistant(AssistantMessage)
        case reasoning(ReasoningBlock)
        case tool(ToolCall)
        case notice(Notice)
    }

    public init(id: String, kind: Kind, timestamp: Date? = nil, rowID: Int? = nil) {
        self.id = id
        self.kind = kind
        self.timestamp = timestamp
        self.rowID = rowID
    }
}

public struct UserMessage: Sendable, Hashable {
    public var text: String
    /// Pictures and files sent with the message.
    public var attachments: [MessageAttachment]
    public var delivery: Delivery

    public enum Delivery: Sendable, Hashable {
        /// Sent from this phone and not yet acknowledged.
        case sending
        /// Accepted by the backend, or loaded from the stored transcript.
        case sent
        /// The backend never took it. The text says why.
        case failed(String)
    }

    public init(text: String, attachments: [MessageAttachment] = [], delivery: Delivery = .sent) {
        self.text = text
        self.attachments = attachments
        self.delivery = delivery
    }

    /// A stored message, with the attachment markers Hermes wrote into its text taken out.
    public init(stored text: String) {
        let (rest, attachments) = AttachmentMarkers.split(text)
        self.init(text: rest, attachments: attachments)
    }
}

public struct AssistantMessage: Sendable, Hashable {
    /// Markdown.
    public var text: String
    /// True while tokens are still arriving.
    public var isStreaming: Bool

    public init(text: String, isStreaming: Bool = false) {
        self.text = text
        self.isStreaming = isStreaming
    }
}

/// The model's reasoning, which the UI shows collapsed.
public struct ReasoningBlock: Sendable, Hashable {
    public var text: String
    public var isStreaming: Bool

    public init(text: String, isStreaming: Bool = false) {
        self.text = text
        self.isStreaming = isStreaming
    }
}

public struct ToolCall: Sendable, Hashable {
    /// The backend's id for the call.
    public var callID: String
    /// The tool's raw name, e.g. `search_files`.
    public var name: String
    /// What the call is in words, e.g. "Searching files".
    public var label: String
    public var emoji: String?
    /// A one-line hint of what it is working on (a path, a query), when the backend offers one.
    public var preview: String?
    /// The arguments as pretty-printed JSON.
    public var arguments: String?
    /// The result as text (often JSON).
    public var result: String?
    /// A short summary of the result, when the backend offers one.
    public var summary: String?
    public var status: Status
    public var durationSeconds: Double?
    /// 0…1 while an MCP tool reports progress.
    public var progress: Double?
    public var progressMessage: String?

    public enum Status: String, Sendable, Hashable {
        /// The model is still writing the call's arguments.
        case generating
        case running
        case succeeded
        case failed
        /// The turn was stopped before the call finished.
        case cancelled
    }

    public var isFinished: Bool { status == .succeeded || status == .failed || status == .cancelled }

    public init(
        callID: String, name: String, label: String? = nil, emoji: String? = nil, preview: String? = nil,
        arguments: String? = nil, result: String? = nil, summary: String? = nil, status: Status = .running,
        durationSeconds: Double? = nil, progress: Double? = nil, progressMessage: String? = nil
    ) {
        self.callID = callID
        self.name = name
        self.label = label ?? Self.humanize(name)
        self.emoji = emoji
        self.preview = preview
        self.arguments = arguments
        self.result = result
        self.summary = summary
        self.status = status
        self.durationSeconds = durationSeconds
        self.progress = progress
        self.progressMessage = progressMessage
    }

    /// `search_files` → "Search files"; `mcp__github__list_issues` → "Github: list issues".
    public static func humanize(_ name: String) -> String {
        var parts = name.components(separatedBy: "__").filter { !$0.isEmpty }
        if parts.first == "mcp" { parts.removeFirst() }
        let words = parts.map { $0.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ") }
        guard let first = words.first, !first.isEmpty else { return name }
        let head = first.prefix(1).uppercased() + first.dropFirst()
        return words.count > 1 ? "\(head): \(words.dropFirst().joined(separator: " "))" : head
    }
}

public struct Notice: Sendable, Hashable {
    public var text: String
    public var style: Style

    public enum Style: String, Sendable, Hashable { case info, warning, error }

    public init(text: String, style: Style = .info) {
        self.text = text
        self.style = style
    }
}

extension TranscriptItem {
    public var userMessage: UserMessage? { if case .user(let value) = kind { value } else { nil } }
    public var assistantMessage: AssistantMessage? { if case .assistant(let value) = kind { value } else { nil } }
    public var reasoning: ReasoningBlock? { if case .reasoning(let value) = kind { value } else { nil } }
    public var toolCall: ToolCall? { if case .tool(let value) = kind { value } else { nil } }
    public var notice: Notice? { if case .notice(let value) = kind { value } else { nil } }

    /// Plain text for copy and share.
    public var plainText: String {
        switch kind {
        case .user(let message):
            ([message.text] + message.attachments.map { "[Attached: \($0.name)]" }).filter { !$0.isEmpty }.joined(separator: "\n")
        case .assistant(let message): message.text
        case .reasoning(let block): block.text
        case .tool(let call): [call.label, call.result].compactMap { $0 }.joined(separator: "\n")
        case .notice(let notice): notice.text
        }
    }
}

/// Token and context numbers for a thread, from `message.complete` and `session.usage`.
public struct TurnUsage: Sendable, Hashable {
    public var model: String?
    public var inputTokens: Int
    public var outputTokens: Int
    public var totalTokens: Int
    public var apiCalls: Int
    public var contextUsed: Int?
    public var contextMax: Int?
    /// 0–100.
    public var contextPercent: Int?
    public var costUSD: Double?

    public init(payload: JSONValue) {
        model = payload["model"].stringValue?.nonEmpty
        inputTokens = payload["input"].intValue ?? 0
        outputTokens = payload["output"].intValue ?? 0
        totalTokens = payload["total"].intValue ?? 0
        apiCalls = payload["calls"].intValue ?? 0
        contextUsed = payload["context_used"].intValue
        contextMax = payload["context_max"].intValue
        contextPercent = payload["context_percent"].intValue
        costUSD = payload["cost_usd"].doubleValue
    }
}

/// Builds and maintains the item list of one thread.
///
/// Two inputs feed the same list: stored rows from REST (`setStored`,
/// `prependStored`) and live socket events (`apply`). The reducer is a plain
/// value with no I/O, so it can be tested by replaying recorded data.
public struct TranscriptReducer: Sendable {
    public private(set) var items: [TranscriptItem] = []
    /// True between `message.start` (or the first delta) and `message.complete`.
    public private(set) var isStreaming = false
    /// The transient status line ("synthesizing…", "compacting context…"), nil when there is none.
    public private(set) var statusLine: String?
    /// Usage from the most recent `message.complete` or `session.usage`.
    public private(set) var usage: TurnUsage?
    /// The outcome of the turn that just ended, until the next turn starts.
    public private(set) var lastTurnStatus: TurnStatus?

    /// How many turns have ended since this reducer was created.
    public private(set) var completedTurns = 0

    public enum TurnStatus: String, Sendable, Hashable { case complete, error, interrupted }

    private var liveCounter = 0
    /// Where the current turn's items start.
    private var turnStart: Int?
    private var openAssistantID: String?
    private var openReasoningID: String?
    /// UTF-16 length already applied per reply segment, to drop re-sent chunks.
    private var segmentProgress: [Int: Int] = [:]
    private var currentTurnID: String?

    public init() {}

    // MARK: - Stored rows

    /// Items for a run of stored rows (oldest first).
    public static func items(from messages: [StoredMessage]) -> [TranscriptItem] {
        var items: [TranscriptItem] = []
        var toolIndex: [String: Int] = [:]

        for message in messages {
            if message.displayKind == "hidden" { continue }
            switch message.role {
            case "user":
                let text = message.content.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                if let kind = message.displayKind, isFailureKind(kind) {
                    items.append(.init(id: "row-\(message.id)", kind: .notice(.init(text: text, style: .error)), timestamp: message.timestamp, rowID: message.id))
                } else {
                    items.append(.init(id: "row-\(message.id)", kind: .user(.init(stored: text)), timestamp: message.timestamp, rowID: message.id))
                }

            case "assistant":
                if let reasoning = message.reasoning?.trimmingCharacters(in: .whitespacesAndNewlines), !reasoning.isEmpty {
                    items.append(.init(
                        id: "row-\(message.id)-reasoning", kind: .reasoning(.init(text: reasoning)), timestamp: message.timestamp,
                        rowID: message.id))
                }
                let text = message.content.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    if let kind = message.displayKind, isFailureKind(kind) {
                        items.append(.init(id: "row-\(message.id)", kind: .notice(.init(text: text, style: .error)), timestamp: message.timestamp, rowID: message.id))
                    } else {
                        items.append(.init(id: "row-\(message.id)", kind: .assistant(.init(text: text)), timestamp: message.timestamp, rowID: message.id))
                    }
                }
                for call in message.toolCalls {
                    let label = message.toolCallLabels[call.id]?.first
                    let item = TranscriptItem(
                        id: "tool-\(call.id)",
                        kind: .tool(ToolCall(
                            callID: call.id, name: call.name, label: label?.text.nonEmpty, emoji: label?.emoji.nonEmpty,
                            preview: label?.preview.nonEmpty, arguments: prettyJSON(call.arguments), status: .succeeded)),
                        timestamp: message.timestamp, rowID: message.id)
                    toolIndex[call.id] = items.count
                    items.append(item)
                }

            case "tool":
                let result = message.content
                if let callID = message.toolCallID, let index = toolIndex[callID], case .tool(var call) = items[index].kind {
                    call.result = result
                    call.status = looksLikeFailure(result) ? .failed : .succeeded
                    items[index].kind = .tool(call)
                } else {
                    // A result whose call sits on an earlier page: show it on its own.
                    let callID = message.toolCallID ?? "row-\(message.id)"
                    let name = message.toolName ?? "tool"
                    items.append(.init(
                        id: "tool-\(callID)",
                        kind: .tool(ToolCall(callID: callID, name: name, result: result, status: looksLikeFailure(result) ? .failed : .succeeded)),
                        timestamp: message.timestamp, rowID: message.id))
                }

            default:
                continue
            }
        }

        // A call with no result at the very end of the transcript is still running.
        if let last = items.indices.last, case .tool(var call) = items[last].kind, call.result == nil {
            call.status = .running
            items[last].kind = .tool(call)
        }
        return items
    }

    /// Replaces the whole list with the stored transcript (oldest first) and ends any live turn state.
    public mutating func setStored(_ messages: [StoredMessage]) {
        items = Self.items(from: messages)
        resetTurn()
        isStreaming = false
        statusLine = nil
    }

    /// Adds an earlier page (oldest first) in front of the list, skipping rows already shown.
    public mutating func prependStored(_ messages: [StoredMessage]) {
        var position: [String: Int] = [:]
        for (index, item) in items.enumerated() { position[item.id] = index }

        var earlier: [TranscriptItem] = []
        var absorbed = Set<Int>()
        for var item in Self.items(from: messages) {
            guard let index = position[item.id] else {
                earlier.append(item)
                continue
            }
            // Already shown. The one case that still matters: the list holds only a
            // tool's result (its call was on this earlier page). Move the result onto
            // the call, which sits where the call was made.
            if case .tool(var call) = item.kind, case .tool(let orphan) = items[index].kind, items[index].rowID != item.rowID {
                if call.result == nil { call.result = orphan.result }
                if orphan.isFinished { call.status = orphan.status }
                item.kind = .tool(call)
                earlier.append(item)
                absorbed.insert(index)
            }
        }
        let kept = items.enumerated().filter { !absorbed.contains($0.offset) }.map(\.element)
        if let start = turnStart {
            turnStart = start - absorbed.filter { $0 < start }.count + earlier.count
        }
        items = earlier + kept
    }

    // MARK: - Local additions

    /// Appends the user's message before the backend has acknowledged it. Returns the item's id.
    @discardableResult
    public mutating func appendUserMessage(_ text: String, attachments: [MessageAttachment] = [], at date: Date = Date()) -> String {
        let id = nextLiveID()
        items.append(.init(id: id, kind: .user(.init(text: text, attachments: attachments, delivery: .sending)), timestamp: date))
        return id
    }

    /// Updates the delivery state of a message added with `appendUserMessage`.
    public mutating func setDelivery(_ delivery: UserMessage.Delivery, forItem id: String, rowID: Int? = nil) {
        guard let index = items.firstIndex(where: { $0.id == id }), case .user(var message) = items[index].kind else { return }
        message.delivery = delivery
        items[index].kind = .user(message)
        if let rowID { items[index].rowID = rowID }
    }

    /// Appends a notice (an error, an explanation) at the end of the list.
    public mutating func appendNotice(_ text: String, style: Notice.Style = .info) {
        items.append(.init(id: nextLiveID(), kind: .notice(.init(text: text, style: style)), timestamp: Date()))
    }

    /// Ends the current turn without a `message.complete`, e.g. when the backend says nothing is running.
    public mutating func endTurn(as status: TurnStatus = .interrupted) {
        closeAssistant()
        closeReasoning()
        settleTools(as: status == .complete ? .succeeded : .cancelled)
        lastTurnStatus = status
        isStreaming = false
        statusLine = nil
        completedTurns += 1
        resetTurn()
    }

    /// Marks a turn as running without an event, e.g. when a resumed session reports `running`.
    public mutating func markStreaming() {
        if !isStreaming {
            isStreaming = true
            lastTurnStatus = nil
            if turnStart == nil { turnStart = items.count }
        }
    }

    // MARK: - Live events

    /// Folds one live event into the list. Returns true when anything visible changed.
    @discardableResult
    public mutating func apply(_ event: GatewayEvent) -> Bool {
        let payload = event.payload
        switch event.type {
        case "message.start":
            let turnID = payload["turn_id"].stringValue
            if let turnID, turnID == currentTurnID, isStreaming { return false }  // a re-sent frame of this turn
            beginTurn(id: turnID)
            if let text = (payload["display_text"].stringValue ?? payload["text"].stringValue)?.nonEmpty {
                items.append(.init(id: nextLiveID(), kind: .notice(.init(text: text)), timestamp: Date()))
            }
            return true

        case "message.delta":
            guard let text = payload["text"].stringValue else {
                // A null chunk closes the current reply segment (tool lines follow).
                return closeAssistant()
            }
            guard !text.isEmpty else { return false }
            ensureTurn(id: payload["turn_id"].stringValue)
            let chunk = unseenPart(of: text, segment: payload["segment"].intValue, offset: payload["offset"].intValue)
            guard !chunk.isEmpty else { return false }
            closeReasoning()
            appendToAssistant(chunk)
            return true

        case "reasoning.delta":
            guard let text = payload["text"].stringValue, !text.isEmpty else { return false }
            ensureTurn(id: nil)
            appendToReasoning(text)
            return true

        case "reasoning.available":
            guard let text = payload["text"].stringValue?.nonEmpty else { return false }
            ensureTurn(id: nil)
            if openReasoningID != nil {
                closeReasoning()
            } else if !turnItems.contains(where: { $0.reasoning?.text == text }) {
                items.append(.init(id: nextLiveID(), kind: .reasoning(.init(text: text)), timestamp: Date()))
            }
            return true

        case "thinking.delta":
            // Not model reasoning: the spinner line ("synthesizing…"). Empty text clears it.
            let text = payload["text"].stringValue?.nonEmpty
            guard text != statusLine else { return false }
            statusLine = text
            return true

        case "status.update":
            let text = payload["text"].stringValue?.nonEmpty
            guard text != statusLine else { return false }
            statusLine = text
            return true

        case "message.interim":
            guard let text = payload["text"].stringValue else { return false }
            ensureTurn(id: payload["turn_id"].stringValue)
            let streamed = payload["already_streamed"].boolValue ?? false
            if streamed, let index = openAssistantIndex, case .assistant(var message) = items[index].kind {
                if !text.isEmpty { message.text = text }
                message.isStreaming = false
                items[index].kind = .assistant(message)
                openAssistantID = nil
            } else if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      !(streamed && turnItems.contains { $0.assistantMessage?.text == text })
            {
                closeAssistant()
                items.append(.init(id: nextLiveID(), kind: .assistant(.init(text: text)), timestamp: Date()))
            }
            return true

        case "tool.generating":
            guard let name = payload["name"].stringValue?.nonEmpty else { return false }
            ensureTurn(id: nil)
            closeAssistant()
            closeReasoning()
            // One placeholder per tool name is enough until its real call arrives.
            if turnItems.contains(where: { $0.toolCall?.status == .generating && $0.toolCall?.name == name }) { return false }
            let id = nextLiveID()
            items.append(.init(id: id, kind: .tool(ToolCall(callID: id, name: name, status: .generating)), timestamp: Date()))
            return true

        case "tool.start":
            guard let toolID = payload["tool_id"].stringValue?.nonEmpty else { return false }
            let name = payload["name"].stringValue ?? "tool"
            ensureTurn(id: nil)
            closeAssistant()
            closeReasoning()
            let label = Self.firstLabel(payload["labels"])
            var call = ToolCall(
                callID: toolID, name: name, label: label?.text.nonEmpty, emoji: label?.emoji.nonEmpty,
                preview: (label?.preview.nonEmpty ?? payload["preview"].stringValue?.nonEmpty ?? payload["context"].stringValue?.nonEmpty),
                arguments: Self.argumentsText(payload), status: .running)
            if let index = toolItemIndex(callID: toolID) {
                if case .tool(let existing) = items[index].kind, existing.isFinished { return false }  // re-sent frame
                items[index].kind = .tool(call)
            } else if let index = items.indices.reversed().first(where: {
                items[$0].toolCall?.status == .generating && items[$0].toolCall?.name == name
            }) {
                // Upgrade the placeholder in place so the row does not jump.
                call.callID = toolID
                items[index].kind = .tool(call)
            } else {
                items.append(.init(id: "tool-\(toolID)", kind: .tool(call), timestamp: Date()))
            }
            return true

        case "tool.progress":
            guard let toolID = payload["tool_id"].stringValue, let index = toolItemIndex(callID: toolID),
                  case .tool(var call) = items[index].kind
            else { return false }
            if let percent = payload["percent"].doubleValue {
                call.progress = min(max(percent / 100, 0), 1)
            } else if let progress = payload["progress"].doubleValue, let total = payload["total"].doubleValue, total > 0 {
                call.progress = min(max(progress / total, 0), 1)
            }
            call.progressMessage = payload["message"].stringValue?.nonEmpty
            items[index].kind = .tool(call)
            return true

        case "tool.complete":
            guard let toolID = payload["tool_id"].stringValue?.nonEmpty else { return false }
            let name = payload["name"].stringValue ?? "tool"
            ensureTurn(id: nil)
            let index: Int
            if let existing = toolItemIndex(callID: toolID) {
                index = existing
            } else if let placeholder = items.indices.reversed().first(where: {
                items[$0].toolCall?.status == .generating && items[$0].toolCall?.name == name
            }) {
                index = placeholder
            } else {
                items.append(.init(id: "tool-\(toolID)", kind: .tool(ToolCall(callID: toolID, name: name)), timestamp: Date()))
                index = items.count - 1
            }
            guard case .tool(var call) = items[index].kind else { return false }
            call.callID = toolID
            if let label = Self.firstLabel(payload["labels"]) {
                if let text = label.text.nonEmpty { call.label = text }
                if let emoji = label.emoji.nonEmpty { call.emoji = emoji }
                if call.preview == nil { call.preview = label.preview.nonEmpty }
            }
            if call.arguments == nil { call.arguments = Self.argumentsText(payload) }
            let resultText = payload["result_text"].stringValue?.nonEmpty ?? Self.text(of: payload["result"])
            call.result = resultText
            call.summary = payload["summary"].stringValue?.nonEmpty
            call.durationSeconds = payload["duration_s"].doubleValue
            call.progress = nil
            call.progressMessage = nil
            call.status = Self.resultIsFailure(payload["result"], text: resultText) ? .failed : .succeeded
            items[index].kind = .tool(call)
            return true

        case "message.complete":
            let status = TurnStatus(rawValue: payload["status"].stringValue ?? "complete") ?? .complete
            let text = Self.text(of: payload["text"]) ?? ""
            let reused = payload["response_reused"].boolValue ?? false
            ensureTurn(id: nil)
            closeReasoning()

            if let index = openAssistantIndex, case .assistant(var message) = items[index].kind {
                // The open segment is the final reply. Take the authoritative text only
                // when it extends what streamed (a cut-short stream); a final text that
                // differs otherwise may span earlier segments and would duplicate them.
                let streamed = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if status == .complete, !reused, !text.isEmpty, streamed.isEmpty || text.hasPrefix(streamed) { message.text = text }
                message.isStreaming = false
                items[index].kind = .assistant(message)
                openAssistantID = nil
            } else if status != .error, !reused, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      !turnItems.contains(where: { $0.assistantMessage?.text == text })
            {
                items.append(.init(id: nextLiveID(), kind: .assistant(.init(text: text)), timestamp: Date()))
            }

            switch status {
            case .complete:
                settleTools(as: .succeeded)
            case .interrupted:
                settleTools(as: .cancelled)
                if !(payload["paused"].boolValue ?? false) {
                    items.append(.init(id: nextLiveID(), kind: .notice(.init(text: "Stopped.", style: .info)), timestamp: Date()))
                }
            case .error:
                settleTools(as: .failed)
                let reason = payload["error"].stringValue?.nonEmpty ?? text.nonEmpty ?? "The turn failed."
                items.append(.init(id: nextLiveID(), kind: .notice(.init(text: reason, style: .error)), timestamp: Date()))
            }
            if let warning = payload["warning"].stringValue?.nonEmpty {
                items.append(.init(id: nextLiveID(), kind: .notice(.init(text: warning, style: .warning)), timestamp: Date()))
            }
            if !payload["usage"].isNull { usage = TurnUsage(payload: payload["usage"]) }
            lastTurnStatus = status
            isStreaming = false
            statusLine = nil
            completedTurns += 1
            resetTurn()
            return true

        case "session.usage":
            guard !payload["usage"].isNull else { return false }
            usage = TurnUsage(payload: payload["usage"])
            return true

        case "error":
            let message = payload["message"].stringValue?.nonEmpty ?? "Something went wrong."
            closeAssistant()
            closeReasoning()
            items.append(.init(id: nextLiveID(), kind: .notice(.init(text: message, style: .error)), timestamp: Date()))
            if isStreaming {
                settleTools(as: .failed)
                lastTurnStatus = .error
                isStreaming = false
                statusLine = nil
                completedTurns += 1
                resetTurn()
            }
            return true

        case "notice":
            guard let message = payload["message"].stringValue?.nonEmpty else { return false }
            items.append(.init(id: nextLiveID(), kind: .notice(.init(text: message)), timestamp: Date()))
            return true

        default:
            return false
        }
    }

    // MARK: - Turn bookkeeping

    private var turnItems: ArraySlice<TranscriptItem> {
        guard let start = turnStart, start <= items.count else { return [] }
        return items[start...]
    }

    private var openAssistantIndex: Int? {
        guard let id = openAssistantID else { return nil }
        return items.lastIndex { $0.id == id }
    }

    private mutating func nextLiveID() -> String {
        liveCounter += 1
        return "live-\(liveCounter)"
    }

    private mutating func beginTurn(id: String?) {
        closeAssistant()
        closeReasoning()
        resetTurn()
        currentTurnID = id
        turnStart = items.count
        isStreaming = true
        lastTurnStatus = nil
    }

    /// Starts a turn if events arrive without a `message.start` (a mid-turn attach).
    private mutating func ensureTurn(id: String?) {
        if turnStart == nil { turnStart = items.count }
        if !isStreaming {
            isStreaming = true
            lastTurnStatus = nil
        }
        if currentTurnID == nil { currentTurnID = id }
    }

    private mutating func resetTurn() {
        turnStart = nil
        openAssistantID = nil
        openReasoningID = nil
        segmentProgress = [:]
        currentTurnID = nil
    }

    /// The part of `text` not applied yet, given where the backend says this chunk starts.
    private mutating func unseenPart(of text: String, segment: Int?, offset: Int?) -> String {
        guard let segment, let offset else { return text }
        let applied = segmentProgress[segment] ?? 0
        let length = text.utf16.count
        if offset + length <= applied { return "" }
        var chunk = text
        if offset < applied {
            let skip = applied - offset
            chunk = String(decoding: Array(text.utf16.dropFirst(skip)), as: UTF16.self)
        }
        segmentProgress[segment] = max(applied, offset + length)
        return chunk
    }

    private mutating func appendToAssistant(_ chunk: String) {
        if let index = openAssistantIndex, case .assistant(var message) = items[index].kind {
            message.text += chunk
            items[index].kind = .assistant(message)
        } else {
            let id = nextLiveID()
            items.append(.init(id: id, kind: .assistant(.init(text: chunk, isStreaming: true)), timestamp: Date()))
            openAssistantID = id
        }
    }

    private mutating func appendToReasoning(_ chunk: String) {
        if let id = openReasoningID, let index = items.lastIndex(where: { $0.id == id }), case .reasoning(var block) = items[index].kind {
            block.text += chunk
            items[index].kind = .reasoning(block)
        } else {
            closeAssistant()
            let id = nextLiveID()
            items.append(.init(id: id, kind: .reasoning(.init(text: chunk, isStreaming: true)), timestamp: Date()))
            openReasoningID = id
        }
    }

    @discardableResult
    private mutating func closeAssistant() -> Bool {
        guard let index = openAssistantIndex, case .assistant(var message) = items[index].kind else {
            openAssistantID = nil
            return false
        }
        message.isStreaming = false
        items[index].kind = .assistant(message)
        openAssistantID = nil
        return true
    }

    private mutating func closeReasoning() {
        guard let id = openReasoningID else { return }
        openReasoningID = nil
        guard let index = items.lastIndex(where: { $0.id == id }), case .reasoning(var block) = items[index].kind else { return }
        block.isStreaming = false
        items[index].kind = .reasoning(block)
    }

    private func toolItemIndex(callID: String) -> Int? {
        items.lastIndex { $0.toolCall?.callID == callID }
    }

    /// Ends every unfinished tool call of the current turn.
    private mutating func settleTools(as status: ToolCall.Status) {
        guard let start = turnStart, start < items.count else { return }
        for index in start..<items.count {
            guard case .tool(var call) = items[index].kind, !call.isFinished else { continue }
            call.status = status
            call.progress = nil
            items[index].kind = .tool(call)
        }
    }

    // MARK: - Text helpers

    static func isFailureKind(_ kind: String) -> Bool {
        let kind = kind.lowercased()
        return kind.contains("fail") || kind.contains("error") || kind.contains("refus")
    }

    static func firstLabel(_ value: JSONValue) -> ToolLabel? {
        (value.arrayValue ?? []).lazy.compactMap { try? $0.decode(ToolLabel.self) }.first
    }

    static func argumentsText(_ payload: JSONValue) -> String? {
        if case .object(let args) = payload["args"], !args.isEmpty { return JSONValue.object(args).prettyPrinted() }
        return payload["args_text"].stringValue?.nonEmpty.flatMap(prettyJSON)
    }

    /// Pretty-prints JSON text; anything else comes back unchanged. Empty objects become nil.
    static func prettyJSON(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "{}" else { return nil }
        guard let data = trimmed.data(using: .utf8), let value = try? JSONDecoder().decode(JSONValue.self, from: data) else {
            return trimmed
        }
        return value.prettyPrinted()
    }

    /// A JSON value as display text: strings as they are, everything else pretty-printed.
    static func text(of value: JSONValue) -> String? {
        switch value {
        case .null: nil
        case .string(let text): text
        default: value.prettyPrinted()
        }
    }

    static func resultIsFailure(_ result: JSONValue, text: String?) -> Bool {
        if case .object = result { return objectIsFailure(result) }
        return text.map(looksLikeFailure) ?? false
    }

    /// True for a tool result that says it failed: `{"error": "…"}` or `{"success": false}`.
    static func looksLikeFailure(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("{"), let data = trimmed.data(using: .utf8),
              let value = try? JSONDecoder().decode(JSONValue.self, from: data)
        else { return false }
        return objectIsFailure(value)
    }

    private static func objectIsFailure(_ value: JSONValue) -> Bool {
        if value["success"].boolValue == false { return true }
        if value["ok"].boolValue == false { return true }
        if let error = value["error"].stringValue, !error.isEmpty { return true }
        if case .object = value["error"] { return true }
        return false
    }
}
