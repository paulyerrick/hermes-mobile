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
