import Foundation

/// A Hermes profile: one "bot" with its own persona, model, skills and gateway.
public struct BotProfile: Decodable, Sendable, Hashable, Identifiable {
    public var id: String { name }
    /// The profile's name, which is also how every API call addresses it.
    public var name: String
    public var isDefault: Bool
    public var model: String?
    public var provider: String?
    public var skillCount: Int
    /// True while this profile's messaging gateway is up.
    public var gatewayRunning: Bool
    public var description: String?
    /// True when the description was written by Hermes rather than the user.
    public var descriptionIsAuto: Bool
    public var displayName: String?
    public var botTitle: String?
    public var hasEnv: Bool
    public var hasAlias: Bool
    public var path: String?
    /// Desktop-only presentation metadata (avatar hints, colors), untouched.
    public var uiMeta: JSONValue

    /// The name to show: the display name when set, else the profile name.
    public var title: String { displayName?.nonEmpty ?? name }

    public init(
        name: String, isDefault: Bool = false, model: String? = nil, provider: String? = nil, skillCount: Int = 0,
        gatewayRunning: Bool = false, description: String? = nil, descriptionIsAuto: Bool = false,
        displayName: String? = nil, botTitle: String? = nil, hasEnv: Bool = false, hasAlias: Bool = false,
        path: String? = nil, uiMeta: JSONValue = .null
    ) {
        self.name = name
        self.isDefault = isDefault
        self.model = model
        self.provider = provider
        self.skillCount = skillCount
        self.gatewayRunning = gatewayRunning
        self.description = description
        self.descriptionIsAuto = descriptionIsAuto
        self.displayName = displayName
        self.botTitle = botTitle
        self.hasEnv = hasEnv
        self.hasAlias = hasAlias
        self.path = path
        self.uiMeta = uiMeta
    }

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        guard let name = f.nonEmptyString("name") else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "profile has no name"))
        }
        self.name = name
        isDefault = f.bool("is_default") ?? false
        model = f.nonEmptyString("model")
        provider = f.nonEmptyString("provider")
        skillCount = f.int("skill_count") ?? 0
        gatewayRunning = f.bool("gateway_running") ?? false
        description = f.nonEmptyString("description")
        descriptionIsAuto = f.bool("description_auto") ?? false
        displayName = f.nonEmptyString("display_name")
        botTitle = f.nonEmptyString("bot_title")
        hasEnv = f.bool("has_env") ?? false
        hasAlias = f.bool("has_alias") ?? false
        path = f.nonEmptyString("path")
        uiMeta = f.json("ui_meta")
    }
}

/// `GET /api/profiles/active`.
public struct ActiveProfile: Decodable, Sendable, Hashable {
    /// The profile new chats default to.
    public var active: String
    /// The profile this backend process is serving.
    public var current: String

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        active = f.string("active") ?? ""
        current = f.string("current") ?? ""
    }
}

/// A profile's SOUL.md: the persona the bot speaks with.
public struct SoulDocument: Decodable, Sendable, Hashable {
    public var content: String
    /// False when the profile has no SOUL.md yet and `content` is the default.
    public var exists: Bool

    public init(content: String = "", exists: Bool = false) {
        self.content = content
        self.exists = exists
    }

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        content = f.string("content") ?? ""
        exists = f.bool("exists") ?? false
    }
}

// MARK: - Gateway lifecycle

/// What can be done to a profile's messaging gateway.
public enum GatewayAction: String, Sendable, Hashable, CaseIterable {
    case start, stop, restart

    /// The action-log name `GET /api/actions/{name}/status` reports under.
    public var actionName: String { "gateway-\(rawValue)" }
}

/// The receipt for a spawned background action.
public struct ActionReceipt: Decodable, Sendable, Hashable {
    public var ok: Bool
    public var pid: Int?
    /// Pass this to `actionStatus(name:)` to follow the action.
    public var name: String

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        ok = f.bool("ok") ?? true
        pid = f.int("pid")
        name = f.string("name") ?? ""
    }
}

/// `GET /api/actions/{name}/status`: progress of a spawned action.
public struct ActionStatus: Decodable, Sendable, Hashable {
    public var name: String
    public var running: Bool
    /// nil while running; 0 on success.
    public var exitCode: Int?
    public var pid: Int?
    /// The tail of the action's log.
    public var lines: [String]

    public var succeeded: Bool { !running && exitCode == 0 }
    public var failed: Bool { !running && exitCode != nil && exitCode != 0 }

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        name = f.string("name") ?? ""
        running = f.bool("running") ?? false
        exitCode = f.int("exit_code")
        pid = f.int("pid")
        lines = f.strings("lines")
    }
}

// MARK: - Messaging platforms

/// `GET /api/messaging/platforms`.
public struct MessagingPlatformList: Decodable, Sendable, Hashable {
    /// Changes whenever any platform's state changes; cheap to compare.
    public var signature: String?
    public var platforms: [MessagingPlatform]
    /// Platforms that could be installed from the catalog.
    public var available: [AvailablePlatform]

    /// The platforms that are set up or switched on, which is what a phone screen leads with.
    public var active: [MessagingPlatform] { platforms.filter { $0.enabled || $0.configured } }

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        signature = f.nonEmptyString("signature")
        platforms = f.array("platforms")
        available = f.array("available")
    }
}

