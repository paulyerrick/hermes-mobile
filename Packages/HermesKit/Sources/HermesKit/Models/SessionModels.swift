import Foundation

/// One thread, as the session list and the session detail return it.
public struct SessionSummary: Decodable, Sendable, Hashable, Identifiable {
    /// The stored session id (what REST and `session.resume` take).
    public var id: String
    /// Where the thread came from: `gui`, `tui`, `telegram`, `cron`, `webhook`, `local`, `oneshot`, …
    public var source: String
    public var title: String?
    /// The first line or two of the conversation.
    public var preview: String?
    public var model: String?
    /// The profile (bot) that owns the thread.
    public var profile: String?
    public var isDefaultProfile: Bool
    public var startedAt: Date?
    public var endedAt: Date?
    /// Latest activity across the thread's compression lineage.
    public var lastActive: Date?
    public var endReason: String?
    public var messageCount: Int
    public var toolCallCount: Int
    public var inputTokens: Int
    public var outputTokens: Int
    public var estimatedCostUSD: Double?
    public var workingDirectory: String?
    public var parentSessionID: String?
    public var archived: Bool
    public var pinned: Bool
    public var hidden: Bool
    public var unread: Bool
    /// True while a turn is running in some process.
    public var isActive: Bool
    /// The chat's name on its messaging platform, when it has one.
    public var displayName: String?
    public var chatType: String?
    public var lastActivityDescription: String?
    /// Optimistic-concurrency counter that session edits must echo.
    public var runtimeRevision: Int?
    public var runtimeGeneration: Int?
    /// The paired Hermes instance (Mac) the app got this row from. Never sent by
    /// the backend: the app sets it when it lists threads from several Macs. Nil
    /// means the one in use.
    public var instanceID: UUID?

    /// The title to show: the stored title, else the chat name, else the preview, else "Untitled".
    public var displayTitle: String {
        if let title = title?.nonEmpty { return title }
        if let displayName = displayName?.nonEmpty { return displayName }
        if let line = preview?.split(whereSeparator: \.isNewline).first.map(String.init)?.nonEmpty { return line }
        return "Untitled"
    }

    /// The moment to sort and group by.
    public var sortDate: Date? { lastActive ?? endedAt ?? startedAt }

    public init(
        id: String, source: String = "gui", title: String? = nil, preview: String? = nil, model: String? = nil,
        profile: String? = nil, isDefaultProfile: Bool = true, startedAt: Date? = nil, endedAt: Date? = nil,
        lastActive: Date? = nil, endReason: String? = nil, messageCount: Int = 0, toolCallCount: Int = 0,
        inputTokens: Int = 0, outputTokens: Int = 0, estimatedCostUSD: Double? = nil, workingDirectory: String? = nil,
        parentSessionID: String? = nil, archived: Bool = false, pinned: Bool = false, hidden: Bool = false,
        unread: Bool = false, isActive: Bool = false, displayName: String? = nil, chatType: String? = nil,
        lastActivityDescription: String? = nil, runtimeRevision: Int? = nil, runtimeGeneration: Int? = nil,
        instanceID: UUID? = nil
    ) {
        self.id = id
        self.source = source
        self.title = title
        self.preview = preview
        self.model = model
        self.profile = profile
        self.isDefaultProfile = isDefaultProfile
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.lastActive = lastActive
        self.endReason = endReason
        self.messageCount = messageCount
        self.toolCallCount = toolCallCount
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.estimatedCostUSD = estimatedCostUSD
        self.workingDirectory = workingDirectory
        self.parentSessionID = parentSessionID
        self.archived = archived
        self.pinned = pinned
        self.hidden = hidden
        self.unread = unread
        self.isActive = isActive
        self.displayName = displayName
        self.chatType = chatType
        self.lastActivityDescription = lastActivityDescription
        self.runtimeRevision = runtimeRevision
        self.runtimeGeneration = runtimeGeneration
        self.instanceID = instanceID
    }

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        guard let id = f.nonEmptyString("id") ?? f.nonEmptyString("session_id") else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "session row has no id"))
        }
        self.id = id
        source = f.nonEmptyString("source") ?? "unknown"
        title = f.nonEmptyString("title")
        preview = f.nonEmptyString("preview")
        model = f.nonEmptyString("model")
        profile = f.nonEmptyString("profile") ?? f.nonEmptyString("profile_name")
        isDefaultProfile = f.bool("is_default_profile") ?? true
        startedAt = f.date("started_at") ?? f.date("session_started")
        endedAt = f.date("ended_at")
        lastActive = f.date("last_active") ?? f.date("last_activity_at")
        endReason = f.nonEmptyString("end_reason")
        messageCount = f.int("message_count") ?? 0
        toolCallCount = f.int("tool_call_count") ?? 0
        inputTokens = f.int("input_tokens") ?? 0
        outputTokens = f.int("output_tokens") ?? 0
        estimatedCostUSD = f.double("estimated_cost_usd")
        workingDirectory = f.nonEmptyString("cwd")
        parentSessionID = f.nonEmptyString("parent_session_id")
        archived = f.bool("archived") ?? false
        pinned = f.bool("pinned") ?? false
        hidden = f.bool("hidden") ?? false
        unread = f.bool("unread") ?? false
        isActive = f.bool("is_active") ?? false
        displayName = f.nonEmptyString("display_name")
        chatType = f.nonEmptyString("chat_type")
        lastActivityDescription = f.nonEmptyString("last_activity_description")
        runtimeRevision = f.int("runtime_revision")
        runtimeGeneration = f.int("runtime_generation")
        instanceID = nil
    }

    /// This row, marked as coming from `instanceID`.
    public func from(instance instanceID: UUID?) -> SessionSummary {
        var row = self
        row.instanceID = instanceID
        return row
    }
}

