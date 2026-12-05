import Foundation
import HermesKit

// The Bots tab's own small value types: where a link goes, and the few things
// it reads from the Mac that HermesKit has no model for.

/// A screen the Bots tab can push. Bots are addressed by their name on the Mac.
nonisolated enum BotsRoute: Hashable, Sendable {
    case bot(String)
    case persona(bot: String)
    case allChannels(bot: String)
    case channel(bot: String, id: String)
    /// The bot's one permanent conversation.
    case botChat(String)
    /// A fresh side chat with the bot. `id` tells two of them apart.
    case newChat(bot: String, id: UUID)
    /// One of the bot's other conversations.
    case thread(bot: String, session: SessionSummary)

    /// The bot the screen belongs to, when it is one bot's.
    var botName: String {
        switch self {
        case .bot(let name), .botChat(let name): name
        case .persona(let bot), .allChannels(let bot), .channel(let bot, _), .newChat(let bot, _), .thread(let bot, _): bot
        }
    }
}

/// What came of making a new bot.
nonisolated struct BotCreation: Sendable, Hashable {
    /// Its name on the Mac.
    var name: String
    /// Things Hermes said went less than perfectly while setting it up.
    var warnings: [String] = []
    /// True when the Mac has no model this bot can run yet, so it was not asked
    /// to introduce itself (that would only fail).
    var needsModel = false
    /// Hermes's own words about the missing model.
    var needsModelDetail: String?
    /// False when its title could not be saved (it can be set again from Edit).
    var titleSaved = true
}

/// How the attention marker on a bot's row reads.
nonisolated struct BotAttention: Sendable, Hashable {
    var title: String
}

/// What the Mac reports about one bot's background service.
nonisolated struct BotServiceStatus: Sendable, Hashable {
    var isRunning: Bool
    /// `running`, `stopped`, `starting`, `draining`, `startup_failed`, `degraded`, …
    var state: String?
    /// Why the service last exited, when it is not running and Hermes knows.
    var exitReason: String?
    /// Replies, scheduled jobs and helpers that a stop or restart would cut off.
    var tasksInProgress: Int
    /// Names of every bot carried by the same service. Two or more means a
    /// restart of one restarts them all.
    var sharedWith: [String]

    init(isRunning: Bool, state: String? = nil, exitReason: String? = nil, tasksInProgress: Int = 0, sharedWith: [String] = []) {
        self.isRunning = isRunning
        self.state = state
        self.exitReason = exitReason
        self.tasksInProgress = tasksInProgress
        self.sharedWith = sharedWith
    }
}

/// How a bot is equipped, from the `profiles.describe` call.
nonisolated struct BotSetup: Sendable, Hashable {
    var provider: String?
    var model: String?
    var skillsOn: Int
    var skillsInstalled: Int
}

/// What the Mac said after a channel was switched on or off.
nonisolated struct BotChannelChange: Sendable, Hashable {
    /// True when the running service applied the change by itself; false means
    /// it only takes effect at the next restart.
    var appliedNow: Bool
    /// The channel's state right after, when the service reported one.
    var state: String?
    /// The service's own reason when it could not apply the change.
    var detail: String?

    init(appliedNow: Bool, state: String? = nil, detail: String? = nil) {
        self.appliedNow = appliedNow
        self.state = state
        self.detail = detail
    }

    /// Reads the answer to `PUT /api/messaging/platforms/{id}`. Newer backends
    /// send `live`; older ones only `hot_served`.
    init(answer: JSONValue) {
        let live = answer["live"]
        appliedNow = live["applied"].boolValue ?? answer["hot_served"].boolValue ?? false
        state = live["state"].stringValue
        detail = live["detail"].stringValue.flatMap { $0.isEmpty ? nil : $0 }
    }
}

/// Sub-agents ("helpers") Hermes spins up to split a job.
nonisolated struct BotHelpersStatus: Sendable, Hashable {
    var workingCount: Int
    /// True while Hermes is told not to start new ones.
    var isPaused: Bool
}