/// One messaging channel (Telegram, Slack, iMessage, webhooks, …) on a profile.
public struct MessagingPlatform: Decodable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var description: String?
    public var docsURL: URL?
    /// Switched on in the profile's config.
    public var enabled: Bool
    /// Has the credentials it needs.
    public var configured: Bool
    public var gatewayRunning: Bool
    /// `connected`, `disabled`, `not_configured`, `pending_restart`, `startup_failed`,
    /// `gateway_stopped`, or a live state from the gateway.
    public var state: String
    public var errorCode: String?
    public var errorMessage: String?
    public var updatedAt: Date?
    public var homeChannel: HomeChannel?
    /// The settings this platform reads. Values are never included, only whether they are set.
    public var settings: [PlatformSetting]
    public var disabledByRelay: Bool

    public var isConnected: Bool { state == "connected" }
    public var hasProblem: Bool { errorMessage != nil || state == "startup_failed" }

    public init(
        id: String, name: String, description: String? = nil, docsURL: URL? = nil, enabled: Bool = false,
        configured: Bool = false, gatewayRunning: Bool = false, state: String = "disabled", errorCode: String? = nil,
        errorMessage: String? = nil, updatedAt: Date? = nil, homeChannel: HomeChannel? = nil,
        settings: [PlatformSetting] = [], disabledByRelay: Bool = false
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.docsURL = docsURL
        self.enabled = enabled
        self.configured = configured
        self.gatewayRunning = gatewayRunning
        self.state = state
        self.errorCode = errorCode
        self.errorMessage = errorMessage
        self.updatedAt = updatedAt
        self.homeChannel = homeChannel
        self.settings = settings
        self.disabledByRelay = disabledByRelay
    }

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        guard let id = f.nonEmptyString("id") else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "platform has no id"))
        }
        self.id = id
        name = f.nonEmptyString("name") ?? id
        description = f.nonEmptyString("description")
        docsURL = f.nonEmptyString("docs_url").flatMap(URL.init(string:))
        enabled = f.bool("enabled") ?? false
        configured = f.bool("configured") ?? false
        gatewayRunning = f.bool("gateway_running") ?? false
        state = f.nonEmptyString("state") ?? "unknown"
        errorCode = f.nonEmptyString("error_code")
        errorMessage = f.nonEmptyString("error_message")
        updatedAt = f.date("updated_at")
        homeChannel = f.value("home_channel")
        settings = f.array("env_vars")
        disabledByRelay = f.bool("disabled_by_relay") ?? false
    }
}

/// Where a platform delivers unprompted messages (cron results, notifications).
public struct HomeChannel: Decodable, Sendable, Hashable {
    public var platform: String?
    public var chatID: String?
    public var name: String?

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        platform = f.nonEmptyString("platform")
        chatID = f.nonEmptyString("chat_id")
        name = f.nonEmptyString("name")
    }
}

/// One setting a platform reads from the profile's environment.
///
/// The backend also sends the raw value of non-secret settings; this type
/// deliberately does not keep it.
public struct PlatformSetting: Decodable, Sendable, Hashable, Identifiable {
    public var id: String { key }
    public var key: String
    public var required: Bool
    public var isSet: Bool
    /// A masked rendering such as `sk-…abcd`, when the backend offers one.
    public var redactedValue: String?
    public var description: String?
    public var isSecret: Bool
    public var advanced: Bool

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        key = f.string("key") ?? ""
        required = f.bool("required") ?? false
        isSet = f.bool("is_set") ?? false
        redactedValue = f.nonEmptyString("redacted_value")
        description = f.nonEmptyString("description")
        isSecret = f.bool("is_password") ?? false
        advanced = f.bool("advanced") ?? false
    }
}

/// A platform that can be installed from the plugin catalog.
public struct AvailablePlatform: Decodable, Sendable, Hashable, Identifiable {
    public var id: String { name }
    public var name: String
    public var title: String?
    public var summary: String?
    public var badge: String?

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        name = f.string("name") ?? ""
        title = f.nonEmptyString("title")
        summary = f.nonEmptyString("summary")
        badge = f.nonEmptyString("badge")
    }
}

// MARK: - DM pairing

/// `GET /api/pairing`: who may message the bots, and who is asking to.
public struct PairingList: Decodable, Sendable, Hashable {
    public var pending: [PairingRequest]
    public var approved: [PairedUser]

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        pending = f.array("pending")
        approved = f.array("approved")
    }
}

/// Someone who messaged a bot and is waiting to be let in.
public struct PairingRequest: Decodable, Sendable, Hashable, Identifiable {
    public var id: String { "\(platform):\(requestID.isEmpty ? userID : requestID)" }
    public var platform: String
    /// Pass this to `approvePairing`. Empty on legacy entries, which need the user's code instead.
    public var requestID: String
    public var userID: String
    public var userName: String?
    public var ageMinutes: Int

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        platform = f.string("platform") ?? ""
        requestID = f.string("request_id") ?? ""
        userID = f.string("user_id") ?? ""
        userName = f.nonEmptyString("user_name")
        ageMinutes = f.int("age_minutes") ?? 0
    }
}

/// Someone approved to message the bots on one platform.
public struct PairedUser: Decodable, Sendable, Hashable, Identifiable {
    public var id: String { "\(platform):\(userID)" }
    public var platform: String
    public var userID: String
    public var userName: String?
    public var approvedAt: Date?

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        platform = f.string("platform") ?? ""
        userID = f.string("user_id") ?? ""
        userName = f.nonEmptyString("user_name")
        approvedAt = f.date("approved_at")
    }
}

// MARK: - Bot Mode roster (`profiles.list` over the live socket)

/// A session as the roster names it: a bot's Bot Chat, or its newest other conversation.
public struct BotSessionPreview: Decodable, Sendable, Hashable {
    /// The durable row: for a Bot Chat, the registry row titled "Bot Chat".
    public var id: String
    /// The compression-lineage tip the durable row maps to now, when it differs.
    public var resolvedID: String?
    public var title: String?
    /// The lineage root's title, reported by gateways that look the chat up by title.
    public var rootTitle: String?
    /// Up to 80 characters of the newest message, already flattened to one line.
    public var preview: String?
    public var source: String?
    public var startedAt: Date?
    public var lastActive: Date?
    public var messageCount: Int
    /// Rows a transcript read would actually show (older gateways omit it).
    public var liveMessageCount: Int?

    /// The session to open: the lineage tip, else the row itself.
    public var openID: String { resolvedID?.nonEmpty ?? id }

    /// True when this row is a bot's registry row: titled exactly "Bot Chat".
    public var isBotChat: Bool { BotChat.isRegistryRow(title: title, rootTitle: rootTitle) }

