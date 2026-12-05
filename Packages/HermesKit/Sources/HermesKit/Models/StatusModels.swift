import Foundation

/// `GET /api/health`: the unauthenticated liveness probe.
public struct Health: Decodable, Sendable, Hashable {
    public var ok: Bool
    public var version: String
    public var displayVersion: String
    public var commit: String
    /// True when the backend is bound beyond loopback and gates every request.
    public var authRequired: Bool

    public init(ok: Bool = true, version: String = "", displayVersion: String = "", commit: String = "", authRequired: Bool = false) {
        self.ok = ok
        self.version = version
        self.displayVersion = displayVersion
        self.commit = commit
        self.authRequired = authRequired
    }

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        ok = f.bool("ok") ?? false
        version = f.string("version") ?? ""
        displayVersion = f.string("displayVersion") ?? f.string("version") ?? ""
        commit = f.string("commit") ?? ""
        authRequired = f.bool("auth_required") ?? false
    }
}

/// `GET /api/status`: the one-screen picture of the whole install.
public struct SystemStatus: Decodable, Sendable, Hashable {
    public var version: String
    public var releaseDate: String?
    public var canUpdateHermes: Bool
    public var gatewayRunning: Bool
    /// `running`, `stopped`, `starting`, … as the gateway reports it.
    public var gatewayState: String?
    /// Live state of each messaging platform the gateway runs, sorted by id.
    public var platforms: [PlatformRuntimeState]
    public var gatewayExitReason: String?
    public var gatewayUpdatedAt: Date?
    public var gatewayBusy: Bool
    public var gatewayDrainable: Bool
    public var gatewayPID: Int?
    /// `single` or `multiplex`.
    public var gatewayMode: String?
    public var activeAgents: Int
    public var activeSessions: Int
    public var authRequired: Bool
    public var installID: String?
    /// Health roll-up per component (gateway, dashboard, storage, platforms), sorted by name.
    public var components: [StatusComponent]
    /// `ok` or `degraded`.
    public var overall: String?
    public var memory: MemoryPressure?
    public var disk: DiskPressure?
    public var profiles: [String]
    public var parkedProfiles: [String]
    public var hermesHome: String?

    /// True when the backend says everything is fine.
    public var isHealthy: Bool { (overall ?? "ok") == "ok" }

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        version = f.string("version") ?? ""
        releaseDate = f.nonEmptyString("release_date")
        canUpdateHermes = f.bool("can_update_hermes") ?? false
        gatewayRunning = f.bool("gateway_running") ?? false
        gatewayState = f.nonEmptyString("gateway_state")
        platforms = (f.json("gateway_platforms").objectValue ?? [:])
            .map { PlatformRuntimeState(id: $0.key, json: $0.value) }
            .sorted { $0.id < $1.id }
        gatewayExitReason = f.nonEmptyString("gateway_exit_reason")
        gatewayUpdatedAt = f.date("gateway_updated_at")
        gatewayBusy = f.bool("gateway_busy") ?? false
        gatewayDrainable = f.bool("gateway_drainable") ?? false
        gatewayPID = f.int("gateway_pid")
        gatewayMode = f.nonEmptyString("gateway_mode")
        activeAgents = f.int("active_agents") ?? 0
        activeSessions = f.int("active_sessions") ?? 0
        authRequired = f.bool("auth_required") ?? false
        installID = f.nonEmptyString("install_id")
        components = (f.json("components").objectValue ?? [:])
            .map { StatusComponent(name: $0.key, json: $0.value) }
            .sorted { $0.name < $1.name }
        overall = f.nonEmptyString("overall")
        memory = f.value("memory")
        disk = f.value("disk")
        profiles = f.strings("profiles")
        parkedProfiles = f.strings("parked_profiles")
        hermesHome = f.nonEmptyString("hermes_home")
    }
}

/// One messaging platform's live connection state, from `/api/status`.
public struct PlatformRuntimeState: Sendable, Hashable, Identifiable {
    /// The platform id: `telegram`, `slack`, `webhook`, …
    public var id: String
    /// `connected`, `connecting`, `disconnected`, `error`, …
    public var state: String
    public var errorCode: String?
    public var errorMessage: String?
    public var updatedAt: Date?
    public var needsAttention: Bool

    public var isConnected: Bool { state == "connected" }

    public init(id: String, state: String, errorCode: String? = nil, errorMessage: String? = nil, updatedAt: Date? = nil, needsAttention: Bool = false) {
        self.id = id
        self.state = state
        self.errorCode = errorCode
        self.errorMessage = errorMessage
        self.updatedAt = updatedAt
        self.needsAttention = needsAttention
    }

    init(id: String, json: JSONValue) {
        self.id = id
        state = json["state"].stringValue ?? "unknown"
        errorCode = json["error_code"].stringValue?.nonEmpty
        errorMessage = json["error_message"].stringValue?.nonEmpty
        updatedAt = HermesDate.parse(json["updated_at"])
        needsAttention = json["needs_attention"].boolValue ?? false
    }
}