extension Array where Element == SessionSummary {
    /// Appends the rows of the next page, skipping threads already in the list.
    ///
    /// The backend can repeat a row across a page boundary, so always add pages
    /// through this rather than `append(contentsOf:)`.
    public mutating func appendPage(_ rows: [SessionSummary]) {
        var seen = Set(map(\.id))
        append(contentsOf: rows.filter { seen.insert($0.id).inserted })
    }
}

/// One page of `GET /api/profiles/sessions`.
public struct SessionPage: Decodable, Sendable, Hashable {
    public var sessions: [SessionSummary]
    /// How many threads match the query across every profile.
    public var total: Int
    public var limit: Int
    public var offset: Int
    public var profileTotals: [String: Int]
    /// Per-profile read failures, in the backend's own words.
    public var errors: [JSONValue]

    public var hasMore: Bool { offset + sessions.count < total }
    public var nextOffset: Int { offset + sessions.count }

    public init(sessions: [SessionSummary] = [], total: Int = 0, limit: Int = 0, offset: Int = 0) {
        self.sessions = sessions
        self.total = total
        self.limit = limit
        self.offset = offset
        profileTotals = [:]
        errors = []
    }

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        sessions = f.array("sessions")
        total = f.int("total") ?? sessions.count
        limit = f.int("limit") ?? sessions.count
        offset = f.int("offset") ?? 0
        profileTotals = (f.json("profile_totals").objectValue ?? [:]).compactMapValues(\.intValue)
        errors = f.json("errors").arrayValue ?? []
    }
}

/// Filters for the thread list.
public struct SessionQuery: Sendable, Hashable {
    public enum Order: String, Sendable, Hashable { case recent, created }
    public enum Archived: String, Sendable, Hashable { case exclude, only, include }

    /// Page size; the backend caps it at 500.
    public var limit: Int
    public var offset: Int
    public var order: Order
    public var archived: Archived
    /// Hides empty threads when 1 or more.
    public var minMessages: Int
    /// A profile name, or nil for every profile.
    public var profile: String?
    /// Only this source.
    public var source: String?
    /// Only these sources.
    public var sources: [String]
    /// Everything except these sources (e.g. `["cron"]` to keep scheduled runs out of the main list).
    public var excludeSources: [String]

    public init(
        limit: Int = 50, offset: Int = 0, order: Order = .recent, archived: Archived = .exclude, minMessages: Int = 1,
        profile: String? = nil, source: String? = nil, sources: [String] = [], excludeSources: [String] = []
    ) {
        self.limit = limit
        self.offset = offset
        self.order = order
        self.archived = archived
        self.minMessages = minMessages
        self.profile = profile
        self.source = source
        self.sources = sources
        self.excludeSources = excludeSources
    }

    var queryItems: [String: String?] {
        [
            "limit": String(limit),
            "offset": String(offset),
            "order": order.rawValue,
            "archived": archived.rawValue,
            "min_messages": String(minMessages),
            "profile": profile ?? "all",
            "source": source,
            "sources": sources.isEmpty ? nil : sources.joined(separator: ","),
            "exclude_sources": excludeSources.isEmpty ? nil : excludeSources.joined(separator: ","),
        ]
    }
}