    public init(
        id: String, resolvedID: String? = nil, title: String? = nil, rootTitle: String? = nil, preview: String? = nil,
        source: String? = nil, startedAt: Date? = nil, lastActive: Date? = nil, messageCount: Int = 0, liveMessageCount: Int? = nil
    ) {
        self.id = id
        self.resolvedID = resolvedID
        self.title = title
        self.rootTitle = rootTitle
        self.preview = preview
        self.source = source
        self.startedAt = startedAt
        self.lastActive = lastActive
        self.messageCount = messageCount
        self.liveMessageCount = liveMessageCount
    }

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        guard let id = f.nonEmptyString("id") ?? f.int("id").map(String.init) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "session has no id"))
        }
        self.id = id
        resolvedID = f.nonEmptyString("resolved_id")
        title = f.nonEmptyString("title")
        rootTitle = f.nonEmptyString("root_title")
        preview = f.nonEmptyString("preview")
        source = f.nonEmptyString("source")
        startedAt = f.date("started_at")
        lastActive = f.date("last_active")
        messageCount = f.int("message_count") ?? 0
        liveMessageCount = f.int("live_message_count")
    }
}

/// The freshest background worker (a kanban or tool run) on a bot. Workers never
/// show in conversation lists; while one runs it stamps `last_active` at least
/// once a minute.
public struct BotWorkerSession: Decodable, Sendable, Hashable {
    public var id: String
    public var source: String?
    public var title: String?
    public var lastActive: Date?

    public init(id: String, source: String? = nil, title: String? = nil, lastActive: Date? = nil) {
        self.id = id
        self.source = source
        self.title = title
        self.lastActive = lastActive
    }

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        id = f.nonEmptyString("id") ?? ""
        source = f.nonEmptyString("source")
        title = f.nonEmptyString("title")
        lastActive = f.date("last_active")
    }
}

/// What the roster says about a bot's activity, the way Hermes Desktop reads it.
public struct BotActivity: Sendable, Hashable {
    /// A background worker heartbeated within `workerWindow`.
    public var isWorking: Bool
    /// A message landed in its chats within `activeWindow`.
    public var isActiveNow: Bool
    /// The last time the bot did anything: chatted, or ran a worker.
    public var lastActiveAt: Date?

    /// Workers heartbeat at least every 60 s; this bridges one missed beat.
    public static let workerWindow: TimeInterval = 150
    /// A bot whose last message is this recent counts as active now.
    public static let activeWindow: TimeInterval = 90

    public init(isWorking: Bool = false, isActiveNow: Bool = false, lastActiveAt: Date? = nil) {
        self.isWorking = isWorking
        self.isActiveNow = isActiveNow
        self.lastActiveAt = lastActiveAt
    }
}

/// One bot as `profiles.list` reports it on the live socket: what the REST
/// profile list has, plus its Bot Chat, its newest other conversation, its
/// freshest worker and the Bot Mode metadata Hermes Desktop keeps in `ui_meta`.
public struct BotRosterEntry: Decodable, Sendable, Hashable, Identifiable {
    public var id: String { name }
    public var name: String
    public var isDefault: Bool
    public var model: String?
    public var provider: String?
    public var description: String?
    public var displayName: String?
    public var skillCount: Int
    /// The profile has an avatar picture (`profiles.get_asset`).
    public var hasAvatar: Bool
    /// The profile's `ui_meta`; Bot Mode keeps its fields under `hermes-bots`.
    public var uiMeta: JSONValue
    /// Per-key write counters for `ui_meta`. Nil on gateways that predate them.
    public var uiMetaRevisions: JSONValue
    /// The bot's one permanent chat, found by title on the Mac. Nil when it has none (yet).
    public var canonicalChat: BotSessionPreview?
    /// The newest conversation that shows in the session list.
    public var lastSession: BotSessionPreview?
    public var workerSession: BotWorkerSession?

    /// Bot Mode's own fields: title, colour, shape and the like.
    public var botMeta: JSONValue { uiMeta[BotMeta.namespace] }
    public var botTitle: String? { botMeta["title"].stringValue?.nonEmpty }
    /// The colour Hermes Desktop paints the bot's face with, as `#RRGGBB`.
    public var botColor: String? { botMeta["color"].stringValue?.nonEmpty }
    /// The write counter of `ui_meta['hermes-bots']`: 0 before the first write,
    /// nil on gateways without the counters (they take no expected revision).
    public var botMetaRevision: Int? {
        guard case .object(let revisions) = uiMetaRevisions else { return nil }
        return revisions[BotMeta.namespace]?.intValue ?? 0
    }

