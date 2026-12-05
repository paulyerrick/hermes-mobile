#if DEBUG
import Foundation
import HermesKit
import SwiftUI

/// Launch routes for the System tab (DEBUG builds only), read from
/// `-debugTab system -debugRoute <route>`. Parts are separated by `/` and may be
/// combined in any order after the screen name:
///
///     (none)                         the root with live data
///     sample/<name>                  the root with made-up data: healthy, update, degraded,
///                                    stopped, busy, unreachable, stale
///     scroll/<points>                start the screen scrolled down by that many points
///     usage[/7|30|90][/cost]         the Usage screen, period and chart mode
///     usage/sample | usage/empty     Usage with made-up data (with costs) or none
///     usage/…/select/<n>             Usage with the nth day of the chart selected
///     usage/…/all                    Usage with the ranked lists expanded
///     logs[/<file>]                  the Logs screen on agent, errors, gateway, gui, desktop or update
///     logs/…/level/<warning|error>   with a level filter
///     logs/…/search/<text>           with a text filter
///     logs/sample | logs/none        Logs with made-up lines, or as if every log were empty
///     machine[/sample]               This Mac
///     logs/…/find                    Logs with the text filter's field open, as its button opens it
///     <screen>/root/<name>           the root's made-up data (as `sample/<name>`) beside an open screen
///     <screen>/then/<screen>         after a few seconds open the second screen in place of the
///                                    first, as a tap on another row does (`usage/then/logs/errors`)
///     <screen>/then/close            after a few seconds close what is open
///     sample/instances               the root with made-up data, and two made-up Macs in place of the paired
///                                    ones (`DebugInstances`): the Macs section lists Studio (in use) and
///                                    MacBook (offline), and the toolbar badge switches between them.
///                                    `-debugInstances sample-online` has both online, `sample-twins` names both "Mac".
///     sample/showcase[/<screen>…]    the set for pictures that are shown to other people (`SystemShowcase`),
///                                    on every screen at once: the root, and usage, logs or machine opened
///                                    from it. `sample/showcase/usage/30` is Usage over 30 days.
///
/// A screen route opens the same way in both layouts: pushed on the one stack, or
/// in the detail column beside the root.
///
/// While the showcase set is on, nothing on the tab comes from the paired Mac: not its
/// name, its address or its version, and no screen asks it for anything. It is on in any
/// launch whose route has `showcase` in it, whichever tab the route names, so one launch
/// shows the same made-up install on every tab.
nonisolated enum SystemDebug {
    static var parts: [String] {
        DebugLaunchOptions.tab == .system ? DebugLaunchOptions.routeParts : []
    }

    /// The part after `key`, e.g. `value(after: "level")` in `logs/errors/level/warning` is `warning`.
    static func value(after key: String) -> String? {
        guard let index = parts.firstIndex(of: key), parts.indices.contains(index + 1) else { return nil }
        return parts[index + 1]
    }

    static func has(_ part: String) -> Bool { parts.contains(part) }

    /// True while every System screen shows the showcase set instead of the paired Mac.
    static var isShowcase: Bool {
        DebugLaunchOptions.routeParts.contains { $0.contains("showcase") }
    }

    /// The screen that is open when the tab first appears.
    static var initialRoute: SystemRoute? {
        // A leading `sample/showcase` names the data, not a screen.
        let screens = parts.starts(with: ["sample", "showcase"]) ? parts.dropFirst(2) : parts[...]
        return route(in: screens.prefix { $0 != "then" })
    }

    /// What `…/then/…` asks for a few seconds later: another screen, or (`then/close`) none.
    static var followUp: (route: SystemRoute?, isAsked: Bool) {
        guard let index = parts.firstIndex(of: "then") else { return (nil, false) }
        return (route(in: parts[(index + 1)...]), true)
    }

    private static func route(in parts: ArraySlice<String>) -> SystemRoute? {
        switch parts.first {
        case "usage": .usage
        case "logs": .logs(parts.dropFirst().compactMap(LogFile.init(rawValue:)).first)
        case "machine": .machine
        default: nil
        }
    }

    /// `sample/<name>` on the root, or `root/<name>` beside an open screen.
    static var rootSample: String? {
        if isShowcase { return "showcase" }
        if let name = value(after: "root") { return name }
        guard initialRoute == nil else { return nil }
        return value(after: "sample")
    }

    static var scrollOffset: CGFloat? {
        value(after: "scroll").flatMap(Double.init).map { CGFloat($0) }
    }
}

