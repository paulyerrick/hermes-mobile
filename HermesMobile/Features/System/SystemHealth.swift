import Foundation
import HermesKit

/// The verdict on a snapshot, in words: what is wrong (if anything) and one
/// line per part of the install. Pure logic; the root screen only lays it out.
nonisolated struct SystemHealth: Hashable, Sendable {
    /// Something the owner should know about, with what to do.
    struct Issue: Identifiable, Hashable, Sendable {
        enum Severity: Int, Hashable, Sendable {
            case warning, error
        }

        /// Where the owner can act on the issue from the phone.
        enum Remedy: Hashable, Sendable {
            case openBots
            case openLog(LogFile)

            var title: String {
                switch self {
                case .openBots: "Go to Bots"
                case .openLog(let file): "Open the \(SystemLogName.title(file).lowercased()) log"
                }
            }
        }

        let id: String
        var severity: Severity
        var title: String
        var message: String
        var remedy: Remedy?
    }

    /// One row of the status list: a part of the install, its state and the words for it.
    struct Line: Identifiable, Hashable, Sendable {
        let id: String
        var name: String
        var status: StatusDot.Status
        var words: String
    }

    /// Most serious first. Empty when everything is fine.
    private(set) var issues: [Issue] = []
    private(set) var lines: [Line] = []

    var isAllClear: Bool { issues.isEmpty }

    init(_ snapshot: SystemSnapshot) {
        let status = snapshot.status
        addService(status)
        let serviceIsUp = status.gatewayRunning
        if serviceIsUp { addChannels(status) }
        addStorage(status)
        addServer(status)
        addMemory(status.memory, machine: snapshot.machine)
        addDisk(status.disk, machine: snapshot.machine)
        addWorkInProgress(status)
        addUnexplained(status, serviceIsUp: serviceIsUp)
        // Stable: equally serious issues keep the order they were found in.
        issues = issues.enumerated()
            .sorted { ($0.element.severity.rawValue, -$0.offset) > ($1.element.severity.rawValue, -$1.offset) }
            .map(\.element)
    }

    // MARK: The service that keeps the bots online

    private mutating func addService(_ status: SystemStatus) {
        let state = (status.gatewayState ?? (status.gatewayRunning ? "running" : "stopped")).lowercased()
        let reason = status.gatewayExitReason.map(Self.sentence)

        func line(_ dot: StatusDot.Status, _ words: String) {
            lines.append(Line(id: "service", name: "Bot service", status: dot, words: words))
        }

        switch (status.gatewayRunning, state) {
        case (_, "startup_failed"):
            line(.error, "Couldn’t start")
            issues.append(Issue(
                id: "service", severity: .error, title: "The bot service couldn’t start",
                message: [
                    reason.map { "Hermes reports: \($0)" },
                    "Your bots are offline until it starts. Try starting it again from the Bots tab.",
                ].sentences(),
                remedy: .openBots))
        case (_, "starting"):
            line(.busy, "Starting")
            issues.append(Issue(
                id: "service", severity: .warning, title: "The bot service is starting",
                message: "Your bots should be back in a moment."))
        case (false, _):
            line(.error, "Stopped")
            issues.append(Issue(
                id: "service", severity: .error, title: "The bot service is stopped",
                message: [
                    "Your bots are offline: messages go unanswered and scheduled jobs won’t run.",
                    reason.map { "Hermes reports: \($0)" },
                    "Start it again from the Bots tab.",
                ].sentences(),
                remedy: .openBots))
        case (true, "running"):
            line(.ok, "Running")
        case (true, "draining"):
            line(.busy, "Finishing work before a restart")
        case (true, "degraded"):
            line(.warn, "Running with problems")
            issues.append(Issue(
                id: "service", severity: .warning, title: "The bot service is running with problems",
                message: [
                    reason.map { "Hermes reports: \($0)" } ?? "Part of the service isn’t working properly.",
                    "Restarting it from the Bots tab usually clears this.",
                ].sentences(),
                remedy: .openBots))
        case (true, _):
            line(.warn, Self.words(forState: state))
        }
    }

    // MARK: Channels

    private mutating func addChannels(_ status: SystemStatus) {
        // `disabled` marks a channel this bot deliberately leaves to another; it is not a fault.
        let channels = status.platforms
            .filter { $0.state.lowercased() != "disabled" }
            .map { (platform: $0, channel: SystemChannelName($0.id)) }
            .sorted { $0.channel.name.localizedStandardCompare($1.channel.name) == .orderedAscending }
        for (platform, channel) in channels {
            let state = platform.state.lowercased()
            let reported = platform.errorMessage.map { "Hermes reports: \(Self.sentence($0))" }
            let id = "channel.\(platform.id)"

            func line(_ dot: StatusDot.Status, _ words: String) {
                lines.append(Line(id: id, name: channel.name, status: dot, words: words))
            }

            switch state {
            case "connected", "running", "ok":
                line(.ok, "Connected")
            case "connecting", "starting":
                line(.busy, "Connecting")
                issues.append(Issue(
                    id: id, severity: .warning, title: "\(channel.name) \(channel.verb) connecting",
                    message: "It should be ready in a moment."))
            case "retrying", "reconnecting":
                line(platform.needsAttention ? .error : .warn, platform.needsAttention ? "Can’t connect" : "Reconnecting")
                issues.append(Issue(
                    id: id, severity: platform.needsAttention ? .error : .warning,
                    title: platform.needsAttention
                        ? "\(channel.name) can’t connect" : "\(channel.name) \(channel.verb) reconnecting",
                    message: [
                        reported,
                        platform.needsAttention
                            ? "Hermes keeps trying, but this needs you: check the channel’s settings on the Mac, then restart the bot service from the Bots tab."
                            : "Hermes is retrying on its own. Messages there may be delayed until it’s back.",
                    ].sentences(),
                    remedy: platform.needsAttention ? .openBots : nil))
            case "fatal", "error", "failed", "disconnected", "startup_failed", "stopped":
                line(.error, "Disconnected")
                issues.append(Issue(
                    id: id, severity: .error, title: "\(channel.name) \(channel.verb) disconnected",
                    message: [
                        reported ?? "Hermes lost its connection, so messages there go unanswered.",
                        "Restarting the bot service from the Bots tab reconnects it. If it fails again, check the channel’s settings on the Mac.",
                    ].sentences(),
                    remedy: .openBots))
            default:
                line(.warn, Self.words(forState: state))
                issues.append(Issue(
                    id: id, severity: .warning, title: "\(channel.name) \(channel.verb == "are" ? "need" : "needs") attention",
                    message: [
                        reported ?? "Hermes describes it as “\(Self.words(forState: state).lowercased())”.",
                        "If messages there aren’t being answered, restart the bot service from the Bots tab.",
                    ].sentences(),
                    remedy: .openBots))
            }
        }
    }

    // MARK: Hermes's own storage and server

    private mutating func addStorage(_ status: SystemStatus) {
        guard let storage = status.components.first(where: { $0.name == "storage" }) else { return }
        if storage.isOK {
            lines.append(Line(id: "storage", name: "Thread storage", status: .ok, words: "Healthy"))
            return
        }
        let isDamaged = storage.detail["reason"].stringValue == "corrupt"
        lines.append(Line(id: "storage", name: "Thread storage", status: .error, words: isDamaged ? "Damaged" : "Not responding"))
        issues.append(Issue(
            id: "storage", severity: .error,
            title: isDamaged ? "Hermes’s thread storage is damaged" : "Hermes’s thread storage isn’t responding",
            message: isDamaged
                ? "Threads may not load or save. On the Mac, run “hermes doctor” to check and repair it."
                : "Threads may not load or save right now. If this doesn’t clear in a minute, run “hermes doctor” on the Mac.",
            remedy: .openLog(.errors)))
    }

    /// The Hermes program on the Mac that the desktop app and this phone talk to.
    /// It only gets a row when it has something to report: if it were down, nothing would load at all.
    private mutating func addServer(_ status: SystemStatus) {
        guard let server = status.components.first(where: { $0.name == "dashboard" }), !server.isOK else { return }
        let errors = server.detail["recent_unhandled_errors"].intValue ?? 0
        let words = errors > 0 ? SystemFormat.counted(errors, "recent error", "recent errors") : "Self-check failing"
        lines.append(Line(id: "server", name: "App server", status: .warn, words: words))
        issues.append(Issue(
            id: "server", severity: .warning,
            title: errors > 0
                ? "Hermes hit \(SystemFormat.counted(errors, "error", "errors")) in the last 5 minutes"
                : "Hermes’s self-check is failing",
            message: "Some requests to Hermes on the Mac failed. This often clears by itself; the errors log shows what went wrong.",
            remedy: .openLog(.errors)))
    }

    // MARK: The Mac

    private mutating func addMemory(_ memory: MemoryPressure?, machine: SystemStats?) {
        let megabyte = 1_048_576.0
        let total = machine?.memoryTotalBytes ?? memory?.systemTotalMB.map { $0 * megabyte }
        let available = machine?.memoryAvailableBytes ?? memory?.systemAvailableMB.map { $0 * megabyte }
        guard let total, let available, total > 0 else { return }

        let reported = SystemPressure(memory?.pressure)
        let pressure = reported ?? .memory(availableBytes: available, totalBytes: total)
        let used = SystemFormat.percent((1 - available / total) * 100)
        // Hermes's own verdict can be an error; one worked out here from the numbers stays a warning.
        let isError = pressure == .critical && reported != nil
        lines.append(Line(
            id: "memory", name: "Memory", status: pressure == .ok ? .ok : (isError ? .error : .warn),
            words: "\(used) used, \(SystemFormat.memory(bytes: available)) free"))

        guard pressure != .ok else { return }
        issues.append(Issue(
            id: "memory", severity: isError ? .error : .warning,
            title: pressure == .critical ? "The Mac is almost out of memory" : "The Mac is running low on memory",
            message: "Only \(SystemFormat.memory(bytes: available)) of \(SystemFormat.memory(bytes: total)) is available. "
                + "Replies can slow down or fail. Quitting apps you aren’t using on the Mac helps."))
    }

    private mutating func addDisk(_ disk: DiskPressure?, machine: SystemStats?) {
        let megabyte = 1_048_576.0
        let total = disk?.totalMB.map { $0 * megabyte } ?? machine?.diskTotalBytes
        let free = disk?.freeMB.map { $0 * megabyte } ?? machine?.diskFreeBytes
        guard let total, let free, total > 0 else { return }

        let pressure = SystemPressure(disk?.pressure) ?? .disk(freeBytes: free, totalBytes: total)
        let usedPercent = disk?.usedPercent ?? machine?.diskPercent ?? (1 - free / total) * 100
        lines.append(Line(
            id: "disk", name: "Disk", status: pressure.dot,
            words: "\(SystemFormat.percent(usedPercent)) used, \(SystemFormat.disk(bytes: free)) free"))

        guard pressure != .ok else { return }
        issues.append(Issue(
            id: "disk", severity: pressure == .critical ? .error : .warning,
            title: pressure == .critical ? "The Mac’s disk is almost full" : "The Mac’s disk is getting full",
            message: "Only \(SystemFormat.disk(bytes: free)) of \(SystemFormat.disk(bytes: total)) is free. "
                + "Hermes may fail to save threads, memories and logs. Free up space on the Mac."))
    }

    // MARK: Work in progress

    private mutating func addWorkInProgress(_ status: SystemStatus) {
        let working = status.activeAgents > 0
            ? "Working on \(SystemFormat.counted(status.activeAgents, "task", "tasks"))" : nil
        // The backend counts a thread as active when it was last touched within five minutes.
        let recent = status.activeSessions > 0
            ? "\(SystemFormat.counted(status.activeSessions, "thread", "threads")) active" : nil
        let words = [working, recent].compactMap(\.self).joined(separator: ", ")
        lines.append(Line(
            id: "work", name: "Right now", status: working != nil ? .busy : .idle,
            words: words.isEmpty ? "Nothing in progress" : words))
    }

    // MARK: Anything the rules above did not explain

    private mutating func addUnexplained(_ status: SystemStatus, serviceIsUp: Bool) {
        let explained = Set(issues.map(\.id))

        if serviceIsUp, !explained.contains(where: { $0.hasPrefix("channel.") }),
           let channels = status.components.first(where: { $0.name == "platforms" }), !channels.isOK {
            let connected = channels.detail["connected"].intValue
            let configured = channels.detail["configured"].intValue
            let count = if let connected, let configured { "Only \(connected) of \(configured) are connected. " } else { "" }
            issues.append(Issue(
                id: "channels", severity: .warning, title: "Some channels aren’t connected",
                message: count + "Restarting the bot service from the Bots tab reconnects them.",
                remedy: .openBots))
        }

        let known: Set<String> = ["gateway", "dashboard", "storage", "platforms"]
        for component in status.components where !known.contains(component.name) && !component.isOK {
            let name = Self.words(forState: component.name)
            lines.append(Line(id: "component.\(component.name)", name: name, status: .warn, words: Self.words(forState: component.status)))
            issues.append(Issue(
                id: "component.\(component.name)", severity: .warning, title: "\(name) needs attention",
                message: "Hermes reports it as \(Self.words(forState: component.status).lowercased()). The errors log may say why.",
                remedy: .openLog(.errors)))
        }

        if issues.isEmpty, !status.isHealthy {
            issues.append(Issue(
                id: "overall", severity: .warning, title: "Hermes reports a problem",
                message: "It didn’t say which part. The errors log may show what went wrong.",
                remedy: .openLog(.errors)))
        }
    }

    // MARK: Words

    /// `startup_failed` → "Startup failed".
    static func words(forState raw: String) -> String {
        let spaced = raw.replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespaces)
        guard let first = spaced.first else { return "Unknown" }
        return first.uppercased() + spaced.dropFirst()
    }

    /// Ends a message from Hermes with a full stop so the next sentence can follow it.
    static func sentence(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = trimmed.last else { return trimmed }
        return ".!?".contains(last) ? trimmed : trimmed + "."
    }
}