    public init(
        name: String, isDefault: Bool = false, model: String? = nil, provider: String? = nil, description: String? = nil,
        displayName: String? = nil, skillCount: Int = 0, hasAvatar: Bool = false, uiMeta: JSONValue = .null,
        uiMetaRevisions: JSONValue = [:], canonicalChat: BotSessionPreview? = nil, lastSession: BotSessionPreview? = nil,
        workerSession: BotWorkerSession? = nil
    ) {
        self.name = name
        self.isDefault = isDefault
        self.model = model
        self.provider = provider
        self.description = description
        self.displayName = displayName
        self.skillCount = skillCount
        self.hasAvatar = hasAvatar
        self.uiMeta = uiMeta
        self.uiMetaRevisions = uiMetaRevisions
        self.canonicalChat = canonicalChat
        self.lastSession = lastSession
        self.workerSession = workerSession
    }

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        guard let name = f.nonEmptyString("name") else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "profile has no name"))
        }
        self.name = name
        isDefault = f.bool("is_default") ?? false
        model = f.nonEmptyString("model")
        provider = f.nonEmptyString("provider")
        description = f.nonEmptyString("description")
        displayName = f.nonEmptyString("display_name")
        skillCount = f.int("skill_count") ?? 0
        hasAvatar = f.bool("has_avatar") ?? false
        uiMeta = f.json("ui_meta")
        uiMetaRevisions = f.json("ui_meta_revisions")
        canonicalChat = f.value("canonical_session")
        lastSession = f.value("last_session")
        workerSession = f.value("worker_session")
    }

    /// The session whose activity best stands for the bot: the fresher of its
    /// Bot Chat and its newest visible conversation. (The Bot Chat is hidden
    /// from the session list, so `lastSession` alone would call a bot that was
    /// talked to a minute ago a week quiet.)
    public var activitySession: BotSessionPreview? {
        guard let chat = canonicalChat, let last = lastSession else { return canonicalChat ?? lastSession }
        return (chat.lastActive ?? .distantPast) >= (last.lastActive ?? .distantPast) ? chat : last
    }

    public func activity(now: Date = Date()) -> BotActivity {
        let worker = workerSession?.lastActive
        let chat = activitySession?.lastActive
        let latest = [worker, chat].compactMap { $0 }.max()
        return BotActivity(
            isWorking: worker.map { now.timeIntervalSince($0) < BotActivity.workerWindow } ?? false,
            isActiveNow: chat.map { now.timeIntervalSince($0) < BotActivity.activeWindow } ?? false,
            lastActiveAt: latest)
    }

    /// A REST-shaped profile for when only the socket answered. The socket list
    /// does not say whether the bot's service is running.
    public var profile: BotProfile {
        BotProfile(
            name: name, isDefault: isDefault, model: model, provider: provider, skillCount: skillCount, description: description,
            displayName: displayName, botTitle: botTitle, uiMeta: uiMeta)
    }
}

/// `profiles.list` on the socket.
public struct BotRoster: Decodable, Sendable, Hashable {
    public var profiles: [BotRosterEntry]
    /// True when Hermes adds the bot-to-bot messaging protocol to every session
    /// itself, so a persona written for a new bot must not repeat it.
    public var injectsMessagingProtocol: Bool

    public init(profiles: [BotRosterEntry], injectsMessagingProtocol: Bool = true) {
        self.profiles = profiles
        self.injectsMessagingProtocol = injectsMessagingProtocol
    }

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        profiles = f.array("profiles")
        injectsMessagingProtocol = f.bool("bot_mode_protocol") ?? false
    }

    public func entry(named name: String) -> BotRosterEntry? {
        profiles.first { $0.name == name }
    }
}

// MARK: - The Bot Chat

/// Each bot has one permanent conversation, its Bot Chat: an ordinary session
/// in the bot's profile, titled exactly "Bot Chat" and hidden from the session
/// list. Its only identity is that title (Hermes keeps titles unique), never a
/// stored session id. See Hermes Desktop's `canonical-chat.ts`.
public enum BotChat {
    /// The one title. (profile, "Bot Chat") is the chat's identity.
    public static let title = "Bot Chat"
    /// What a brand-new bot is asked first, so it introduces itself.
    public static let kickoff = "Hey, tell me about yourself!"
    /// Upper bound for a profile's session listing.
    public static let listLimit = 200

    /// True for the registry row. A lineage root's title wins where the gateway reports one.
    public static func isRegistryRow(title: String?, rootTitle: String?) -> Bool {
        let root = rootTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let plain = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return root == Self.title || (root.isEmpty && plain == Self.title)
    }

