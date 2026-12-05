import Foundation

/// A scheduled job: a prompt Hermes runs on a schedule and delivers somewhere.
public struct CronJob: Decodable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    /// What the job asks the agent to do.
    public var prompt: String
    public var skills: [String]
    public var model: String?
    public var provider: String?
    /// The raw schedule expression, e.g. `0 9 * * 1`.
    public var scheduleExpression: String?
    /// The schedule in the backend's display form.
    public var scheduleDisplay: String?
    /// `cron`, `interval`, `once`, …
    public var scheduleKind: String?
    /// How many times the job runs in total; nil means forever.
    public var repeatTimes: Int?
    public var repeatCompleted: Int
    public var enabled: Bool
    /// `scheduled`, `paused`, `running`, `completed`, …
    public var state: String
    public var pausedAt: Date?
    public var pausedReason: String?
    public var createdAt: Date?
    public var nextRunAt: Date?
    public var lastRunAt: Date?
    /// `ok`, `error`, `delivery_failed`, … for the most recent run.
    public var lastStatus: String?
    public var lastError: String?
    public var lastDeliveryError: String?
    /// Where results go: `local`, `origin`, `all`, or a platform id.
    public var deliver: String?
    /// The profile (bot) that owns the job.
    public var profile: String?
    public var failureStreak: Int
    /// True for script-only jobs that never start the agent.
    public var noAgent: Bool
    public var script: String?
    /// The chat the job was created from, when it has one.
    public var origin: JSONValue

    public var isPaused: Bool { state == "paused" || !enabled }
    public var lastRunFailed: Bool { lastStatus != nil && lastStatus != "ok" }
    /// The name to show: the job's name, else the first line of its prompt.
    public var displayName: String {
        name.nonEmpty ?? prompt.split(whereSeparator: \.isNewline).first.map(String.init)?.nonEmpty ?? "Untitled job"
    }

    public init(
        id: String, name: String, prompt: String = "", skills: [String] = [], model: String? = nil,
        provider: String? = nil, scheduleExpression: String? = nil, scheduleDisplay: String? = nil,
        scheduleKind: String? = "cron", repeatTimes: Int? = nil, repeatCompleted: Int = 0, enabled: Bool = true,
        state: String = "scheduled", pausedAt: Date? = nil, pausedReason: String? = nil, createdAt: Date? = nil,
        nextRunAt: Date? = nil, lastRunAt: Date? = nil, lastStatus: String? = nil, lastError: String? = nil,
        lastDeliveryError: String? = nil, deliver: String? = "local", profile: String? = nil, failureStreak: Int = 0,
        noAgent: Bool = false, script: String? = nil, origin: JSONValue = .null
    ) {
        self.id = id
        self.name = name
        self.prompt = prompt
        self.skills = skills
        self.model = model
        self.provider = provider
        self.scheduleExpression = scheduleExpression
        self.scheduleDisplay = scheduleDisplay
        self.scheduleKind = scheduleKind
        self.repeatTimes = repeatTimes
        self.repeatCompleted = repeatCompleted
        self.enabled = enabled
        self.state = state
        self.pausedAt = pausedAt
        self.pausedReason = pausedReason
        self.createdAt = createdAt
        self.nextRunAt = nextRunAt
        self.lastRunAt = lastRunAt
        self.lastStatus = lastStatus
        self.lastError = lastError
        self.lastDeliveryError = lastDeliveryError
        self.deliver = deliver
        self.profile = profile
        self.failureStreak = failureStreak
        self.noAgent = noAgent
        self.script = script
        self.origin = origin
    }

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        guard let id = f.nonEmptyString("id") else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "cron job has no id"))
        }
        self.id = id
        name = f.string("name") ?? ""
        prompt = f.string("prompt") ?? ""
        skills = f.strings("skills")
        model = f.nonEmptyString("model")
        provider = f.nonEmptyString("provider")
        let schedule = f.json("schedule")
        scheduleExpression = schedule["expr"].stringValue?.nonEmpty ?? schedule.stringValue?.nonEmpty
        scheduleDisplay = f.nonEmptyString("schedule_display") ?? schedule["display"].stringValue?.nonEmpty
        scheduleKind = schedule["kind"].stringValue?.nonEmpty
        let repeatInfo = f.json("repeat")
        repeatTimes = repeatInfo["times"].intValue
        repeatCompleted = repeatInfo["completed"].intValue ?? 0
        enabled = f.bool("enabled") ?? true
        state = f.nonEmptyString("state") ?? (enabled ? "scheduled" : "paused")
        pausedAt = f.date("paused_at")
        pausedReason = f.nonEmptyString("paused_reason")
        createdAt = f.date("created_at")
        nextRunAt = f.date("next_run_at")
        lastRunAt = f.date("last_run_at")
        lastStatus = f.nonEmptyString("last_status")
        lastError = f.nonEmptyString("last_error")
        lastDeliveryError = f.nonEmptyString("last_delivery_error")
        deliver = f.nonEmptyString("deliver")
        profile = f.nonEmptyString("profile") ?? f.nonEmptyString("profile_name")
        failureStreak = f.int("failure_streak") ?? 0
        noAgent = f.bool("no_agent") ?? false
        script = f.nonEmptyString("script")
        origin = f.json("origin")
    }
}

