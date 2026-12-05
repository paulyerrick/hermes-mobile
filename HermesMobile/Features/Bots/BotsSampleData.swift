#if DEBUG
import Foundation
import HermesKit
import UIKit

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
    /// True makes every Bot Chat lookup fail, to show that none is then made.
    var failsChatLookup = false
    var isSample: Bool { true }
    /// The model the sample Mac asks the owner to confirm before it is used.
    static let expensiveModel = (provider: "openrouter", model: "anthropic/claude-opus-4.1")

    /// Each bot's Bot Chat, by bot. A bot without one gets one when it is opened.
    private var botChats: [String: BotSessionPreview] = [:]
    /// Bots busy on a background task (their worker heartbeats "now").
    private var busyBots: Set<String> = []
    private var botsWithPictures: Set<String> = []
    private var skillStates: [String: [BotSkillSwitch]] = [:]
    private var toolsetStates: [String: [BotToolsetSwitch]] = [:]
    private var jobs: [CronJob] = []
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
            skillStates[bot.name] = BotsSample.skills(count: bot.skillCount, off: bot.name == "workshop" ? 2 : 0)
            toolsetStates[bot.name] = BotsSample.toolsets(allOn: bot.name != "workshop")
        }
        let now = Date()
        switch scenario {
        case .several:
            botChats = [
                "default": BotsSample.botChat("bc-default", "Done. The dentist is on Thursday at 3:30 PM and it’s in the family calendar, with a reminder the evening before.", minutesAgo: 3, now: now),
                "workshop": BotsSample.botChat("bc-workshop", "Approved #412. Two small notes on the error handling are in the review.", minutesAgo: 25, now: now),
            ]
            busyBots = ["workshop"]
            botsWithPictures = ["workshop"]
            jobs = BotsSample.routines(now: now)
        case .single:
            botChats = ["default": BotsSample.botChat("bc-default", "Done. The dentist is on Thursday at 3:30 PM and it’s in the family calendar.", minutesAgo: 3, now: now)]
            jobs = BotsSample.routines(now: now).filter { BotRoutines.belongs($0, to: "default") }
        case .showcase:
            personas[BotsShowcase.bot.name] = SoulDocument(content: BotsShowcase.persona, exists: true)
            botChats = [BotsShowcase.bot.name: BotsSample.botChat("bc-showcase", "Booked the studio for Thursday at 2:00 PM and sent the invite to the three of you.", minutesAgo: 12, now: now)]
            jobs = BotsShowcase.routines(now: now)
        case .empty, .failing, .loading:
            break
        }
    }

    private func displayName(of bot: String) -> String {
        botList.first { $0.name == bot }.map { BotWording.name($0, agentName: "Hermes") } ?? bot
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
        let skills = skillStates[bot] ?? []
        return BotSetup(provider: profile?.provider, model: profile?.model, skillsOn: skills.filter(\.enabled).count, skillsInstalled: skills.count)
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

    // MARK: Bot Mode

    func roster() async throws -> BotRoster {
        switch scenario {
        case .failing: throw HermesError.notConnected
        case .loading:
            try await Task.sleep(for: .seconds(3600))
            return BotRoster(profiles: [])
        case .several, .single, .empty, .showcase:
            break
        }
        let now = Date()
        return BotRoster(profiles: botList.map { bot in
            BotRosterEntry(
                name: bot.name, isDefault: bot.isDefault, model: bot.model, provider: bot.provider, description: bot.description,
                displayName: bot.displayName, skillCount: bot.skillCount, hasAvatar: botsWithPictures.contains(bot.name),
                uiMeta: bot.botTitle.map { ["hermes-bots": ["title": .string($0)]] } ?? .null, uiMetaRevisions: [:],
                canonicalChat: botChats[bot.name],
                lastSession: BotsSample.recentChats(for: bot.name, now: now).first.map {
                    BotSessionPreview(id: $0.id, title: $0.title, preview: $0.preview, lastActive: $0.lastActive)
                },
                workerSession: busyBots.contains(bot.name)
                    ? BotWorkerSession(id: "w-\(bot.name)", source: "kanban", title: "Nightly triage", lastActive: now.addingTimeInterval(-40))
                    : nil)
        })
    }

    func avatar(bot: String) async throws -> Data? {
        guard botsWithPictures.contains(bot) else { return nil }
        return BotsSample.picture()
    }

    func botChat(bot: String, kickoff: Bool) async throws -> BotChatHandle {
        try await Task.sleep(for: .milliseconds(600))
        if failsChatLookup {
            throw BotChatError.couldNotConfirm(bot: bot, detail: "the sample Mac didn’t answer the lookup")
        }
        if let chat = botChats[bot] {
            return BotChatHandle(registryID: chat.id, openID: chat.openID, preview: chat)
        }
        // None yet: made hidden and titled "Bot Chat", as on a real Mac.
        try await Task.sleep(for: .milliseconds(900))
        let made = BotSessionPreview(id: "bc-\(bot)", title: BotChat.title, rootTitle: BotChat.title, startedAt: Date(), lastActive: Date())
        botChats[bot] = made
        return BotChatHandle(registryID: made.id, openID: made.id, preview: made, wasCreated: true, needsKickoff: kickoff)
    }

    func recentChats(bot: String) async throws -> [SessionSummary] {
        if scenario == .failing { throw HermesError.unreachable("") }
        return BotsSample.recentChats(for: bot, now: Date())
    }

    func routines() async throws -> [CronJob] {
        if scenario == .failing { throw HermesError.unreachable("") }
        return jobs
    }

    func describe(bot: String) async throws -> BotDescription {
        guard let profile = botList.first(where: { $0.name == bot }) else { throw HermesError.rpc(code: 4064, message: "profile '\(bot)' not found") }
        return BotDescription(
            name: bot, description: profile.description, provider: profile.provider, model: profile.model,
            skills: skillStates[bot] ?? [], toolsets: toolsetStates[bot] ?? [],
            toolsetsPinned: (toolsetStates[bot] ?? []).contains { !$0.enabled })
    }

    func modelCatalog() async throws -> BotModelCatalog {
        try await Task.sleep(for: .milliseconds(300))
        return BotsSample.models
    }

    func setTitle(_ title: String?, bot: String) async throws -> Bool {
        try refuseIfAsked()
        guard let index = botList.firstIndex(where: { $0.name == bot }) else { return false }
        botList[index].botTitle = title
        return true
    }

    func configure(bot: String, _ change: BotConfiguration) async throws -> BotConfigureResult {
        try refuseIfAsked()
        guard let index = botList.firstIndex(where: { $0.name == bot }) else { throw HermesError.rpc(code: 4064, message: "profile '\(bot)' not found") }
        var result = BotConfigureResult()
        if let description = change.description {
            botList[index].description = description.isEmpty ? nil : description
            result.applied["description"] = true
        }
        if let model = change.model {
            if model.model == Self.expensiveModel.model, !change.confirmsExpensiveModel {
                result.confirmRequired = true
                result.confirmMessage = "\(model.model) costs about $15 per million words read and $75 per million written, roughly 20 times what this bot runs on now. Every reply in its chats and routines will use it."
            } else {
                botList[index].model = model.model
                botList[index].provider = model.provider
                result.applied["model"] = true
            }
        }
        if let disabled = change.disabledSkills {
            skillStates[bot] = (skillStates[bot] ?? []).map { BotSkillSwitch(name: $0.name, enabled: !disabled.contains($0.name)) }
            result.applied["skills"] = true
        }
        if let enabled = change.enabledToolsets {
            toolsetStates[bot] = (toolsetStates[bot] ?? []).map {
                BotToolsetSwitch(name: $0.name, label: $0.label, description: $0.description, toolCount: $0.toolCount, enabled: enabled.isEmpty || enabled.contains($0.name))
            }
            result.applied["toolsets"] = true
        }
        return result
    }

    func create(_ draft: BotDraft) async throws -> BotCreation {
        try refuseIfAsked()
        try await Task.sleep(for: .milliseconds(1200))
        let name = draft.slug
        guard !botList.contains(where: { $0.name == name }) else {
            throw HermesError.rpc(code: 4062, message: "Profile '\(name)' already exists.")
        }
        let source = draft.cloneFrom.flatMap { clone in botList.first { $0.name == clone } }
        botList.append(BotProfile(
            name: name, model: source?.model ?? "hermes-4-70b", provider: source?.provider ?? "mlx", skillCount: source?.skillCount ?? 12,
            description: draft.profileDescription.isEmpty ? nil : draft.profileDescription, botTitle: draft.effectiveTitle))
        channelLists[name] = BotsSample.channels(.fresh)
        personas[name] = SoulDocument(content: draft.soul, exists: true)
        skillStates[name] = BotsSample.skills(count: source?.skillCount ?? 12, off: 0)
        toolsetStates[name] = BotsSample.toolsets(allOn: true)
        return BotCreation(name: name)
    }

    func chatSession(for session: SessionSummary, app: AppModel) -> ChatSession? {
        BotsSampleChat.chat(for: session, botName: displayName(of: session.profile ?? "default"))
    }

    func newChatSession(bot: String, app: AppModel) -> ChatSession? {
        BotsSampleChat.newChat(bot: bot, botName: displayName(of: bot))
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

    nonisolated enum ChannelSet { case household, workshop, stopped, fresh }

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
        case .fresh:
            platforms = [
                off("telegram", "Telegram", "Run Hermes from Telegram DMs, groups, and topics."),
                off("discord", "Discord", "Connect Hermes to Discord DMs, channels, and threads."),
                off("slack", "Slack", "Use Hermes from Slack via Socket Mode."),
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

    // MARK: Bot Mode

    /// What the `run-create` route types into the new-bot form.
    static let newBotDraft = BotDraft(
        name: "Researcher", title: "Market scout", description: "Keeps an eye on competitors and sums up what changed each week.",
        cloneFrom: "default")

    static func botChat(_ id: String, _ preview: String, minutesAgo: Double, now: Date) -> BotSessionPreview {
        BotSessionPreview(
            id: id, title: BotChat.title, rootTitle: BotChat.title, preview: preview, startedAt: now.addingTimeInterval(-86_400 * 20),
            lastActive: now.addingTimeInterval(-minutesAgo * 60), messageCount: BotsSampleTranscripts.rows(for: id).count)
    }

    static func recentChats(for bot: String, now: Date) -> [SessionSummary] {
        func chat(_ id: String, _ source: String, _ title: String, _ preview: String, hoursAgo: Double, messages: Int) -> SessionSummary {
            SessionSummary(
                id: id, source: source, title: title, preview: preview, profile: bot, isDefaultProfile: bot == "default",
                startedAt: now.addingTimeInterval(-hoursAgo * 3600 - 600), lastActive: now.addingTimeInterval(-hoursAgo * 3600), messageCount: messages)
        }
        switch bot {
        case "default":
            return [
                chat("side-default-1", "telegram", "Weekend trip", "From the packing list: sunscreen, the spare charger and snacks for the drive.", hoursAgo: 2, messages: 6),
                chat("side-default-2", "gui", "Gift ideas for Mia", "Three ideas under $40, all in stock nearby.", hoursAgo: 26, messages: 10),
            ]
        case "workshop":
            return [
                chat("side-workshop-1", "gui", "Release notes for 2.8", "Here’s a draft: three fixes, one new setting for upload retries…", hoursAgo: 5, messages: 4),
                chat("side-workshop-2", "slack", "Why is CI slow?", "The cache key changed in #398, so every run rebuilds the wheels.", hoursAgo: 49, messages: 8),
            ]
        default:
            return []
        }
    }

    static func routines(now: Date) -> [CronJob] {
        func at(_ hours: Double) -> Date { now.addingTimeInterval(hours * 3600) }
        return [
            CronJob(
                id: "r1", name: "Morning brief", prompt: "Summarize the calendar, the weather and anything urgent.", scheduleExpression: "0 7 * * *",
                nextRunAt: at(14), lastRunAt: at(-10), lastStatus: "ok", deliver: "telegram", profile: "default"),
            CronJob(
                id: "r2", name: "[bot:workshop] Friday release notes", prompt: "Draft release notes from the merged pull requests.",
                scheduleExpression: "0 15 * * 5", nextRunAt: at(52), lastRunAt: at(-116), lastStatus: "ok", profile: "default"),
            CronJob(
                id: "r3", name: "Nightly flaky-test sweep", prompt: "Rerun the flaky tests and list the ones that failed twice.",
                scheduleExpression: "30 2 * * *", nextRunAt: at(9.5), lastRunAt: at(-14.5), lastStatus: "error",
                lastError: "pytest exited with code 2: the test database was locked.", profile: "workshop"),
            CronJob(
                id: "r4", name: "Weekly dependency check", prompt: "Check for outdated dependencies.", scheduleExpression: "0 9 * * 1",
                enabled: false, state: "paused", pausedAt: at(-200), profile: "workshop"),
            CronJob(
                id: "r5", name: "Grocery list reminder", prompt: "Remind everyone to add to the grocery list.", scheduleExpression: "0 18 * * 0",
                nextRunAt: at(80), profile: "family-helper"),
        ]
    }

    private static let skillNames = [
        "apple-calendar", "apple-reminders", "arxiv", "calendar-triage", "code-review", "daily-brief", "email-triage", "excalidraw",
        "github-issues", "github-pr-review", "google-drive", "home-assistant", "invoices", "maps", "meeting-notes", "notion",
        "obsidian", "ocr", "pdf-tools", "receipts", "release-notes", "spotify", "summarize-url", "travel-planner", "weather",
        "web-research", "whisper", "youtube-transcripts",
    ]

    static func skills(count: Int, off: Int) -> [BotSkillSwitch] {
        (0..<count).map { index in
            let base = skillNames[index % skillNames.count]
            let name = index < skillNames.count ? base : "\(base)-\(index / skillNames.count + 1)"
            return BotSkillSwitch(name: name, enabled: index >= off)
        }
    }

    static func toolsets(allOn: Bool) -> [BotToolsetSwitch] {
        [
            BotToolsetSwitch(name: "web", label: "Web", description: "Search the web and read pages.", toolCount: 3, enabled: true),
            BotToolsetSwitch(name: "terminal", label: "Terminal", description: "Run commands on your Mac.", toolCount: 2, enabled: true),
            BotToolsetSwitch(name: "file", label: "Files", description: "Read and write files.", toolCount: 5, enabled: true),
            BotToolsetSwitch(name: "browser", label: "Browser", description: "Drive a real browser.", toolCount: 9, enabled: allOn),
            BotToolsetSwitch(name: "vision", label: "Vision", description: "Look at pictures.", toolCount: 1, enabled: true),
            BotToolsetSwitch(name: "image_gen", label: "Image generation", description: "Make pictures.", toolCount: 1, enabled: allOn),
            BotToolsetSwitch(name: "memory", label: "Memory", description: "Remember things across chats.", toolCount: 2, enabled: true),
            BotToolsetSwitch(name: "delegation", label: "Helpers", description: "Hand parts of a task to sub-agents.", toolCount: 1, enabled: true),
        ]
    }

    static let models = BotModelCatalog(
        providers: [
            BotModelProvider(slug: "ollama-cloud", name: "Ollama Cloud", models: ["glm-5.3-flash", "qwen3.5-coder-plus", "gpt-oss:120b"]),
            BotModelProvider(
                slug: "openrouter", name: "OpenRouter",
                models: ["anthropic/claude-sonnet-4.5-20250929-extended-thinking-preview", "anthropic/claude-opus-4.1", "google/gemini-3-pro", "x-ai/grok-5-fast"]),
            BotModelProvider(slug: "mlx", name: "On this Mac (MLX)", models: ["hermes-4-70b", "hermes-4-14b"]),
            BotModelProvider(slug: "nous", name: "Nous Portal", models: ["hermes-4-405b"], isSetUp: false, warning: "paste NOUS_API_KEY to activate"),
        ],
        currentModel: "glm-5.3-flash", currentProvider: "ollama-cloud")

    /// A made-up picture for the bot that has one: a soft gradient with a gear.
    static func picture() -> Data? {
        let size = CGSize(width: 96, height: 96)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            let colors = [UIColor(red: 0.43, green: 0.16, blue: 0.85, alpha: 1).cgColor, UIColor(red: 0.15, green: 0.39, blue: 0.92, alpha: 1).cgColor]
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: [0, 1]) {
                context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
            }
            let symbol = UIImage(systemName: "gearshape.2.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 40, weight: .semibold))?
                .withTintColor(.white, renderingMode: .alwaysOriginal)
            symbol?.draw(in: CGRect(x: 24, y: 26, width: 48, height: 44))
        }
        return image.pngData()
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