    /// The session a title conflict names as already holding the title:
    /// "Title 'Bot Chat' is already in use by session 20261130_ab12".
    public static func titleHolder(in message: String) -> String? {
        guard let match = message.firstMatch(of: /(?i)already in use by session\s+([^\s'".,;]+)/) else { return nil }
        return String(match.output.1)
    }
}

/// The Bot Chat a bot opens to.
public struct BotChatHandle: Sendable, Hashable {
    /// The durable registry row, titled "Bot Chat".
    public var registryID: String
    /// The session to show: the registry row's compression-lineage tip.
    public var openID: String
    /// The roster or listing row it was found by, when there was one.
    public var preview: BotSessionPreview?
    /// True when this call made the chat.
    public var wasCreated: Bool
    /// True when the caller should send `BotChat.kickoff` into the new chat
    /// (a bot that was just created introduces itself).
    public var needsKickoff: Bool

    public init(registryID: String, openID: String, preview: BotSessionPreview? = nil, wasCreated: Bool = false, needsKickoff: Bool = false) {
        self.registryID = registryID
        self.openID = openID
        self.preview = preview
        self.wasCreated = wasCreated
        self.needsKickoff = needsKickoff
    }

    init(found row: BotSessionPreview) {
        self.init(registryID: row.id, openID: row.openID, preview: row)
    }
}

public enum BotChatError: LocalizedError, Sendable, Hashable {
    /// A lookup failed or could not prove the chat is missing, so none was made.
    case couldNotConfirm(bot: String, detail: String?)
    /// Hermes made the chat but did not say which session it is.
    case noSessionID(bot: String)

    public var errorDescription: String? {
        switch self {
        case .couldNotConfirm(let bot, let detail):
            "Couldn’t check whether \(bot) already has a Bot Chat, so a new one wasn’t started. Try again in a moment."
                + (detail.map { " (\($0))" } ?? "")
        case .noSessionID(let bot):
            "Hermes started \(bot)’s Bot Chat but didn’t say where it is. Try again to open it."
        }
    }
}

/// Finds a bot's Bot Chat on the Mac, and makes it when it is certainly missing.
///
/// The rule that matters: a lookup that fails is never read as "there is no Bot
/// Chat". Making one then would fork the bot's permanent conversation in two.
public enum BotChatRegistry {
    public enum Lookup: Sendable, Hashable {
        case found(BotSessionPreview)
        /// None was found. `proven` is false when the listing could not have
        /// shown it (a gateway that ignores the exact-title lookup), so only a
        /// title write that succeeds may prove the title free.
        case absent(proven: Bool)
    }

    /// Looks the Bot Chat up: the roster's `canonical_session` first, then the
    /// profile's exact-title listing. Throws `BotChatError.couldNotConfirm`
    /// when the answer is not certain.
    public static func lookup(profile: String, transport: any GatewayTransport) async throws -> Lookup {
        var rosterFailed = false
        do {
            let roster = try await transport.call("profiles.list", ["include_sessions": true], timeout: 30).decode(BotRoster.self)
            if let chat = roster.entry(named: profile)?.canonicalChat, chat.isBotChat || chat.title == nil {
                return .found(chat)
            }
        } catch {
            rosterFailed = true
        }

        let rows: [BotSessionPreview]
        do {
            let result = try await transport.call(
                "session.list",
                [
                    "profile": .string(profile), "title": .string(BotChat.title), "include_hidden": true,
                    "limit": .number(Double(BotChat.listLimit)),
                ],
                timeout: 30)
            rows = (result["sessions"].arrayValue ?? []).compactMap { try? $0.decode(BotSessionPreview.self) }
        } catch {
            throw BotChatError.couldNotConfirm(bot: profile, detail: message(of: error))
        }
        if let match = rows.first(where: \.isBotChat) { return .found(match) }
        // One of the two lookups failed: its answer might have named the chat.
        if rosterFailed { throw BotChatError.couldNotConfirm(bot: profile, detail: nil) }
        // An exact-title answer holds only the Bot Chat; other rows mean the
        // gateway ignored the title and sent a recency window instead.
        return .absent(proven: rows.isEmpty)
    }

    /// Opens the bot's Bot Chat, making it only when a lookup has succeeded and
    /// found none.
    ///
    /// Making it the way Hermes Desktop does: `session.create` titled "Bot Chat",
    /// born hidden and following the profile's current model; then
    /// `session.title` at once, which writes the row and claims the title before
    /// anything else can. If the title turns out to be taken, the chat that holds
    /// it is opened instead. Gateways that cannot title a session that early get
    /// the introduction prompt right away, which is what keeps their new chat.
    ///
    /// - Parameter kickoff: true only for a bot that was just created, which then
    ///   introduces itself (the caller sends `BotChat.kickoff`; see `needsKickoff`).
    public static func open(profile: String, kickoff: Bool = false, transport: any GatewayTransport) async throws -> BotChatHandle {
        let proven: Bool
        switch try await lookup(profile: profile, transport: transport) {
        case .found(let row): return BotChatHandle(found: row)
        case .absent(let isProven): proven = isProven
        }

        let created = try await transport.call(
            "session.create",
            ["profile": .string(profile), "title": .string(BotChat.title), "hidden": true, "follow_profile_config": true],
            timeout: 60)
        let runtime = created["session_id"].stringValue?.nonEmpty
        let stored = created["stored_session_id"].stringValue?.nonEmpty

        var titled = false
        var conflict: String?
        if let runtime {
            do {
                let answer = try await transport.call(
                    "session.title", ["session_id": .string(runtime), "title": .string(BotChat.title)], timeout: 30)
                let title = answer["title"].stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if answer["pending"].boolValue != true {
                    if title == BotChat.title {
                        titled = true
                    } else if !title.isEmpty {
                        // The row kept another title: the write was dropped, so
                        // the title is taken. Open whoever holds it.
                        conflict = ""
                    }
                }
            } catch {
                let text = message(of: error)
                // Otherwise an older gateway: it titles the chat with its first prompt instead.
                if text.range(of: "already in use", options: .caseInsensitive) != nil { conflict = text }
            }
        }
        if let conflict { return try await adopt(profile: profile, conflict: conflict, transport: transport) }

        // Without a proven absence, only the title write could have shown the
        // title is free. It did not, so a new chat might sit beside the real one.
        if !titled, !proven { throw BotChatError.couldNotConfirm(bot: profile, detail: nil) }

        if !titled, let runtime {
            // Older gateways drop a chat that never got a message: the
            // introduction is what keeps it.
            _ = try? await transport.call("prompt.submit", ["session_id": .string(runtime), "text": .string(BotChat.kickoff)], timeout: 60)
        }
        let needsKickoff = kickoff && titled

        if let stored {
            return BotChatHandle(registryID: stored, openID: stored, wasCreated: true, needsKickoff: needsKickoff)
        }
        // No stored id in the answer: the row just titled is the registry entry, so find it by name.
        guard case .found(let row) = try await lookup(profile: profile, transport: transport) else {
            throw BotChatError.noSessionID(bot: profile)
        }
        var handle = BotChatHandle(found: row)
        handle.wasCreated = true
        handle.needsKickoff = needsKickoff
        return handle
    }

    /// Opens the chat that beat this one to the title: by lookup, else the
    /// session the refusal named, if that is a live Bot Chat.
    private static func adopt(profile: String, conflict: String, transport: any GatewayTransport) async throws -> BotChatHandle {
        if case .found(let row) = try await lookup(profile: profile, transport: transport) {
            return BotChatHandle(found: row)
        }
        if let holder = BotChat.titleHolder(in: conflict) {
            let info: JSONValue
            do {
                info = try await transport.call("session.info", ["session_id": .string(holder)], timeout: 30)
            } catch {
                throw BotChatError.couldNotConfirm(bot: profile, detail: message(of: error))
            }
            let title = info["title"].stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
            if info["archived"].boolValue != true, title == BotChat.title {
                return BotChatHandle(registryID: holder, openID: holder)
            }
        }
        throw BotChatError.couldNotConfirm(bot: profile, detail: nil)
    }

    static func message(of error: any Error) -> String {
        switch error {
        case HermesError.rpc(_, let message): message
        case let error as HermesError: error.errorDescription ?? ""
        default: error.localizedDescription
        }
    }
}

/// What a message typed into a Bot Chat asks for. The Bot Chat never resets:
/// `/new` (and `/reset`) would start a scratch session in its place, so it
/// compacts the conversation instead, as Hermes Desktop does.
public enum BotChatCommand: Sendable, Hashable {
    /// An ordinary message.
    case message
    /// Compact the conversation. `rerouted` is true when the owner typed `/new`
    /// or `/reset` and should be told why it compacted instead.
    case compact(focus: String?, rerouted: Bool)

    public static func interpret(_ text: String) -> BotChatCommand {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.wholeMatch(of: /\/(new|reset)/) != nil {
            return .compact(focus: nil, rerouted: true)
        }
        if let match = trimmed.wholeMatch(of: /\/(?:compact|compress)(?:\s+([\s\S]*))?/) {
            let focus = match.output.1.map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            return .compact(focus: focus?.nonEmpty, rerouted: false)
        }
        return .message
    }
}

// MARK: - Routines

/// A bot's scheduled jobs. Hermes Desktop names a bot's routines
/// "[bot:<name>] <title>"; jobs also live in the store of the profile they run in.
public enum BotRoutines {
    /// The bot a job is tagged for, lowercased.
    public static func tag(of job: CronJob) -> String? {
        guard let match = job.name.firstMatch(of: /^\[bot:([a-zA-Z0-9][a-zA-Z0-9_-]*)\]\s*/) else { return nil }
        return String(match.output.1).lowercased()
    }

    /// The job's name without its bot tag.
    public static func title(of job: CronJob) -> String {
        let stripped = job.name.replacing(/^\[bot:[a-zA-Z0-9][a-zA-Z0-9_-]*\]\s*/, with: "")
        return stripped.nonEmpty ?? (tag(of: job) == nil ? job.displayName : "Untitled routine")
    }

    /// True when `job` is one of `bot`'s: it runs in the bot's profile, or it is
    /// tagged for the bot. An untagged job with no profile belongs to the default bot.
    public static func belongs(_ job: CronJob, to bot: String) -> Bool {
        let bot = bot.lowercased()
        if tag(of: job) == bot { return true }
        return (job.profile?.lowercased() ?? "default") == bot
    }

    /// `bot`'s jobs: the ones that will run soonest first, paused ones last.
    public static func jobs(for bot: String, in all: [CronJob]) -> [CronJob] {
        all.filter { belongs($0, to: bot) }.sorted { lhs, rhs in
            if lhs.isPaused != rhs.isPaused { return !lhs.isPaused }
            switch (lhs.nextRunAt, rhs.nextRunAt) {
            case (let l?, let r?): return l < r
            case (.some, nil): return true
            case (nil, .some): return false
            case (nil, nil): return title(of: lhs).localizedCaseInsensitiveCompare(title(of: rhs)) == .orderedAscending
            }
        }
    }
}

// MARK: - Creating and editing bots

/// Turning what the owner types as a bot's name into the profile name Hermes accepts.
public enum BotProfileName {
    /// Mirrors Hermes Desktop's `slugifyProfileName`: accented letters fold to
    /// their base letter, any other letter or digit becomes a `u<hex>` token,
    /// everything else a hyphen, cut to 64 characters at a token boundary.
    public static func slug(from name: String) -> String {
        var folded = ""
        for scalar in name.precomposedStringWithCanonicalMapping.unicodeScalars {
            guard isLetterOrNumber(scalar) else {
                folded.unicodeScalars.append(scalar)
                continue
            }
            let base = String(scalar).decomposedStringWithCompatibilityMapping.unicodeScalars
                .filter { !isMark($0) }
            let ascii = !base.isEmpty && base.allSatisfy { $0.isASCII && ($0.properties.isAlphabetic || ("0"..."9").contains($0)) }
            if ascii {
                folded.unicodeScalars.append(contentsOf: base)
            } else {
                folded += "-u\(String(scalar.value, radix: 16))-"
            }
        }
        let slug = folded
            .replacing(/-+/, with: "-")
            .lowercased()
            .replacing(/[^a-z0-9_-]+/, with: "-")
            .replacing(/^-+|-+$/, with: "")
        guard slug.count > 64 else { return slug }
        let characters = Array(slug)
        let cut = String(characters[0..<64])
        let boundary = characters[64] == "-" ? 64 : (cut.lastIndex(of: "-").map { cut.distance(from: cut.startIndex, to: $0) } ?? 0)
        let kept = boundary > 0 ? String(characters[0..<boundary]) : cut
        return kept.replacing(/-+$/, with: "")
    }

    /// The profile-name grammar: `^[a-z0-9][a-z0-9_-]{0,63}$`.
    public static func isValid(_ slug: String) -> Bool {
        slug.wholeMatch(of: /[a-z0-9][a-z0-9_-]{0,63}/) != nil
    }

    /// How Hermes Desktop names a bot that has no title: "default" is Hermes,
    /// anything else its name with words capitalised.
    public static func displayName(name: String, title: String?) -> String {
        if let title = title?.nonEmpty { return title.trimmingCharacters(in: .whitespacesAndNewlines) }
        if name.trimmingCharacters(in: .whitespaces).lowercased() == "default" { return "Hermes" }
        return name.replacing(/[-_]+/, with: " ").trimmingCharacters(in: .whitespaces)
            .split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    private static func isLetterOrNumber(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
             .decimalNumber, .letterNumber, .otherNumber:
            true
        default:
            false
        }
    }

    private static func isMark(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .spacingMark, .enclosingMark: true
        default: false
        }
    }
}

/// A new bot, as the create form fills it in.
public struct BotDraft: Sendable, Hashable {
    /// What the owner typed as the name; `slug` is the profile name made from it.
    public var name: String
    public var title: String
    public var description: String
    /// A bot to copy the setup of (model, keys, skills), or nil for a fresh one.
    public var cloneFrom: String?

    public init(name: String = "", title: String = "", description: String = "", cloneFrom: String? = "default") {
        self.name = name
        self.title = title
        self.description = description
        self.cloneFrom = cloneFrom
    }

    public var slug: String { BotProfileName.slug(from: name) }

    /// The title to keep: the one typed, else a name that could not be the profile name as it is.
    public var effectiveTitle: String? {
        if let title = title.nonEmpty { return title.trimmingCharacters(in: .whitespacesAndNewlines) }
        let entered = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return entered.unicodeScalars.contains { !(0x20...0x7E).contains($0.value) } ? entered : nil
    }

    /// The profile description, the way Hermes Desktop writes it: "<title> — <what it is for>".
    public var profileDescription: String {
        [effectiveTitle, description.nonEmpty?.trimmingCharacters(in: .whitespacesAndNewlines)]
            .compactMap { $0 }.joined(separator: " — ")
    }

    /// The persona a new bot starts with: who it is and what it is for.
    public var soul: String {
        let shown = BotProfileName.displayName(name: slug, title: effectiveTitle)
        var lines = ["# \(shown)", ""]
        if let title = effectiveTitle { lines.append("**Role:** \(title)") }
        if let mission = description.nonEmpty?.trimmingCharacters(in: .whitespacesAndNewlines) { lines.append("**Mission:** \(mission)") }
        lines += [
            "",
            "You are \(shown), a persistent named agent (profile `\(slug)`) on this machine.",
            "You keep your own memory, skills, and conversation history across sessions.",
        ]
        return lines.joined(separator: "\n")
    }

    /// `profiles.create`.
    public var createParams: JSONValue {
        var params: [String: JSONValue] = [
            "name": .string(slug), "description": .string(profileDescription), "no_skills": false, "share_auth": true,
            "soul": .string(soul),
        ]
        if let cloneFrom = cloneFrom?.nonEmpty { params["clone_from"] = .string(cloneFrom) }
        return .object(params)
    }
}

/// Bot Mode's fields in a profile's `ui_meta` (title, colour, shape), written
/// with the same per-key revision check Hermes Desktop uses.
public enum BotMeta {
    public static let namespace = "hermes-bots"

    /// `profiles.configure` params that merge `changes` into the bot's
    /// `ui_meta['hermes-bots']`. A null change removes the field. The legacy
    /// `chat` pointer is dropped: the Bot Chat is found by title, never by id.
    public static func configureParams(profile: String, current: JSONValue, revision: Int?, changes: [String: JSONValue]) -> JSONValue {
        var merged = current.objectValue ?? [:]
        merged["chat"] = nil
        for (key, value) in changes {
            if value.isNull { merged[key] = nil } else { merged[key] = value }
        }
        var params: [String: JSONValue] = ["name": .string(profile), "ui_meta": [namespace: .object(merged)]]
        if let revision { params["ui_meta_expected_revisions"] = [namespace: .number(Double(revision))] }
        return .object(params)
    }

    /// Reads the bot's current fields and revision, writes the merge, and
    /// tries again (up to `attempts` times) when someone else wrote in between.
    /// Returns true when Hermes says it applied.
    public static func write(profile: String, changes: [String: JSONValue], transport: any GatewayTransport, attempts: Int = 3) async throws -> Bool {
        for _ in 0..<max(attempts, 1) {
            let roster = try await transport.call("profiles.list", ["include_sessions": false], timeout: 30).decode(BotRoster.self)
            guard let entry = roster.entry(named: profile) else { throw HermesError.rpc(code: 4064, message: "profile '\(profile)' not found") }
            let params = configureParams(profile: profile, current: entry.botMeta, revision: entry.botMetaRevision, changes: changes)
            let result = BotConfigureResult(try await transport.call("profiles.configure", params, timeout: 30))
            if !result.hasMetaConflict { return result.applied["ui_meta"] ?? false }
        }
        return false
    }
}

/// `profiles.describe`: how a bot is set up, for its editor.
public struct BotDescription: Decodable, Sendable, Hashable {
    public var name: String
    public var description: String?
    public var provider: String?
    public var model: String?
    public var skills: [BotSkillSwitch]
    public var toolsets: [BotToolsetSwitch]
    /// True when the bot has its own tool list rather than the platform's default.
    public var toolsetsPinned: Bool

    public init(
        name: String, description: String? = nil, provider: String? = nil, model: String? = nil, skills: [BotSkillSwitch] = [],
        toolsets: [BotToolsetSwitch] = [], toolsetsPinned: Bool = false
    ) {
        self.name = name
        self.description = description
        self.provider = provider
        self.model = model
        self.skills = skills
        self.toolsets = toolsets
        self.toolsetsPinned = toolsetsPinned
    }

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        name = f.string("name") ?? ""
        description = f.nonEmptyString("description")
        let model = f.json("model")
        provider = model["provider"].stringValue?.nonEmpty
        self.model = model["default"].stringValue?.nonEmpty
        skills = f.array("skills")
        toolsets = f.array("toolsets")
        toolsetsPinned = f.bool("toolsets_pinned") ?? false
    }
}

public struct BotSkillSwitch: Decodable, Sendable, Hashable, Identifiable {
    public var id: String { name }
    public var name: String
    public var enabled: Bool

