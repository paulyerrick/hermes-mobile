#if DEBUG
import Foundation
import HermesKit

/// Canned bots, channels and requests for previews and launch routes.
///
/// It keeps its data in memory and "does" what it is asked there, so a preview
/// can be played with: stop a bot and it reads as stopped, switch a channel off
/// and it is off. Nothing here reaches a real Hermes.
final class BotsSampleBackend: BotsBackend {
    nonisolated enum Scenario: String, Sendable {
        /// Three bots, people waiting, a channel in trouble, helpers at work.
        case several
        /// One bot with a long description and a long model name.
        case single
        /// No bots at all.
        case empty
        /// The Mac does not answer.
        case failing
        /// The first load never finishes.
        case loading
        /// One healthy bot on a good day, for pictures that are shown to other people (`BotsShowcase`).
        case showcase
    }

    let scenario: Scenario
    /// True makes every change fail, to show how a refusal reads on screen.
    var refusesChanges = false
    private var botList: [BotProfile]
    private var channelLists: [String: MessagingPlatformList] = [:]
    private var waiting: [String: [PairingRequest]] = [:]
    private var personas: [String: SoulDocument] = [:]
    private var helpersState = BotHelpersStatus(workingCount: 0, isPaused: false)
    private var tasksInProgress: [String: Int] = [:]
    /// The action being "run", and how many times its status has been asked for.
    private var action: (name: String, kind: GatewayAction, bot: String, polls: Int)?

    init(_ scenario: Scenario = .several) {
        self.scenario = scenario
        switch scenario {
        case .several:
            botList = BotsSample.severalBots
            channelLists = [
                "default": BotsSample.channels(.household),
                "workshop": BotsSample.channels(.workshop),
                "family-helper": BotsSample.channels(.stopped),
            ]
            waiting = ["default": BotsSample.requests(.household), "workshop": BotsSample.requests(.workshop)]
            helpersState = BotHelpersStatus(workingCount: 2, isPaused: false)
            tasksInProgress = ["workshop": 2]
        case .single:
            botList = [BotsSample.wordyBot]
            channelLists = ["default": BotsSample.channels(.household)]
            waiting = ["default": BotsSample.requests(.workshop)]
        case .showcase:
            botList = [BotsShowcase.bot]
            channelLists = [BotsShowcase.bot.name: BotsShowcase.channels]
            helpersState = BotHelpersStatus(workingCount: BotsShowcase.helpersWorking, isPaused: false)
            tasksInProgress = [BotsShowcase.bot.name: BotsShowcase.tasksInProgress]
        case .empty, .failing, .loading:
            botList = []
        }
        for bot in botList {
            personas[bot.name] = bot.name == "family-helper" ? SoulDocument() : SoulDocument(content: BotsSample.persona, exists: true)
        }
        if scenario == .showcase {
            personas[BotsShowcase.bot.name] = SoulDocument(content: BotsShowcase.persona, exists: true)
        }
    }

    private func key(_ bot: String?) -> String { bot ?? botList.first?.name ?? "default" }

    private func refuseIfAsked() throws {
        if refusesChanges { throw HermesError.http(status: 500, message: "the sample Mac was told to refuse this.") }
    }

    func bots() async throws -> [BotProfile] {
        switch scenario {
        case .failing: throw HermesError.unreachable("")
        case .loading:
            try await Task.sleep(for: .seconds(3600))
            return []
        case .several, .single, .empty, .showcase:
            return botList
        }
    }

    func serviceStatus(bot: String?) async throws -> BotServiceStatus {
        let name = key(bot)
        let running = botList.first { $0.name == name }?.gatewayRunning ?? false
        return BotServiceStatus(
            isRunning: running, state: running ? "running" : "stopped",
            tasksInProgress: running ? tasksInProgress[name] ?? 0 : 0,
            sharedWith: scenario == .several ? botList.filter(\.gatewayRunning).map(\.name) : [])
    }

    func setup(bot: String) async throws -> BotSetup {
        let profile = botList.first { $0.name == bot }
        let installed = profile?.skillCount ?? 0
        return BotSetup(provider: profile?.provider, model: profile?.model, skillsOn: max(installed - (bot == "workshop" ? 2 : 0), 0), skillsInstalled: installed)
    }

    func persona(bot: String) async throws -> SoulDocument {
        personas[bot] ?? SoulDocument()
    }

    func savePersona(bot: String, content: String) async throws {
        try refuseIfAsked()
        personas[bot] = SoulDocument(content: content, exists: true)
    }