/// One hit of `GET /api/sessions/search`: a thread plus the matching snippet.
public struct SessionSearchHit: Decodable, Sendable, Hashable, Identifiable {
    public var id: String { session.id }
    public var session: SessionSummary
    /// The matching text, with the backend's own highlighting markers if any.
    public var snippet: String
    /// Whose message matched: `user`, `assistant` or `tool`.
    public var role: String?

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        session = try SessionSummary(from: decoder)
        snippet = f.string("snippet") ?? ""
        role = f.nonEmptyString("role")
    }
}

/// The edits `PATCH /api/sessions/{id}` accepts. Leave a field nil to keep it.
public struct SessionChanges: Sendable, Hashable {
    public var title: String?
    public var archived: Bool?
    public var pinned: Bool?
    public var hidden: Bool?
    /// true marks the thread unread, false marks it read now.
    public var unread: Bool?

    public init(title: String? = nil, archived: Bool? = nil, pinned: Bool? = nil, hidden: Bool? = nil, unread: Bool? = nil) {
        self.title = title
        self.archived = archived
        self.pinned = pinned
        self.hidden = hidden
        self.unread = unread
    }

    public var isEmpty: Bool { title == nil && archived == nil && pinned == nil && hidden == nil && unread == nil }

    var json: [String: JSONValue] {
        var body: [String: JSONValue] = [:]
        if let title { body["title"] = .string(title) }
        if let archived { body["archived"] = .bool(archived) }
        if let pinned { body["pinned"] = .bool(pinned) }
        if let hidden { body["hidden"] = .bool(hidden) }
        if let unread { body["unread"] = .bool(unread) }
        return body
    }
}

/// `GET /api/sessions/{id}/mutation-snapshot`: the counters an edit must echo.
struct MutationSnapshot: Decodable, Sendable {
    var exists: Bool
    var runtimeRevision: Int
    var runtimeGeneration: Int?

    init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        exists = f.bool("exists") ?? false
        runtimeRevision = f.int("runtime_revision") ?? 0
        runtimeGeneration = f.int("runtime_generation")
    }
}

// MARK: - Transcript rows

/// One stored message row from `GET /api/sessions/{id}/messages`.
public struct StoredMessage: Decodable, Sendable, Hashable, Identifiable {
    /// The row id in the owning profile's store.
    public var id: Int
    public var sessionID: String?
    /// `user`, `assistant`, `tool` or `system`.
    public var role: String
    /// The message text. Multi-part content is flattened to its text parts.
    public var content: String
    /// On a `tool` row: the call this row answers.
    public var toolCallID: String?
    /// On an `assistant` row: the calls it made.
    public var toolCalls: [StoredToolCall]
    public var toolName: String?
    public var timestamp: Date?
    public var finishReason: String?
    public var reasoning: String?
    /// The backend's display hint; `hidden` rows are not shown.
    public var displayKind: String?
    public var displayMetadata: JSONValue
    public var messageUID: String?
    /// True when this row was folded into a compression summary.
    public var compacted: Bool
    /// Human labels for the calls on this row, keyed by tool call id.
    public var toolCallLabels: [String: [ToolLabel]]

    public init(
        id: Int, sessionID: String? = nil, role: String, content: String = "", toolCallID: String? = nil,
        toolCalls: [StoredToolCall] = [], toolName: String? = nil, timestamp: Date? = nil, finishReason: String? = nil,
        reasoning: String? = nil, displayKind: String? = nil, displayMetadata: JSONValue = .null, messageUID: String? = nil,
        compacted: Bool = false, toolCallLabels: [String: [ToolLabel]] = [:]
    ) {
        self.id = id
        self.sessionID = sessionID
        self.role = role
        self.content = content
        self.toolCallID = toolCallID
        self.toolCalls = toolCalls
        self.toolName = toolName
        self.timestamp = timestamp
        self.finishReason = finishReason
        self.reasoning = reasoning
        self.displayKind = displayKind
        self.displayMetadata = displayMetadata
        self.messageUID = messageUID
        self.compacted = compacted
        self.toolCallLabels = toolCallLabels
    }

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        guard let id = f.int("id") ?? f.int("row_id") else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "message row has no id"))
        }
        self.id = id
        sessionID = f.nonEmptyString("session_id")
        role = f.nonEmptyString("role") ?? "assistant"
        content = Self.flatten(f.json("content"))
        toolCallID = f.nonEmptyString("tool_call_id")
        toolCalls = f.array("tool_calls")
        toolName = f.nonEmptyString("tool_name")
        timestamp = f.date("timestamp")
        finishReason = f.nonEmptyString("finish_reason")
        reasoning = f.nonEmptyString("reasoning") ?? f.nonEmptyString("reasoning_content")
        displayKind = f.nonEmptyString("display_kind")
        displayMetadata = f.json("display_metadata")
        messageUID = f.nonEmptyString("message_uid")
        compacted = f.bool("compacted") ?? false
        toolCallLabels = (f.json("tool_call_labels").objectValue ?? [:]).compactMapValues { value in
            let labels = (value.arrayValue ?? []).compactMap { try? $0.decode(ToolLabel.self) }
            return labels.isEmpty ? nil : labels
        }
    }

    /// Text of a `content` field that may be a string or a list of typed parts.
    static func flatten(_ content: JSONValue) -> String {
        switch content {
        case .string(let text): return text
        case .array(let parts):
            return parts.compactMap { part -> String? in
                if let text = part.stringValue { return text }
                if let text = part["text"].stringValue { return text }
                switch part["type"].stringValue {
                case "image", "image_url", "input_image": return "[image]"
                case "file", "input_file": return "[file]"
                default: return nil
                }
            }.joined(separator: "\n")
        case .object(let object): return object["text"]?.stringValue ?? ""
        default: return ""
        }
    }
}

