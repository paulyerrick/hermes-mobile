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
}

/// The real backend: HermesKit's REST client, plus the live socket for the
/// calls that only exist there.
struct LiveBotsBackend: BotsBackend {
    let client: HermesClient
    /// Nil or disconnected while the phone is offline; the socket-only calls
    /// then fail with "not connected" and their sections say so.
    let socket: GatewaySocket?

    func bots() async throws -> [BotProfile] {
        try await client.profiles()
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

    private func call(_ method: String, _ params: JSONValue = [:]) async throws -> JSONValue {
        guard let socket else { throw HermesError.notConnected }
        return try await socket.call(method, params)
    }
}