    func runService(_ kind: GatewayAction, bot: String?, interruptingTasks: Bool) async throws -> ActionReceipt {
        try refuseIfAsked()
        let name = key(bot)
        if kind == .stop, !interruptingTasks, let busy = tasksInProgress[name], busy > 0 {
            throw HermesError.conflict(scenario == .showcase ? BotsShowcase.stopRefusal : BotsSample.stopRefusal)
        }
        action = (kind.actionName, kind, name, 0)
        return try HermesJSON.decode(ActionReceipt.self, from: #"{"ok": true, "pid": 48213, "name": "\#(kind.actionName)"}"#)
    }

    func actionStatus(name: String) async throws -> ActionStatus {
        guard var current = action, current.name == name else {
            return try HermesJSON.decode(ActionStatus.self, from: #"{"name": "\#(name)", "running": false}"#)
        }
        current.polls += 1
        action = current
        let finished = current.polls >= 3
        if finished, let index = botList.firstIndex(where: { $0.name == current.bot }) {
            botList[index].gatewayRunning = current.kind != .stop
            if current.kind != .start { tasksInProgress[current.bot] = 0 }
        }
        let lines = Array(BotsSample.restartOutput.prefix(current.polls + 1))
        let json = JSONValue.object([
            "name": .string(name), "running": .bool(!finished), "exit_code": finished ? 0 : .null,
            "pid": 48213, "lines": .array(lines.map(JSONValue.string)),
        ])
        return try json.decode(ActionStatus.self)
    }

    func channels(bot: String?) async throws -> MessagingPlatformList {
        guard let list = channelLists[key(bot)] else { throw HermesError.http(status: 404, message: "No such bot.") }
        return list
    }

    func setChannel(_ id: String, enabled: Bool, bot: String?) async throws -> BotChannelChange {
        try refuseIfAsked()
        let name = key(bot)
        guard var list = channelLists[name], let index = list.platforms.firstIndex(where: { $0.id == id }) else {
            throw HermesError.http(status: 404, message: "No such channel.")
        }
        let configured = list.platforms[index].configured
        list.platforms[index].enabled = enabled
        list.platforms[index].state = enabled ? (configured ? "connected" : "not_configured") : "disabled"
        channelLists[name] = list
        return BotChannelChange(appliedNow: true, state: list.platforms[index].state)
    }

    func accessRequests(bot: String?) async throws -> [PairingRequest] {
        waiting[key(bot)] ?? []
    }

    func approve(_ request: PairingRequest, bot: String?) async throws {
        try refuseIfAsked()
        waiting[key(bot)]?.removeAll { $0.id == request.id }
    }

    func dismissAccessRequests(bot: String?) async throws {
        try refuseIfAsked()
        waiting[key(bot)] = []
    }

    func helpers() async throws -> BotHelpersStatus {
        helpersState
    }

    func setHelpersPaused(_ paused: Bool) async throws -> Bool {
        try refuseIfAsked()
        helpersState.isPaused = paused
        return paused
    }
}

/// The canned values themselves. Every name, number and message is made up.
enum BotsSample {
    static let severalBots: [BotProfile] = [
        BotProfile(
            name: "default", isDefault: true, model: "glm-5.3-flash", provider: "ollama-cloud", skillCount: 88,
            gatewayRunning: true,
            description: "Everyday assistant for the household: answers on Telegram and iMessage, runs the morning brief and keeps the calendar straight."),
        BotProfile(
            name: "workshop", model: "anthropic/claude-sonnet-4.5-20250929-extended-thinking-preview", provider: "openrouter",
            skillCount: 23, gatewayRunning: true,
            description: "Reviews pull requests for the workshop repositories, explains failing builds in plain language, drafts release notes on Fridays and keeps a running list of follow-ups so nothing discussed in review gets lost between releases.",
            displayName: "Workshop", botTitle: "Code reviewer"),
        BotProfile(name: "family-helper", model: "qwen3.5-coder-plus", provider: "ollama-cloud", skillCount: 4, gatewayRunning: false),
    ]

    static let wordyBot = BotProfile(
        name: "default", isDefault: true, model: "anthropic/claude-sonnet-4.5-20250929-extended-thinking-preview",
        provider: "openrouter", skillCount: 88, gatewayRunning: true,
        description: "Everyday assistant for the household: answers on Telegram and iMessage, runs the morning brief, keeps the calendar straight, files receipts as they arrive and reminds everyone about the things they said they would do this week.",
        displayName: "Hermes of the Long and Winding Household Name", botTitle: "Household assistant")

    nonisolated enum ChannelSet { case household, workshop, stopped }

    static func channels(_ set: ChannelSet) -> MessagingPlatformList {
        let platforms: String
        switch set {
        case .household:
            platforms = [
                channel("telegram", "Telegram", "Run Hermes from Telegram DMs, groups, and topics.", state: "connected", home: "Family group", minutesAgo: 126,
                        settings: [setting("TELEGRAM_BOT_TOKEN", "Bot token created by @BotFather", required: true, redacted: "8642...2D1M", secret: true),
                                   setting("TELEGRAM_ALLOWED_USERS", "Comma-separated user IDs allowed to message the bot", redacted: "1000...0001"),
                                   setting("TELEGRAM_HOME_CHANNEL", "Chat that receives scheduled results", advanced: true)]),
                channel("sendblue", "SendBlue (iMessage/SMS)", "Use Hermes through iMessage and SMS.", state: "connected", home: "+1 (555) 010-0142", minutesAgo: 126,
                        settings: [setting("SENDBLUE_API_KEY", "API key from the SendBlue dashboard", required: true, redacted: "sb_l...9f2c", secret: true)]),
                channel("discord", "Discord", "Connect Hermes to Discord DMs, channels, and threads.", state: "fatal", minutesAgo: 9,
                        error: "Discord rejected the bot token (401 Unauthorized). Create a new token in the Discord developer portal and save it on your Mac.",
                        settings: [setting("DISCORD_BOT_TOKEN", "Bot token from the Discord developer portal", required: true, redacted: "MTIz...x9Qa", secret: true)]),
                channel("slack", "Slack", "Use Hermes from Slack via Socket Mode.", enabled: true, configured: false, state: "not_configured",
                        settings: [setting("SLACK_BOT_TOKEN", "Bot user OAuth token", required: true, secret: true),
                                   setting("SLACK_APP_TOKEN", "App-level token for Socket Mode", required: true, secret: true)]),
                channel("email", "Email", "Talk to Hermes through an IMAP/SMTP mailbox.", enabled: false, configured: true, state: "disabled",
                        settings: [setting("EMAIL_ADDRESS", "The mailbox Hermes reads", required: true, redacted: "herm...e.com")]),
                off("whatsapp", "WhatsApp", "Use Hermes through the bundled WhatsApp bridge."),
                off("signal", "Signal", "Connect through a signal-cli REST bridge."),
                off("matrix", "Matrix", "Use Hermes in Matrix rooms and direct messages."),
                off("webhook", "Webhooks", "Receive events from GitHub, GitLab, and other webhook sources."),
            ].joined(separator: ",")
        case .workshop:
            platforms = [
                channel("slack", "Slack", "Use Hermes from Slack via Socket Mode.", state: "connected", home: "#reviews", minutesAgo: 340),
                channel("webhook", "Webhooks", "Receive events from GitHub, GitLab, and other webhook sources.", state: "retrying", minutesAgo: 2,
                        error: "The listener port is busy; trying again in 30 seconds."),
                off("telegram", "Telegram", "Run Hermes from Telegram DMs, groups, and topics."),
                off("discord", "Discord", "Connect Hermes to Discord DMs, channels, and threads."),
            ].joined(separator: ",")
        case .stopped:
            platforms = [
                channel("telegram", "Telegram", "Run Hermes from Telegram DMs, groups, and topics.", state: "gateway_stopped", running: false),
                off("discord", "Discord", "Connect Hermes to Discord DMs, channels, and threads."),
            ].joined(separator: ",")
        }
        return decode(MessagingPlatformList.self, #"{"signature": "sample", "platforms": [\#(platforms)], "available": []}"#)
    }

    nonisolated enum RequestSet { case household, workshop }

    static func requests(_ set: RequestSet) -> [PairingRequest] {
        switch set {
        case .household:
            decode([PairingRequest].self, #"""
            [{"platform": "telegram", "request_id": "a1b2c3d4e5f60718", "user_id": "1000000001", "user_name": "Jordan Lee", "age_minutes": 4},
             {"platform": "sendblue", "request_id": "", "user_id": "+1 (555) 010-0199", "user_name": "", "age_minutes": 37}]
            """#)
        case .workshop:
            decode([PairingRequest].self, #"""
            [{"platform": "slack", "request_id": "0f1e2d3c4b5a6978", "user_id": "U04SAMPLE", "user_name": "Sam Okafor", "age_minutes": 12}]
            """#)
        }
    }

    static let persona = """
    # Who you are

    You are the household's assistant. You are direct and warm, and you match the length of a reply to the weight of the question.

    ## How you work

    - Say what you did, then what you found.
    - Ask before anything that sends, deletes or spends.
    - When a plan changes, tell everyone it affects.

    ## What you never do

    Never guess at a time or a date. Check the calendar, then answer.
    """

    /// The text Hermes answers a refused stop with.
    static let stopRefusal = """
    Refusing to stop the gateway: 2 live session(s) would be interrupted.
      • chat turn 20261130_ab12cd pid 4411, running 2m 10s [model glm-5.3-flash, tool web_search]
      • cron job 7f3a91 (Morning brief) in-process, running 40s
      Let them finish, or interrupt them deliberately:
        POST /api/gateway/stop?interrupt=true   # interrupts 2 live session(s)
    """

    static let restartOutput = [
        "=== gateway-restart started 2026-11-30T17:52:04Z ===",
        "↻ Restarting the Hermes service…",
        "⏳ Service process started (PID 48213); waiting for the bot to come up...",
        "✓ Service restarted (PID 48213)",
    ]

    static let failedOutput = [
        "=== gateway-restart started 2026-11-30T17:52:04Z ===",
        "↻ Restarting the Hermes service…",
        "⏳ Service process started (PID 48213); waiting for the bot to come up...",
        "✗ The service did not come up within 30 seconds",
        "  telegram: Unauthorized, the bot token was rejected",
        "  discord: connected",
        "  See ~/.hermes/logs/gateway.error.log for the full trace",
    ]

    // Canned states of a service action, for the launch routes and previews.

    static let working = BotServiceController.Phase.working(
        .restart, lines: BotActionLog.currentRun(Array(restartOutput.prefix(3))), note: nil)

    static let failed = BotServiceController.Phase.finished(.init(
        action: .restart, result: .failed("The Mac reported exit code 1."), lines: BotActionLog.currentRun(failedOutput)))

    static let done = BotServiceController.Phase.finished(.init(action: .restart, result: .succeeded))

    static let unconfirmed = BotServiceController.Phase.finished(.init(
        action: .start, result: .unconfirmed("The Mac says it finished, but the bot isn’t showing as running yet. Pull down to refresh in a moment.")))

    static var interruptChoice: BotServiceController.Phase {
        .needsInterruptChoice(BotStopRefusal(conflictMessage: stopRefusal) ?? BotStopRefusal(count: 2, tasks: []))
    }

    static let restartNotice = BotNotice(
        tone: .warning, title: "Saved. Restart to apply",
        message: "Telegram will be off the next time the bot’s service restarts.")

    /// A store already filled from a scenario, for `#Preview`s.
    static func store(_ scenario: BotsSampleBackend.Scenario = .several) -> BotsStore {
        let store = BotsStore(backend: BotsSampleBackend(scenario))
        Task { await store.reloadEverything() }
        return store
    }

    // MARK: Building blocks

    static func decode<T: Decodable>(_ type: T.Type, _ json: String) -> T {
        do {
            return try HermesJSON.decode(T.self, from: json)
        } catch {
            fatalError("Bots sample data does not decode: \(error)")
        }
    }

    static func channel(
        _ id: String, _ name: String, _ description: String, enabled: Bool = true, configured: Bool = true, state: String,
        running: Bool = true, home: String? = nil, minutesAgo: Int? = nil, error: String? = nil, settings: [String] = []
    ) -> String {
        let updated = minutesAgo.map { "\(Date.now.addingTimeInterval(-Double($0) * 60).timeIntervalSince1970)" } ?? "null"
        let homeJSON = home.map { #"{"platform": "\#(id)", "chat_id": "100200300", "name": "\#($0)"}"# } ?? "null"
        let errorJSON = error.map { #""\#($0)""# } ?? "null"
        return #"""
        {"id": "\#(id)", "name": "\#(name)", "description": "\#(description)", "docs_url": "https://hermes-agent.nousresearch.com/docs/user-guide/messaging/",
         "enabled": \#(enabled), "configured": \#(configured), "gateway_running": \#(running), "state": "\#(state)",
         "error_message": \#(errorJSON), "updated_at": \#(updated), "home_channel": \#(homeJSON), "env_vars": [\#(settings.joined(separator: ","))]}
        """#
    }

    static func off(_ id: String, _ name: String, _ description: String) -> String {
        channel(id, name, description, enabled: false, configured: false, state: "disabled")
    }

    static func setting(
        _ key: String, _ description: String, required: Bool = false, redacted: String? = nil, secret: Bool = false, advanced: Bool = false
    ) -> String {
        let value = redacted.map { #""«redacted:\#($0)»""# } ?? #""""#
        return #"""
        {"key": "\#(key)", "required": \#(required), "is_set": \#(redacted != nil), "redacted_value": \#(value),
         "description": "\#(description)", "is_password": \#(secret), "advanced": \#(advanced)}
        """#
    }
}
#endif