/// One tool call recorded on an assistant row.
public struct StoredToolCall: Decodable, Sendable, Hashable, Identifiable {
    /// The id the matching `tool` row carries in `tool_call_id`.
    public var id: String
    public var name: String
    /// The arguments as the model wrote them: a JSON object in a string.
    public var arguments: String

    public init(id: String, name: String, arguments: String = "{}") {
        self.id = id
        self.name = name
        self.arguments = arguments
    }

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        let function = f.json("function")
        id = f.nonEmptyString("id") ?? f.nonEmptyString("call_id") ?? UUID().uuidString
        name = function["name"].stringValue ?? f.string("name") ?? "tool"
        switch function["arguments"] {
        case .string(let text): arguments = text
        case .null: arguments = f.string("arguments") ?? "{}"
        case let other: arguments = other.prettyPrinted()
        }
    }
}

/// What a tool call is, in words, as the backend describes it.
public struct ToolLabel: Decodable, Sendable, Hashable {
    /// `tool`, `mcp` or `connector`.
    public var kind: String
    public var app: String
    public var action: String
    public var emoji: String
    /// The line to show, e.g. "Searching files".
    public var text: String
    public var name: String
    public var preview: String

    public init(kind: String = "tool", app: String = "", action: String = "", emoji: String = "", text: String = "", name: String = "", preview: String = "") {
        self.kind = kind
        self.app = app
        self.action = action
        self.emoji = emoji
        self.text = text
        self.name = name
        self.preview = preview
    }

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        kind = f.string("kind") ?? "tool"
        app = f.string("app") ?? ""
        action = f.string("action") ?? ""
        emoji = f.string("emoji") ?? ""
        text = f.string("text") ?? ""
        name = f.string("name") ?? ""
        preview = f.string("preview") ?? ""
    }
}

/// One page of a thread's stored transcript. Rows are always oldest-first.
public struct MessagePage: Decodable, Sendable, Hashable {
    public var sessionID: String
    public var profile: String?
    public var messages: [StoredMessage]
    public var limit: Int
    /// With `order: .latest`, how many rows from the end this page skipped.
    public var offset: Int
    public var order: String
    public var returned: Int

    /// A full page means there may be more rows before it.
    public var mayHaveMore: Bool { limit > 0 && returned >= limit }

    public init(sessionID: String, profile: String? = nil, messages: [StoredMessage] = [], limit: Int = 0, offset: Int = 0, order: String = "latest") {
        self.sessionID = sessionID
        self.profile = profile
        self.messages = messages
        self.limit = limit
        self.offset = offset
        self.order = order
        returned = messages.count
    }

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        sessionID = f.string("session_id") ?? ""
        profile = f.nonEmptyString("profile")
        messages = f.array("messages")
        let pagination = f.json("pagination")
        limit = pagination["limit"].intValue ?? messages.count
        offset = pagination["offset"].intValue ?? 0
        order = pagination["order"].stringValue ?? "latest"
        returned = pagination["returned"].intValue ?? messages.count
    }
}

public enum MessageOrder: String, Sendable, Hashable {
    /// The last `limit` rows (after skipping `offset` from the end).
    case latest
    /// The first `limit` rows (after skipping `offset` from the start).
    case oldest
}
