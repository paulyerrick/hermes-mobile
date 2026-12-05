import Foundation
import HermesKit

// How the Bots tab turns what the Mac reports into words. Pure functions, so
// every screen says the same thing the same way. Everything lives in this
// feature's own types rather than in extensions on shared ones, so nothing
// here can collide with another tab's helpers.

nonisolated enum BotWording {
    // MARK: Bots

    /// The name to show for a bot: the one its owner gave it, else what the
    /// agent calls itself for the built-in bot, else its name on the Mac.
    static func name(_ bot: BotProfile, agentName: String) -> String {
        if let given = clean(bot.displayName) { return given }
        if bot.isDefault, bot.name == "default" { return agentName }
        return bot.name
    }

    /// The line under the name: the bot's own title, or that it is the default one.
    static func role(_ bot: BotProfile, amongSeveral: Bool) -> String? {
        if let title = clean(bot.botTitle) { return title }
        return bot.isDefault && amongSeveral ? "Default bot" : nil
    }

    /// "glm-5.3-flash on ollama-cloud", or whichever half is known.
    static func modelLine(model: String?, provider: String?) -> String? {
        switch (clean(model), clean(provider)) {
        case (let model?, let provider?): "\(model) on \(provider)"
        case (let model?, nil): model
        case (nil, let provider?): provider
        case (nil, nil): nil
        }
    }

    /// "88 skills, all on", "86 of 88 skills on", "No skills".
    static func skills(on: Int, installed: Int) -> String {
        guard installed > 0 else { return "No skills" }
        if on == installed { return installed == 1 ? "1 skill, on" : "\(installed) skills, all on" }
        return "\(on) of \(installed) skills on"
    }

    static func skills(count: Int) -> String {
        switch count {
        case 0: "No skills"
        case 1: "1 skill"
        default: "\(count) skills"
        }
    }

    // MARK: Service actions

    /// "Restart", "Stop", "Start".
    static func verb(_ action: GatewayAction) -> String {
        switch action {
        case .start: "Start"
        case .stop: "Stop"
        case .restart: "Restart"
        }
    }

    /// "Restarting…"
    static func inProgress(_ action: GatewayAction) -> String {
        switch action {
        case .start: "Starting…"
        case .stop: "Stopping…"
        case .restart: "Restarting…"
        }
    }

    /// "Restarted"
    static func done(_ action: GatewayAction) -> String {
        switch action {
        case .start: "Started"
        case .stop: "Stopped"
        case .restart: "Restarted"
        }
    }

    /// "Couldn’t restart"
    static func failed(_ action: GatewayAction) -> String {
        switch action {
        case .start: "Couldn’t start"
        case .stop: "Couldn’t stop"
        case .restart: "Couldn’t restart"
        }
    }

    static func tasks(_ count: Int) -> String {
        count == 1 ? "1 task" : "\(count) tasks"
    }

    // MARK: Channels

    /// Worth a place on the first screen: switched on, set up, or in trouble.
    static func leadsWith(_ channel: MessagingPlatform) -> Bool {
        channel.enabled || channel.configured || channel.hasProblem
    }

    /// The channels a phone screen leads with, in the Mac's order.
    static func leadingChannels(in list: MessagingPlatformList) -> [MessagingPlatform] {
        list.platforms.filter(leadsWith)
    }

    /// Names of the channels that are switched on, for sentences.
    static func switchedOnNames(in list: MessagingPlatformList?) -> [String] {
        (list?.platforms ?? []).filter(\.enabled).map(\.name)
    }

    /// Where unprompted messages go, in the most readable form available.
    static func homeChat(of channel: MessagingPlatform) -> String? {
        guard let home = channel.homeChannel else { return nil }
        return clean(home.name) ?? clean(home.chatID)
    }

    /// A masked setting value without the backend's wrapper: `«redacted:8642...2D1M»` → `8642…2D1M`.
    static func masked(_ redacted: String) -> String {
        var text = redacted.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("«"), text.hasSuffix("»") { text = String(text.dropFirst().dropLast()) }
        if let colon = text.firstIndex(of: ":"), text[..<colon].lowercased() == "redacted" {
            text = String(text[text.index(after: colon)...])
        }
        return text.replacingOccurrences(of: "...", with: "…")
    }

    // MARK: Text

    /// "Telegram", "Telegram and Slack", "Telegram, Slack and 2 more".
    static func list(_ names: [String], limit: Int = 3) -> String {
        guard names.count > 1 else { return names.first ?? "" }
        if names.count <= limit {
            return names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
        }
        let shown = names.prefix(limit - 1)
        return shown.joined(separator: ", ") + " and \(names.count - shown.count) more"
    }

    /// The text without surrounding whitespace, or nil when nothing is left.
    static func clean(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }

    /// `pending_restart` → "Pending restart", for a state this app has no words for yet.
    static func readable(state: String) -> String {
        let spaced = state.replacingOccurrences(of: "_", with: " ")
        return spaced.prefix(1).uppercased() + spaced.dropFirst()
    }
}