/// Someone waiting to be let in, with the bot they asked.
nonisolated struct BotAccessRequest: Identifiable, Hashable, Sendable {
    var request: PairingRequest
    /// The name of the bot whose channel they messaged.
    var bot: String
    var requestedAt: Date

    var id: String { "\(bot)|\(request.id)" }

    /// Their name when the channel gave one, else the id they message from.
    var who: String {
        request.userName ?? (request.userID.isEmpty ? "Someone" : request.userID)
    }

    /// Older Hermes versions kept requests that can only be approved with the
    /// code the person was sent, which this app never sees.
    var canApproveHere: Bool { !request.requestID.isEmpty }
}

/// A short message under a section after an action: what happened, in words.
nonisolated struct BotNotice: Hashable, Sendable {
    nonisolated enum Tone: Sendable { case success, info, warning, error }
    var tone: Tone
    var title: String
    var message: String?
}

/// The Mac refused to stop a bot because work is in progress.
nonisolated struct BotStopRefusal: Hashable, Sendable {
    /// How many replies, jobs or helpers a stop would cut off.
    var count: Int
    /// One line per piece of work, in plain words.
    var tasks: [String]

    init(count: Int, tasks: [String]) {
        self.count = count
        self.tasks = tasks
    }

    /// Reads the 409 text of `POST /api/gateway/stop`, which looks like:
    ///
    ///     Refusing to stop the gateway: 2 live session(s) would be interrupted.
    ///       • chat turn 20261130_ab12 pid 411, running 2m 10s [model glm-5.3-flash]
    ///       • cron job 7f3a (Morning brief) in-process, running 40s
    ///       Let them finish, or interrupt them deliberately: …
    ///
    /// Returns nil for any other refusal, which is shown as the error it is.
    init?(conflictMessage: String) {
        let lines = conflictMessage.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        guard let first = lines.first, first.localizedCaseInsensitiveContains("live session") else { return nil }
        let bullets = lines.filter { $0.hasPrefix("•") }.map { String($0.dropFirst()).trimmingCharacters(in: .whitespaces) }
        let stated = first.split(separator: " ").compactMap { Int($0) }.first
        count = max(stated ?? 0, bullets.count, 1)
        tasks = bullets.map(Self.plainWords)
    }

    /// Turns one of Hermes's work lines into something a person would say.
    static func plainWords(_ line: String) -> String {
        let running = line.range(of: "running ").map { range -> String in
            let rest = line[range.upperBound...]
            return String(rest.prefix { $0 != "[" && $0 != "," }).trimmingCharacters(in: .whitespaces)
        }
        let bracketed = line.firstIndex(of: "[").flatMap { open -> String? in
            guard let close = line.lastIndex(of: "]"), close > open else { return nil }
            return String(line[line.index(after: open)..<close])
        }
        let quoted = line.firstIndex(of: "(").flatMap { open -> String? in
            guard let close = line[open...].firstIndex(of: ")") else { return nil }
            return String(line[line.index(after: open)..<close])
        }
        let duration = running.flatMap { $0.isEmpty ? nil : "running for \($0)" }

        let subject: String
        if line.hasPrefix("chat turn") {
            subject = "A reply in a thread"
        } else if line.hasPrefix("cron job") {
            subject = quoted.map { "Scheduled job “\($0)”" } ?? "A scheduled job"
        } else if line.hasPrefix("background delegation") {
            subject = bracketed.map { "A helper working on “\($0)”" } ?? "A helper"
        } else {
            return line
        }
        return [subject, duration].compactMap { $0 }.joined(separator: ", ")
    }
}

/// Cleans the tail of an action's output for showing on a phone.
nonisolated enum BotActionLog {
    /// The lines of the most recent run only (the log file keeps earlier runs
    /// above a `=== name started … ===` header), without color codes or blank
    /// edges, capped to the last `limit`.
    static func currentRun(_ lines: [String], limit: Int = 12) -> [String] {
        var cleaned = lines.map(stripColorCodes)
        if let header = cleaned.lastIndex(where: { $0.hasPrefix("=== ") && $0.contains(" started") }) {
            cleaned = Array(cleaned[(header + 1)...])
        }
        let trimmed = cleaned
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return Array(trimmed.suffix(limit))
    }

    static func stripColorCodes(_ line: String) -> String {
        line.replacing(/\u{1B}\[[0-9;?]*[A-Za-z]/, with: "")
    }
}