/// The fields `POST /api/cron/jobs` takes to create a job.
public struct CronJobDraft: Encodable, Sendable, Hashable {
    public var name: String
    public var prompt: String
    /// A cron expression (`0 9 * * 1`), an interval (`every 2h`) or a time, as the CLI accepts.
    public var schedule: String
    /// Where results go: `local` (save only), `origin`, `all`, or a platform id.
    public var deliver: String
    /// Create the job without scheduling its first run.
    public var paused: Bool
    /// Total number of runs; nil means forever.
    public var `repeat`: Int?
    public var skills: [String]?
    public var model: String?
    public var provider: String?
    /// An IANA zone name such as `America/Denver`.
    public var timezone: String?

    public init(
        name: String, prompt: String, schedule: String, deliver: String = "local", paused: Bool = false,
        repeat: Int? = nil, skills: [String]? = nil, model: String? = nil, provider: String? = nil, timezone: String? = nil
    ) {
        self.name = name
        self.prompt = prompt
        self.schedule = schedule
        self.deliver = deliver
        self.paused = paused
        self.repeat = `repeat`
        self.skills = skills
        self.model = model
        self.provider = provider
        self.timezone = timezone
    }
}

/// `GET /api/webhooks`: inbound triggers that start an agent run when an outside service calls them.
public struct WebhookList: Decodable, Sendable, Hashable {
    /// Whether the webhook platform is switched on at all.
    public var enabled: Bool
    public var baseURL: String?
    public var subscriptions: [WebhookSubscription]

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        enabled = f.bool("enabled") ?? false
        baseURL = f.nonEmptyString("base_url")
        subscriptions = f.array("subscriptions")
    }
}

public struct WebhookSubscription: Decodable, Sendable, Hashable, Identifiable {
    public var id: String { name }
    public var name: String
    public var description: String?
    public var events: [String]
    public var deliver: String?
    /// True when the payload is forwarded as-is without running the agent.
    public var deliverOnly: Bool
    public var prompt: String?
    public var skills: [String]
    public var createdAt: Date?
    /// The address the outside service posts to.
    public var url: String?
    public var secretSet: Bool
    public var enabled: Bool

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        name = f.string("name") ?? ""
        description = f.nonEmptyString("description")
        events = f.strings("events")
        deliver = f.nonEmptyString("deliver")
        deliverOnly = f.bool("deliver_only") ?? false
        prompt = f.nonEmptyString("prompt")
        skills = f.strings("skills")
        createdAt = f.date("created_at")
        url = f.nonEmptyString("url")
        secretSet = f.bool("secret_set") ?? false
        enabled = f.bool("enabled") ?? true
    }
}
