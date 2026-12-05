import Foundation
import HermesKit

/// Everything the Bots tab asks of the Mac, in the tab's own words.
///
/// `LiveBotsBackend` answers from HermesKit. Debug builds also have a canned
/// one (`BotsSampleBackend`), so every screen and state can be shown in a
/// preview or from a launch route without a network and without touching the
/// owner's Hermes.
///
/// `bot` is a bot's name on the Mac. Where it is optional, nil means the bot
/// the Mac serves by default, which is the right thing to send when there is
/// only one.
protocol BotsBackend: Sendable {
    func bots() async throws -> [BotProfile]
    func serviceStatus(bot: String?) async throws -> BotServiceStatus
    func setup(bot: String) async throws -> BotSetup

    func persona(bot: String) async throws -> SoulDocument
    func savePersona(bot: String, content: String) async throws

    func runService(_ action: GatewayAction, bot: String?, interruptingTasks: Bool) async throws -> ActionReceipt
    func actionStatus(name: String) async throws -> ActionStatus

    func channels(bot: String?) async throws -> MessagingPlatformList
    func setChannel(_ id: String, enabled: Bool, bot: String?) async throws -> BotChannelChange

    func accessRequests(bot: String?) async throws -> [PairingRequest]
    func approve(_ request: PairingRequest, bot: String?) async throws
    /// Hermes can only turn away everyone who is waiting on a bot at once.
    func dismissAccessRequests(bot: String?) async throws

    func helpers() async throws -> BotHelpersStatus
    /// Returns the state Hermes reports after the change.
    func setHelpersPaused(_ paused: Bool) async throws -> Bool

    // MARK: Bot Mode

    /// Every bot as Hermes Desktop's roster sees it: its Bot Chat, its newest
    /// other conversation, its freshest worker. Socket only.
    func roster() async throws -> BotRoster
    /// The bot's picture, or nil when it has none.
    func avatar(bot: String) async throws -> Data?
    /// Finds the bot's Bot Chat, making it only when a lookup has certainly
    /// found none (`BotChatRegistry.open`).
    func botChat(bot: String, kickoff: Bool) async throws -> BotChatHandle
    /// The bot's newest conversations other than its Bot Chat.
    func recentChats(bot: String) async throws -> [SessionSummary]
    /// Every scheduled job on the Mac; the screens pick each bot's out.
    func routines() async throws -> [CronJob]
    func describe(bot: String) async throws -> BotDescription
    func modelCatalog() async throws -> BotModelCatalog
    /// Sets (or with nil, clears) the bot's title in Bot Mode's metadata.
    /// Returns false when Hermes did not apply it.
    func setTitle(_ title: String?, bot: String) async throws -> Bool
    func configure(bot: String, _ change: BotConfiguration) async throws -> BotConfigureResult
    func create(_ draft: BotDraft) async throws -> BotCreation

    /// The live controller for one of the bot's stored conversations.
    func chatSession(for session: SessionSummary, app: AppModel) -> ChatSession?
    /// A controller for a new side chat with the bot; Hermes makes it on the first message.
    func newChatSession(bot: String, app: AppModel) -> ChatSession?
    /// True when screens should act as if connected and never ask the Mac for
    /// anything outside this backend (canned data).
    var isSample: Bool { get }
}

extension BotsBackend {
    var isSample: Bool { false }
}

/// The real backend: HermesKit's REST client, plus the live socket for the
/// calls that only exist there.
struct LiveBotsBackend: BotsBackend {
    let client: HermesClient
    /// Nil or disconnected while the phone is offline; the socket-only calls
    /// then fail with "not connected" and their sections say so.
    let socket: GatewaySocket?

    func bots() async throws -> [BotProfile] {
        do {
            return try await client.profiles()
        } catch {
            // The socket's roster carries the same bots, without whether each
            // one's service is running.
            guard socket != nil, let roster = try? await roster(), !roster.profiles.isEmpty else { throw error }
            return roster.profiles.map(\.profile)
        }
    }

    func serviceStatus(bot: String?) async throws -> BotServiceStatus {
        // Read untyped first: `gateway_shared_with` is not part of HermesKit's SystemStatus.
        let raw: JSONValue = try await client.get("/api/status", query: ["profile": bot])
        let status: SystemStatus
        do {
            status = try raw.decode(SystemStatus.self)
        } catch {
            throw HermesError.wrap(error)
        }
        let shared = (raw["gateway_shared_with"].arrayValue ?? []).compactMap { BotWording.clean($0.stringValue) }
        return BotServiceStatus(
            isRunning: status.gatewayRunning,
            state: status.gatewayState,
            exitReason: status.gatewayExitReason,
            tasksInProgress: status.activeAgents,
            sharedWith: Array(Set(shared)).sorted())
    }

    func setup(bot: String) async throws -> BotSetup {
        let result = try await call("profiles.describe", ["name": .string(bot)])
        let skills = result["skills"].arrayValue ?? []
        return BotSetup(
            provider: BotWording.clean(result["model"]["provider"].stringValue),
            model: BotWording.clean(result["model"]["default"].stringValue),
            skillsOn: skills.filter { $0["enabled"].boolValue ?? true }.count,
            skillsInstalled: skills.count)
    }

    func persona(bot: String) async throws -> SoulDocument {
        try await client.soul(profile: bot)
    }

    func savePersona(bot: String, content: String) async throws {
        try await client.setSoul(profile: bot, content: content)
    }