/// One row of the health roll-up in `/api/status`.
public struct StatusComponent: Sendable, Hashable, Identifiable {
    public var id: String { name }
    public var name: String
    /// `ok`, `degraded`, `down`, …
    public var status: String
    public var state: String?
    /// The component's remaining fields, untouched.
    public var detail: JSONValue

    public var isOK: Bool { status == "ok" }

    init(name: String, json: JSONValue) {
        self.name = name
        status = json["status"].stringValue ?? "unknown"
        state = json["state"].stringValue?.nonEmpty
        detail = json
    }
}

public struct MemoryPressure: Decodable, Sendable, Hashable {
    /// `normal`, `warning`, `critical`, …
    public var pressure: String?
    public var gatewayRSSMB: Double?
    public var systemTotalMB: Double?
    public var systemAvailableMB: Double?

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        pressure = f.nonEmptyString("pressure")
        gatewayRSSMB = f.double("gateway_rss_mb")
        systemTotalMB = f.double("system_total_mb")
        systemAvailableMB = f.double("system_available_mb")
    }
}

public struct DiskPressure: Decodable, Sendable, Hashable {
    public var pressure: String?
    public var totalMB: Double?
    public var freeMB: Double?
    public var usedPercent: Double?

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        pressure = f.nonEmptyString("pressure")
        totalMB = f.double("total_mb")
        freeMB = f.double("free_mb")
        usedPercent = f.double("used_percent")
    }
}

/// `GET /api/model/info`: the model the default chat runs on.
public struct ModelInfo: Decodable, Sendable, Hashable {
    public var model: String
    public var provider: String
    public var effectiveContextLength: Int?
    public var autoContextLength: Int?
    public var configContextLength: Int?
    public var supportsTools: Bool
    public var supportsVision: Bool
    public var supportsReasoning: Bool
    public var maxOutputTokens: Int?
    public var modelFamily: String?

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        model = f.string("model") ?? ""
        provider = f.string("provider") ?? ""
        effectiveContextLength = f.int("effective_context_length")
        autoContextLength = f.int("auto_context_length")
        configContextLength = f.int("config_context_length")
        let capabilities = f.json("capabilities")
        supportsTools = capabilities["supports_tools"].boolValue ?? false
        supportsVision = capabilities["supports_vision"].boolValue ?? false
        supportsReasoning = capabilities["supports_reasoning"].boolValue ?? false
        maxOutputTokens = capabilities["max_output_tokens"].intValue
        modelFamily = capabilities["model_family"].stringValue?.nonEmpty
    }
}

/// `GET /api/hermes/update/check`.
public struct UpdateCheck: Decodable, Sendable, Hashable {
    public var installMethod: String?
    public var currentVersion: String?
    /// How many commits behind upstream this install is.
    public var behind: Int
    public var updateAvailable: Bool
    public var canApply: Bool
    public var updateCommand: String?
    public var message: String?

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        installMethod = f.nonEmptyString("install_method")
        currentVersion = f.nonEmptyString("current_version")
        behind = f.int("behind") ?? 0
        updateAvailable = f.bool("update_available") ?? false
        canApply = f.bool("can_apply") ?? false
        updateCommand = f.nonEmptyString("update_command")
        message = f.nonEmptyString("message")
    }
}

/// `GET /api/system/stats`: the host machine.
public struct SystemStats: Decodable, Sendable, Hashable {
    public var os: String?
    public var osRelease: String?
    public var platform: String?
    public var arch: String?
    public var hostname: String?
    public var pythonVersion: String?
    public var hermesVersion: String?
    public var cpuCount: Int?
    public var cpuPercent: Double?
    public var loadAverage: [Double]
    public var uptimeSeconds: Double?
    public var memoryTotalBytes: Double?
    public var memoryUsedBytes: Double?
    public var memoryAvailableBytes: Double?
    public var memoryPercent: Double?
    public var diskTotalBytes: Double?
    public var diskUsedBytes: Double?
    public var diskFreeBytes: Double?
    public var diskPercent: Double?
    public var processRSSBytes: Double?
    public var processThreads: Int?

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        os = f.nonEmptyString("os")
        osRelease = f.nonEmptyString("os_release")
        platform = f.nonEmptyString("platform")
        arch = f.nonEmptyString("arch")
        hostname = f.nonEmptyString("hostname")
        pythonVersion = f.nonEmptyString("python_version")
        hermesVersion = f.nonEmptyString("hermes_version")
        cpuCount = f.int("cpu_count")
        cpuPercent = f.double("cpu_percent")
        loadAverage = (f.json("load_avg").arrayValue ?? []).compactMap(\.doubleValue)
        uptimeSeconds = f.double("uptime_seconds")
        let memory = f.json("memory")
        memoryTotalBytes = memory["total"].doubleValue
        memoryUsedBytes = memory["used"].doubleValue
        memoryAvailableBytes = memory["available"].doubleValue
        memoryPercent = memory["percent"].doubleValue
        let disk = f.json("disk")
        diskTotalBytes = disk["total"].doubleValue
        diskUsedBytes = disk["used"].doubleValue
        diskFreeBytes = disk["free"].doubleValue
        diskPercent = disk["percent"].doubleValue
        let process = f.json("process")
        processRSSBytes = process["rss"].doubleValue
        processThreads = process["num_threads"].intValue
    }
}