    public init(name: String, enabled: Bool) {
        self.name = name
        self.enabled = enabled
    }

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        name = f.string("name") ?? ""
        enabled = f.bool("enabled") ?? true
    }
}

public struct BotToolsetSwitch: Decodable, Sendable, Hashable, Identifiable {
    public var id: String { name }
    public var name: String
    public var label: String?
    public var description: String?
    public var toolCount: Int
    public var enabled: Bool

    public init(name: String, label: String? = nil, description: String? = nil, toolCount: Int = 0, enabled: Bool) {
        self.name = name
        self.label = label
        self.description = description
        self.toolCount = toolCount
        self.enabled = enabled
    }

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        name = f.string("name") ?? ""
        label = f.nonEmptyString("label")
        description = f.nonEmptyString("description")
        toolCount = f.int("tool_count") ?? 0
        enabled = f.bool("enabled") ?? false
    }
}

/// The sections of a bot's setup to change in one `profiles.configure`. A nil
/// section is left alone.
public struct BotConfiguration: Sendable, Hashable {
    public var description: String?
    /// The model to pin, with its provider. Both or neither.
    public var model: (provider: String, model: String)? {
        get { modelPin.map { ($0.provider, $0.model) } }
        set { modelPin = newValue.map { ModelPin(provider: $0.provider, model: $0.model) } }
    }
    /// Every skill to switch off; the rest are on.
    public var disabledSkills: [String]?
    /// The tool sets to pin. Empty clears the pin, so the platform default applies.
    public var enabledToolsets: [String]?
    /// Set after the owner has confirmed a model Hermes warned about.
    public var confirmsExpensiveModel = false