    func runService(_ action: GatewayAction, bot: String?, interruptingTasks: Bool) async throws -> ActionReceipt {
        try await client.gateway(action, profile: bot, interruptLiveSessions: interruptingTasks)
    }

    func actionStatus(name: String) async throws -> ActionStatus {
        try await client.actionStatus(name: name, lines: 60)
    }

    func channels(bot: String?) async throws -> MessagingPlatformList {
        try await client.messagingPlatforms(profile: bot)
    }

    func setChannel(_ id: String, enabled: Bool, bot: String?) async throws -> BotChannelChange {
        let answer = try await client.setPlatformEnabled(id: id, enabled: enabled, profile: bot)
        return BotChannelChange(answer: answer.body)
    }

    func accessRequests(bot: String?) async throws -> [PairingRequest] {
        try await client.pairing(profile: bot).pending
    }

    func approve(_ request: PairingRequest, bot: String?) async throws {
        try await client.approvePairing(request, profile: bot)
    }

    func dismissAccessRequests(bot: String?) async throws {
        // HermesKit has no method for this one; the endpoint clears every pending request for the bot.
        let _: Acknowledgement = try await client.post("/api/pairing/clear-pending", query: ["profile": bot])
    }

    func helpers() async throws -> BotHelpersStatus {
        let result = try await call("delegation.status")
        return BotHelpersStatus(
            workingCount: result["active"].arrayValue?.count ?? 0,
            isPaused: result["paused"].boolValue ?? false)
    }

    func setHelpersPaused(_ paused: Bool) async throws -> Bool {
        let result = try await call("delegation.pause", ["paused": .bool(paused)])
        return result["paused"].boolValue ?? paused
    }

    // MARK: Bot Mode

    func roster() async throws -> BotRoster {
        try await call("profiles.list", ["include_sessions": true]).decode(BotRoster.self)
    }

    func avatar(bot: String) async throws -> Data? {
        let result = try await call("profiles.get_asset", ["name": .string(bot), "asset": "avatar"])
        guard result["found"].boolValue == true, let data = result["data"].stringValue else { return nil }
        return BotAsset.bytes(fromDataURL: data)
    }

    func botChat(bot: String, kickoff: Bool) async throws -> BotChatHandle {
        guard let socket else { throw HermesError.notConnected }
        return try await BotChatRegistry.open(profile: bot, kickoff: kickoff, transport: socket)
    }

    func recentChats(bot: String) async throws -> [SessionSummary] {
        let page = try await client.sessions(SessionQuery(limit: 8, profile: bot, excludeSources: ["cron"]))
        return Array(
            page.sessions
                .filter { !$0.hidden && !BotChat.isRegistryRow(title: $0.title, rootTitle: nil) }
                .prefix(5))
    }

    func routines() async throws -> [CronJob] {
        try await client.cronJobs()
    }

    func describe(bot: String) async throws -> BotDescription {
        try await call("profiles.describe", ["name": .string(bot)]).decode(BotDescription.self)
    }

    func modelCatalog() async throws -> BotModelCatalog {
        // The same inventory Hermes Desktop's model picker shows.
        try await call("model.options", ["include_unconfigured": true, "explicit_only": false], timeout: 45).decode(BotModelCatalog.self)
    }

    func setTitle(_ title: String?, bot: String) async throws -> Bool {
        guard let socket else { throw HermesError.notConnected }
        return try await BotMeta.write(profile: bot, changes: ["title": title.map(JSONValue.string) ?? .null], transport: socket)
    }

    func configure(bot: String, _ change: BotConfiguration) async throws -> BotConfigureResult {
        BotConfigureResult(try await call("profiles.configure", change.params(profile: bot)))
    }

    func create(_ draft: BotDraft) async throws -> BotCreation {
        guard let socket else { throw HermesError.notConnected }
        let answer = BotCreateResult(try await call("profiles.create", draft.createParams, timeout: 120), fallbackName: draft.slug)
        var creation = BotCreation(name: answer.name, warnings: answer.warnings)

        // Bot Mode's own record of the bot, as Hermes Desktop writes it.
        var meta: [String: JSONValue] = ["imageKind": "shape", "created": .number((Date().timeIntervalSince1970 * 1000).rounded())]
        if let title = draft.effectiveTitle { meta["title"] = .string(title) }
        creation.titleSaved = (try? await BotMeta.write(profile: answer.name, changes: meta, transport: socket)) ?? false
            || draft.effectiveTitle == nil

        // The introduction is a real model call: only ask for it when the new
        // bot has a model it can run. Older gateways cannot say; they proceed.
        if let check = try? await call("setup.runtime_check", ["profile": .string(answer.name)], timeout: 30),
           check["ok"].boolValue == false
        {
            creation.needsModel = true
            creation.needsModelDetail = check["error"].stringValue.flatMap(BotWording.clean)
        }
        return creation
    }

    func chatSession(for session: SessionSummary, app: AppModel) -> ChatSession? {
        app.chat(for: session)
    }

    func newChatSession(bot: String, app: AppModel) -> ChatSession? {
        app.newChat(profile: bot)
    }

    private func call(_ method: String, _ params: JSONValue = [:], timeout: TimeInterval = 30) async throws -> JSONValue {
        guard let socket else { throw HermesError.notConnected }
        return try await socket.call(method, params, timeout: timeout)
    }
}