/// The log files `GET /api/logs` can tail.
public enum LogFile: String, Sendable, CaseIterable, Hashable {
    case agent, errors, gateway, gui, desktop, update
}

/// `GET /api/logs`.
public struct LogTail: Decodable, Sendable, Hashable {
    public var file: String
    public var lines: [String]

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        file = f.string("file") ?? ""
        lines = f.strings("lines")
    }
}

/// `GET /api/analytics/usage`.
public struct UsageReport: Decodable, Sendable, Hashable {
    public var periodDays: Int
    public var daily: [UsageDay]
    public var byModel: [UsageModelRow]
    public var totals: UsageTotals
    public var topSkills: [UsageSkillRow]
    public var tools: [UsageToolRow]

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        periodDays = f.int("period_days") ?? 0
        daily = f.array("daily")
        byModel = f.array("by_model")
        totals = f.value("totals") ?? UsageTotals()
        topSkills = (try? f.json("skills")["top_skills"].decode([Lossy<UsageSkillRow>].self))?.compactMap(\.value) ?? []
        tools = f.array("tools")
    }
}

public struct UsageDay: Decodable, Sendable, Hashable, Identifiable {
    public var id: String { day }
    /// `yyyy-MM-dd`.
    public var day: String
    public var date: Date? { HermesDate.parse(day) }
    public var inputTokens: Int
    public var outputTokens: Int
    public var cacheReadTokens: Int
    public var reasoningTokens: Int
    public var estimatedCost: Double
    public var actualCost: Double
    public var sessions: Int
    public var apiCalls: Int
    public var totalTokens: Int { inputTokens + outputTokens }

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        day = f.string("day") ?? ""
        inputTokens = f.int("input_tokens") ?? 0
        outputTokens = f.int("output_tokens") ?? 0
        cacheReadTokens = f.int("cache_read_tokens") ?? 0
        reasoningTokens = f.int("reasoning_tokens") ?? 0
        estimatedCost = f.double("estimated_cost") ?? 0
        actualCost = f.double("actual_cost") ?? 0
        sessions = f.int("sessions") ?? 0
        apiCalls = f.int("api_calls") ?? 0
    }
}

public struct UsageModelRow: Decodable, Sendable, Hashable, Identifiable {
    public var id: String { model }
    public var model: String
    public var inputTokens: Int
    public var outputTokens: Int
    public var estimatedCost: Double
    public var sessions: Int
    public var apiCalls: Int

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        model = f.string("model") ?? ""
        inputTokens = f.int("input_tokens") ?? 0
        outputTokens = f.int("output_tokens") ?? 0
        estimatedCost = f.double("estimated_cost") ?? 0
        sessions = f.int("sessions") ?? 0
        apiCalls = f.int("api_calls") ?? 0
    }
}

public struct UsageTotals: Decodable, Sendable, Hashable {
    public var inputTokens: Int = 0
    public var outputTokens: Int = 0
    public var cacheReadTokens: Int = 0
    public var reasoningTokens: Int = 0
    public var estimatedCost: Double = 0
    public var actualCost: Double = 0
    public var sessions: Int = 0
    public var apiCalls: Int = 0

    public init() {}

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        inputTokens = f.int("total_input") ?? 0
        outputTokens = f.int("total_output") ?? 0
        cacheReadTokens = f.int("total_cache_read") ?? 0
        reasoningTokens = f.int("total_reasoning") ?? 0
        estimatedCost = f.double("total_estimated_cost") ?? 0
        actualCost = f.double("total_actual_cost") ?? 0
        sessions = f.int("total_sessions") ?? 0
        apiCalls = f.int("total_api_calls") ?? 0
    }
}

public struct UsageSkillRow: Decodable, Sendable, Hashable, Identifiable {
    public var id: String { skill }
    public var skill: String
    public var totalCount: Int
    public var percentage: Double
    public var lastUsedAt: Date?

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        skill = f.string("skill") ?? ""
        totalCount = f.int("total_count") ?? 0
        percentage = f.double("percentage") ?? 0
        lastUsedAt = f.date("last_used_at")
    }
}

public struct UsageToolRow: Decodable, Sendable, Hashable, Identifiable {
    public var id: String { tool }
    public var tool: String
    public var count: Int
    public var percentage: Double

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        tool = f.string("tool") ?? ""
        count = f.int("count") ?? 0
        percentage = f.double("percentage") ?? 0
    }
}