// MARK: - Service

/// A bot's service in words: the dot, the word, and one sentence of what it means.
nonisolated struct BotServiceWords: Hashable, Sendable {
    var dot: StatusDot.Status
    var word: String
    var sentence: String

    init(dot: StatusDot.Status, word: String, sentence: String) {
        self.dot = dot
        self.word = word
        self.sentence = sentence
    }

    /// The words while an action is on its way: "Restarting…".
    init(busyWith action: GatewayAction, note: String? = nil) {
        self.init(dot: .busy, word: BotWording.inProgress(action), sentence: note ?? "This usually takes a few seconds.")
    }

    /// - Parameters:
    ///   - isRunning: the bot's `gatewayRunning`, used until `status` has loaded.
    ///   - channels: the names of the channels the bot is switched on for.
    init(isRunning: Bool, status: BotServiceStatus?, channels: [String]) {
        let running = status?.isRunning ?? isRunning
        let places = channels.isEmpty ? nil : BotWording.list(channels)
        switch status?.state {
        case "starting" where !running:
            dot = .busy
            word = "Starting"
            sentence = "Coming up now. It will be back on its channels in a moment."
        case "draining":
            dot = .busy
            word = "Finishing up"
            sentence = "Letting work in progress finish before it restarts."
        case "startup_failed" where !running:
            dot = .error
            word = "Couldn’t start"
            sentence = BotWording.clean(status?.exitReason) ?? "The service stopped while starting. Try starting it again."
        case "degraded" where running:
            dot = .warn
            word = "Running with problems"
            sentence = BotWording.clean(status?.exitReason) ?? "The service is up but reports trouble. Restarting usually clears it."
        default:
            if running {
                dot = .ok
                word = "Running"
                sentence = places.map { "Answering on \($0)." } ?? "Up, with no channels switched on."
            } else {
                dot = .idle
                word = "Stopped"
                sentence = places.map { "Not answering on \($0) until you start it." }
                    ?? "Not answering on any channel until you start it."
            }
        }
    }
}

// MARK: - Channels

/// A channel's state in words.
nonisolated struct BotChannelWords: Hashable, Sendable {
    var dot: StatusDot.Status
    var word: String
    /// A sentence of explanation when the word alone is not enough.
    var explanation: String?

    init(_ channel: MessagingPlatform) {
        let error = BotWording.clean(channel.errorMessage)
        switch channel.state {
        case "connected":
            (dot, word, explanation) = (.ok, "Connected", nil)
        case "connecting":
            (dot, word, explanation) = (.busy, "Connecting", error)
        case "retrying":
            (dot, word) = (.warn, "Reconnecting")
            explanation = error ?? "The connection dropped and Hermes is trying again."
        case "disabled":
            (dot, word, explanation) = (.idle, "Off", nil)
        case "not_configured":
            (dot, word) = (.warn, "Not set up")
            explanation = "It is switched on but is missing settings it needs. Finish setting it up on your Mac."
        case "pending_restart":
            (dot, word) = (.warn, "Restart needed")
            explanation = "It is switched on, and connects the next time the bot’s service restarts."
        case "gateway_stopped":
            (dot, word) = (.idle, "Bot stopped")
            explanation = "It connects again when the bot’s service is started."
        case "paused":
            (dot, word, explanation) = (.idle, "Paused", error)
        case "startup_failed":
            (dot, word) = (.error, "Needs attention")
            explanation = error ?? "The bot’s service could not start."
        case "fatal", "unavailable", "error", "disconnected":
            (dot, word) = (.error, "Needs attention")
            explanation = error ?? "It could not connect."
        default:
            if channel.hasProblem {
                (dot, word, explanation) = (.error, "Needs attention", error)
            } else {
                dot = channel.enabled ? .warn : .idle
                word = BotWording.readable(state: channel.state)
                explanation = nil
            }
        }
        // An error reported alongside a quiet state still needs saying.
        if error != nil, dot == .ok || dot == .idle, channel.state != "gateway_stopped" {
            (dot, word, explanation) = (.error, "Needs attention", error)
        }
    }
}