    struct ModelPin: Sendable, Hashable {
        var provider: String
        var model: String
    }

    private var modelPin: ModelPin?

    public init() {}

    public var isEmpty: Bool { description == nil && modelPin == nil && disabledSkills == nil && enabledToolsets == nil }

    /// The tool sets to send for `toolsets`: none when every one (or none) is on, else the ones that are.
    public static func toolsetPin(_ toolsets: [BotToolsetSwitch]) -> [String] {
        let on = toolsets.filter(\.enabled)
        return on.count == toolsets.count || on.isEmpty ? [] : on.map(\.name)
    }

    public func params(profile: String) -> JSONValue {
        var params: [String: JSONValue] = ["name": .string(profile)]
        if let description { params["description"] = .string(description) }
        if let modelPin {
            params["model"] = .string(modelPin.model)
            params["provider"] = .string(modelPin.provider)
            if confirmsExpensiveModel { params["confirm_expensive_model"] = true }
        }
        if let disabledSkills { params["disabled_skills"] = .array(disabledSkills.map(JSONValue.string)) }
        if let enabledToolsets { params["enabled_toolsets"] = .array(enabledToolsets.map(JSONValue.string)) }
        return .object(params)
    }
}

/// What `profiles.configure` answered: which sections applied, and whether the
/// chosen model needs the owner's confirmation first (nothing about the model
/// was written then).
public struct BotConfigureResult: Sendable, Hashable {
    public var applied: [String: Bool]
    public var hasMetaConflict: Bool
    public var confirmRequired: Bool
    public var confirmMessage: String?