private extension Array where Element == String? {
    /// The sentences that are present, separated by a space.
    nonisolated func sentences() -> String {
        compactMap(\.self).joined(separator: " ")
    }
}

/// How squeezed memory or disk is, in the backend's own three steps.
nonisolated enum SystemPressure: Hashable, Sendable {
    case ok, elevated, critical

    /// From the backend's verdict. Nil when it has none (`unknown`), so the caller
    /// can judge from the numbers instead.
    init?(_ raw: String?) {
        switch raw?.lowercased() {
        case "ok", "normal": self = .ok
        case "elevated", "warning", "warn", "high": self = .elevated
        case "critical", "severe": self = .critical
        default: return nil
        }
    }

    // The two rules below are Hermes's own (gateway/memory_status.py and
    // gateway/disk_status.py), for when its status has no verdict of its own
    // (`unknown`) but the Mac's numbers are known.

    /// Critical when under 5% of memory (or under 64 MB) is available.
    ///
    /// Hermes also has a milder step at 15%, written for Linux. A Mac keeps its
    /// memory full on purpose and sits under that all day when busy, so applying
    /// it here would raise a warning for an ordinary afternoon. Only the critical
    /// step is used.
    static func memory(availableBytes: Double, totalBytes: Double) -> SystemPressure {
        let megabytes = availableBytes / 1_048_576
        return megabytes < 64 || availableBytes / totalBytes < 0.05 ? .critical : .ok
    }

    /// Percent alone misleads on a big disk, so it only counts when little room is left too.
    static func disk(freeBytes: Double, totalBytes: Double) -> SystemPressure {
        let freeMegabytes = freeBytes / 1_048_576
        let usedPercent = (1 - freeBytes / totalBytes) * 100
        if freeMegabytes < 256 || (usedPercent >= 95 && freeMegabytes < 1024) { return .critical }
        if freeMegabytes < 512 || (usedPercent >= 85 && freeMegabytes < 4096) { return .elevated }
        return .ok
    }

    var dot: StatusDot.Status {
        switch self {
        case .ok: .ok
        case .elevated: .warn
        case .critical: .error
        }
    }
}

/// What the owner calls a channel, from the id Hermes uses for it.
nonisolated struct SystemChannelName: Hashable, Sendable {
    let name: String
    /// "is" or "are", so sentences read naturally ("Webhooks are…").
    let verb: String

    /// `telegram` → Telegram, `sendblue` → iMessage, `work:slack` → Slack (work).
    init(_ id: String) {
        let parts = id.split(separator: ":", maxSplits: 1).map(String.init)
        let platform = parts.last ?? id
        let isWebhook = platform.lowercased() == "webhook"
        let base = isWebhook ? "Webhooks" : ThreadSource(platform).title
        name = parts.count == 2 ? "\(base) (\(parts[0]))" : base
        verb = isWebhook ? "are" : "is"
    }
}