extension View {
    /// Applies `-debugRoute …/scroll/<points>` once `isReady` (content is on screen).
    func systemDebugScroll(_ position: Binding<ScrollPosition>, isReady: Bool) -> some View {
        task(id: isReady) {
            guard isReady, let offset = SystemDebug.scrollOffset else { return }
            try? await Task.sleep(for: .milliseconds(400))
            position.wrappedValue.scrollTo(y: offset)
        }
    }
}

/// Made-up data for previews and the `sample` routes. Nothing here is the owner's.
nonisolated enum SystemSamples {
    // MARK: Snapshots

    static var healthy: SystemSnapshot {
        SystemSnapshot(
            status: decode(statusJSON()), machine: machine, model: model,
            update: decode(#"{"current_version": "0.23.5", "behind": 0, "update_available": false, "update_command": "hermes update"}"#),
            weekReport: usage(days: 7), machineCheckedAt: .now, detailsCheckedAt: .now)
    }

    static var updateAvailable: SystemSnapshot {
        var snapshot = healthy
        snapshot.update = decode(#"{"current_version": "0.23.5", "behind": 12, "update_available": true, "can_apply": true, "update_command": "hermes update"}"#)
        return snapshot
    }

    /// Telegram down with an error, the disk nearly full, and an update waiting.
    static var degraded: SystemSnapshot {
        var snapshot = updateAvailable
        snapshot.status = decode(statusJSON(
            telegram: #"{"state": "fatal", "error_code": "unauthorized", "error_message": "Telegram rejected the bot token (401 Unauthorized)", "needs_attention": true}"#,
            platformsOK: false,
            disk: #"{"pressure": "elevated", "total_mb": 488281, "free_mb": 2900, "used_percent": 99.4}"#))
        return snapshot
    }

    static var stopped: SystemSnapshot {
        var snapshot = healthy
        snapshot.status = decode(statusJSON(running: false, state: "stopped", exitReason: "Stopped by the user from the desktop app"))
        return snapshot
    }

    static var busy: SystemSnapshot {
        var snapshot = healthy
        snapshot.status = decode(statusJSON(activeAgents: 2, activeSessions: 3, serverErrors: 2))
        return snapshot
    }

    static func snapshot(named name: String) -> SystemSnapshot {
        switch name {
        case "showcase": SystemShowcase.snapshot
        case "update": updateAvailable
        case "degraded": degraded
        case "stopped": stopped
        case "busy": busy
        default: healthy
        }
    }

    static func statusJSON(
        running: Bool = true, state: String = "running", exitReason: String? = nil,
        telegram: String = #"{"state": "connected"}"#, platformsOK: Bool = true,
        disk: String = #"{"pressure": "ok", "total_mb": 488281, "free_mb": 312500, "used_percent": 36.0}"#,
        activeAgents: Int = 0, activeSessions: Int = 0, serverErrors: Int = 0
    ) -> String {
        let platforms = running
            ? #"{"telegram": \#(telegram), "webhook": {"state": "connected"}}"#
            : "{}"
        return #"""
        {
          "version": "0.23.5", "release_date": "2026.9.24",
          "gateway_running": \#(running), "gateway_state": "\#(state)",
          "gateway_exit_reason": \#(exitReason.map { "\"\($0)\"" } ?? "null"),
          "gateway_platforms": \#(platforms),
          "active_agents": \#(activeAgents), "active_sessions": \#(activeSessions),
          "components": {
            "gateway": {"status": "\#(running ? "ok" : "degraded")", "state": "\#(state)"},
            "dashboard": {"status": "\#(serverErrors == 0 ? "ok" : "degraded")", "recent_unhandled_errors": \#(serverErrors), "selftest": "ok"},
            "storage": {"status": "ok"},
            "platforms": {"status": "\#(platformsOK && running ? "ok" : "degraded")", "configured": 2, "connected": \#(platformsOK && running ? 2 : 1)}
          },
          "overall": "\#(running && platformsOK && serverErrors == 0 ? "ok" : "degraded")",
          "memory": {"pressure": "unknown"},
          "disk": \#(disk)
        }
        """#
    }

    static var model: ModelInfo {
        decode(#"{"model": "example-fast", "provider": "example-cloud", "effective_context_length": 1048576, "capabilities": {"supports_tools": true}}"#)
    }

    static var machine: SystemStats {
        decode(#"""
        {
          "os": "Darwin", "os_release": "24.0.0", "platform": "macOS-15.0-arm64-arm-64bit-Mach-O", "arch": "arm64",
          "hostname": "Example-Mac.local", "python_version": "3.13.0", "hermes_version": "0.23.5", "cpu_count": 10,
          "memory": {"total": 17179869184, "available": 6442450944, "used": 10737418240, "percent": 62.5},
          "disk": {"total": 512000000000, "used": 184320000000, "free": 327680000000, "percent": 36.0},
          "cpu_percent": 11.0, "load_avg": [1.82, 1.71, 1.65], "uptime_seconds": 1020378,
          "process": {"rss": 479084544, "num_threads": 53}
        }
        """#)
    }

    // MARK: Usage

    /// Thirty days of invented usage with real-looking spikes, quiet days and costs.
    static var usage: UsageReport { usage(days: 30) }

    static func usage(days: Int) -> UsageReport {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        var daily: [String] = []
        var totals = (input: 0, output: 0, cache: 0, cost: 0.0, threads: 0, calls: 0)
        for offset in stride(from: days, through: 0, by: -1) {
            // A fixed pattern, not random, so screenshots are repeatable.
            let wave = [3, 7, 2, 9, 4, 0, 1, 6, 12, 5, 8][offset % 11]
            guard wave > 0, let date = calendar.date(byAdding: .day, value: -offset, to: today) else { continue }
            let input = wave * 182_000 + offset * 3_100
            let output = wave * 21_500
            let cost = Double(wave) * 0.137 + (offset % 4 == 0 ? 0.004 : 0)
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            let day = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
            daily.append(#"{"day": "\#(day)", "input_tokens": \#(input), "output_tokens": \#(output), "cache_read_tokens": \#(input * 3), "estimated_cost": \#(cost), "sessions": \#(wave + 1), "api_calls": \#(wave * 14)}"#)
            totals.input += input
            totals.output += output
            totals.cache += input * 3
            totals.cost += cost
            totals.threads += wave + 1
            totals.calls += wave * 14
        }
        return decode(#"""
        {
          "period_days": \#(days),
          "daily": [\#(daily.joined(separator: ","))],
          "by_model": [
            {"model": "claude-sonnet-4.5", "input_tokens": \#(totals.input * 6 / 10), "output_tokens": \#(totals.output * 6 / 10), "estimated_cost": \#(totals.cost * 0.82), "sessions": \#(totals.threads * 5 / 10), "api_calls": \#(totals.calls * 6 / 10)},
            {"model": "example-fast", "input_tokens": \#(totals.input * 39 / 100), "output_tokens": \#(totals.output * 39 / 100), "estimated_cost": \#(totals.cost * 0.18), "sessions": \#(totals.threads * 4 / 10), "api_calls": \#(totals.calls * 39 / 100)},
            {"model": "qwen3:32b", "input_tokens": \#(totals.input / 100), "output_tokens": \#(totals.output / 100), "estimated_cost": 0.004, "sessions": 2, "api_calls": 5}
          ],
          "totals": {"total_input": \#(totals.input), "total_output": \#(totals.output), "total_cache_read": \#(totals.cache), "total_estimated_cost": \#(totals.cost), "total_sessions": \#(totals.threads), "total_api_calls": \#(totals.calls)},
          "skills": {"top_skills": [
            {"skill": "morning-brief", "total_count": 12, "percentage": 27.9, "last_used_at": \#(Date.now.timeIntervalSince1970 - 7200)},
            {"skill": "inbox-triage", "total_count": 7, "percentage": 16.3, "last_used_at": \#(Date.now.timeIntervalSince1970 - 90000)},
            {"skill": "a-skill-with-a-rather-long-name-to-wrap", "total_count": 6, "percentage": 14.0},
            {"skill": "meeting-notes", "total_count": 5, "percentage": 11.6},
            {"skill": "travel-planner", "total_count": 4, "percentage": 9.3},
            {"skill": "weekly-review", "total_count": 2, "percentage": 4.7},
            {"skill": "expense-report", "total_count": 2, "percentage": 4.7},
            {"skill": "reading-list", "total_count": 1, "percentage": 2.3}
          ]},
          "tools": [
            {"tool": "terminal", "count": 1896, "percentage": 30.6},
            {"tool": "web_search", "count": 574, "percentage": 9.3},
            {"tool": "mcp__calendar__CALENDAR_LIST_EVENTS", "count": 392, "percentage": 6.3},
            {"tool": "execute_code", "count": 361, "percentage": 5.8},
            {"tool": "read_file", "count": 300, "percentage": 4.8},
            {"tool": "browser_exec", "count": 93, "percentage": 1.5},
            {"tool": "patch", "count": 21, "percentage": 0.3}
          ]
        }
        """#)
    }

    static var emptyUsage: UsageReport {
        decode(#"{"period_days": 7, "daily": [], "by_model": [], "totals": {}, "skills": {"top_skills": []}, "tools": []}"#)
    }

    // MARK: Logs

    /// Five hundred invented lines in Hermes's log format: mostly routine, with a
    /// warning now and then and one error with a traceback near the end.
    static var logLines: [String] {
        var lines: [String] = []
        var clock = 9 * 3600
        func stamp() -> String {
            clock += 7
            return String(format: "2026-11-30 %02d:%02d:%02d,%03d", clock / 3600, clock / 60 % 60, clock % 60, (clock * 37) % 1000)
        }
        for index in 0..<488 {
            switch index % 41 {
            case 17:
                lines.append("\(stamp()) WARNING gateway.platforms.telegram: [telegram] send took 4.2s (slow network?) attempt=\(index % 3 + 1)\n")
            case 29:
                lines.append("\(stamp()) INFO agent.loop: turn finished tokens_in=\(1800 + index * 13) tokens_out=\(240 + index) tools=[\"web_search\", \"read_file\", \"terminal\"] model=example-fast session=sample-\(index) " + String(repeating: "detail=example ", count: 40) + "\n")
            default:
                lines.append("\(stamp()) INFO gateway.run: inbound message platform=telegram chat=sample-chat-\(index % 5) length=\(40 + index % 90)\n")
            }
        }
        lines.append("\(stamp()) ERROR agent.tools.web_search: search request failed after 3 attempts\n")
        lines.append("Traceback (most recent call last):\n")
        lines.append("  File \"/opt/hermes/agent/tools/web_search.py\", line 212, in run\n")
        lines.append("    response = await client.get(url, timeout=20)\n")
        lines.append("TimeoutError: the search provider did not answer in 20 seconds\n")
        for index in 0..<7 {
            lines.append("\(stamp()) INFO gateway.run: response ready platform=telegram time=\(index + 2).\(index)s api_calls=\(index + 1)\n")
        }
        return lines
    }

    // MARK: Decoding

    static func decode<T: Decodable>(_ json: String) -> T {
        do {
            return try HermesJSON.decode(T.self, from: json)
        } catch {
            fatalError("Bad System sample JSON: \(error)")
        }
    }
}
#else
import SwiftUI

extension View {
    /// Debug builds can start a screen scrolled down; release builds do nothing here.
    func systemDebugScroll(_ position: Binding<ScrollPosition>, isReady: Bool) -> some View { self }
}
#endif