    public init(applied: [String: Bool] = [:], hasMetaConflict: Bool = false, confirmRequired: Bool = false, confirmMessage: String? = nil) {
        self.applied = applied
        self.hasMetaConflict = hasMetaConflict
        self.confirmRequired = confirmRequired
        self.confirmMessage = confirmMessage
    }

    public init(_ result: JSONValue) {
        var applied: [String: Bool] = [:]
        for (key, value) in result["applied"].objectValue ?? [:] {
            if let flag = value.boolValue, case .bool = value { applied[key] = flag }
        }
        self.applied = applied
        hasMetaConflict = !(result["applied"]["ui_meta_conflicts"].objectValue ?? [:]).isEmpty
        confirmRequired = result["confirm_required"].boolValue ?? false
        confirmMessage = result["confirm_message"].stringValue?.nonEmpty
    }

    /// The sections Hermes said it could not write.
    public var failedSections: [String] { applied.filter { !$0.value }.map(\.key).sorted() }
}

/// `model.options`: the providers and models this Mac can run, as Hermes
/// Desktop's model picker lists them.
public struct BotModelCatalog: Decodable, Sendable, Hashable {
    public var providers: [BotModelProvider]
    public var currentModel: String?
    public var currentProvider: String?

    public init(providers: [BotModelProvider], currentModel: String? = nil, currentProvider: String? = nil) {
        self.providers = providers
        self.currentModel = currentModel
        self.currentProvider = currentProvider
    }

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        providers = f.array("providers", of: BotModelProvider.self).filter { !$0.slug.isEmpty }
        currentModel = f.nonEmptyString("model")
        currentProvider = f.nonEmptyString("provider")
    }

    /// Providers that are set up, then the rest.
    public var usableFirst: [BotModelProvider] {
        providers.filter(\.isSetUp) + providers.filter { !$0.isSetUp }
    }
}

public struct BotModelProvider: Decodable, Sendable, Hashable, Identifiable {
    public var id: String { slug }
    public var slug: String
    public var name: String
    public var models: [String]
    /// False when the provider has no credentials yet; its models cannot run.
    public var isSetUp: Bool
    /// Why its models are locked, when Hermes says.
    public var warning: String?

    public init(slug: String, name: String? = nil, models: [String], isSetUp: Bool = true, warning: String? = nil) {
        self.slug = slug
        self.name = name ?? slug
        self.models = models
        self.isSetUp = isSetUp
        self.warning = warning
    }

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        slug = f.string("slug") ?? ""
        name = f.nonEmptyString("name") ?? slug
        // Bare slugs on current gateways, objects on older ones.
        models = (f.json("models").arrayValue ?? []).compactMap { $0.stringValue?.nonEmpty ?? $0["id"].stringValue?.nonEmpty ?? $0["name"].stringValue?.nonEmpty }
        isSetUp = f.bool("authenticated") ?? true
        warning = f.nonEmptyString("warning")
    }
}

/// `profiles.create`'s answer.
public struct BotCreateResult: Sendable, Hashable {
    public var name: String
    /// Things that went less than perfectly (a key that could not be copied, say).
    public var warnings: [String]

    public init(name: String, warnings: [String] = []) {
        self.name = name
        self.warnings = warnings
    }

    public init(_ result: JSONValue, fallbackName: String) {
        name = result["name"].stringValue?.nonEmpty ?? fallbackName
        warnings = (result["warnings"].arrayValue ?? []).compactMap { $0.stringValue?.nonEmpty }
    }
}

/// Reads a `data:` URL (as `profiles.get_asset` returns pictures) into its bytes.
public enum BotAsset {
    public static func bytes(fromDataURL text: String) -> Data? {
        guard text.hasPrefix("data:"), let comma = text.firstIndex(of: ",") else { return Data(base64Encoded: text) }
        let header = text[..<comma]
        guard header.hasSuffix(";base64") else { return nil }
        return Data(base64Encoded: String(text[text.index(after: comma)...]))
    }
}
