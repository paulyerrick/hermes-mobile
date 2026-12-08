#if DEBUG
import Foundation
import HermesKit
import SwiftUI

/// The "showcase" data set for the System tab (`sample/showcase[/<screen>]`): a healthy
/// install on a Mac called Studio, for screenshots that are shown to other people.
///
/// Every System screen reads from here while the set is on (the root, At a glance,
/// Usage, Logs and This Mac), including the labels the real screens take from the paired
/// Mac: its name, its address and the Hermes version. Nothing is asked of a Mac. Days and
/// times are worked out from now, so the chart ends today and the logs end a moment ago.
nonisolated enum SystemShowcase {
    static let macName = "Studio"
    static let agentName = "Hermes Agent"
    /// A Tailscale-style placeholder address, as the connection section shows for a paired Mac.
    static let address = "100.64.0.10:9797"
    static let version = "0.23.5"
    private static let modelName = "hermes-4-70b"

    // MARK: The root

    static var snapshot: SystemSnapshot {
        SystemSnapshot(
            status: SystemSamples.decode(statusJSON), machine: machine,
            model: SystemSamples.decode(
                #"{"model": "\#(modelName)", "provider": "mlx", "effective_context_length": 131072, "capabilities": {"supports_tools": true}}"#),
            update: SystemSamples.decode(
                #"{"current_version": "\#(version)", "behind": 0, "update_available": false, "update_command": "hermes update"}"#),
            weekReport: usage(days: 7), machineCheckedAt: .now, detailsCheckedAt: .now)
    }

    /// Everything up, both channels connected, and two pieces of work under way:
    /// a reply in a thread and a scheduled job. (No count of active threads beside
    /// it: the two together do not fit one line of the root column.)
    private static let statusJSON = #"""
        {
          "version": "\#(version)", "release_date": "2026.9.24",
          "gateway_running": true, "gateway_state": "running", "gateway_exit_reason": null,
          "gateway_platforms": {"telegram": {"state": "connected"}, "webhook": {"state": "connected"}},
          "active_agents": 2, "active_sessions": 0,
          "components": {
            "gateway": {"status": "ok", "state": "running"},
            "dashboard": {"status": "ok", "recent_unhandled_errors": 0, "selftest": "ok"},
            "storage": {"status": "ok"},
            "platforms": {"status": "ok", "configured": 2, "connected": 2}
          },
          "overall": "ok",
          "memory": {"pressure": "unknown"},
          "disk": {"pressure": "ok", "total_mb": 1902788, "free_mb": 1122645, "used_percent": 41.0}
        }
        """#

    /// A Mac Studio with 16 cores, 128 GB of memory and a 2 TB disk, up for 23 days.
    static var machine: SystemStats {
        SystemSamples.decode(#"""
            {
              "os": "Darwin", "os_release": "25.2.0", "platform": "macOS-26.2-arm64-arm-64bit-Mach-O", "arch": "arm64",
              "hostname": "\#(macName)", "python_version": "3.13.9", "hermes_version": "\#(version)", "cpu_count": 16,
              "memory": {"total": 137438953472, "available": 50465865728, "used": 86973087744, "percent": 63.3},
              "disk": {"total": 1995218165760, "used": 818039447962, "free": 1177178717798, "percent": 41.0},
              "cpu_percent": 14.0, "load_avg": [2.31, 2.12, 1.96], "uptime_seconds": 2002860,
              "process": {"rss": 612368384, "num_threads": 47}
            }
            """#)
    }

    // MARK: Usage

    /// What a local model costs to run through Hermes's books: tokens, and no money.
    ///
    /// The days follow the working week (busy weekdays, quiet weekends) with a slower
    /// rise and fall over it, and today's bar grows through the day. Nothing is random,
    /// so the same day always draws the same chart.
    static func usage(days: Int, now: Date = .now) -> UsageReport {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        // How much of today's work is done: little at breakfast, all of it by evening.
        let hour = Double(calendar.component(.hour, from: now)) + Double(calendar.component(.minute, from: now)) / 60
        let shareOfToday = min(max((hour - 6) / 14, 0.08), 1)
        let byWeekday: [Int: Double] = [1: 0.21, 2: 1.14, 3: 1.0, 4: 1.26, 5: 0.93, 6: 0.82, 7: 0.3]
        let drift = [1.0, 0.84, 1.17, 0.93, 1.1, 0.88, 1.22, 0.97, 1.06, 0.8, 1.14]

        var daily: [String] = []
        var totals = (input: 0, output: 0, threads: 0, calls: 0)
        for offset in stride(from: days, through: 0, by: -1) {
            guard let date = calendar.date(byAdding: .day, value: -offset, to: today) else { continue }
            let dayNumber = Int((date.timeIntervalSinceReferenceDate / 86_400).rounded())
            var amount = (byWeekday[calendar.component(.weekday, from: date)] ?? 1) * drift[abs(dayNumber) % drift.count]
            if offset == 0 { amount *= shareOfToday }
            let input = Int(amount * 318_000)
            let output = Int(amount * 41_500)
            let threads = max(1, Int((amount * 9).rounded()))
            let calls = max(2, Int((amount * 46).rounded()))
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            let day = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
            daily.append(#"{"day": "\#(day)", "input_tokens": \#(input), "output_tokens": \#(output), "estimated_cost": 0, "sessions": \#(threads), "api_calls": \#(calls)}"#)
            totals.input += input
            totals.output += output
            totals.threads += threads
            totals.calls += calls
        }

        // Skills and tools in proportion to the period: (name, uses in a week, minutes since last used).
        let scale = Double(days) / 7
        let skills: [(String, Double, Double)] = [
            ("email-triage", 31, 2), ("meeting-notes", 17, 130), ("invoice-chaser", 12, 1460), ("ledger-entry", 11, 17),
            ("trip-planner", 9, 4300), ("restaurant-finder", 8, 4), ("calendar-prep", 7, 46), ("standup-digest", 5, 1430),
            ("web-research", 5, 5), ("receipt-filer", 4, 17),
        ]
        let skillTotal = skills.map(\.1).reduce(0, +) * 1.08
        let skillRows = skills.map { name, uses, minutesAgo in
            #"{"skill": "\#(name)", "total_count": \#(Int((uses * scale).rounded())), "percentage": \#(uses / skillTotal * 100), "last_used_at": \#(now.timeIntervalSince1970 - minutesAgo * 60)}"#
        }
        let tools: [(String, Double)] = [
            ("mcp__mail__MAIL_SEARCH", 212), ("read_file", 174), ("mcp__calendar__CALENDAR_LIST_EVENTS", 131), ("web_search", 96),
            ("write_file", 71), ("terminal", 58), ("mcp__stripe__list_payouts", 37), ("mcp__maps__MAPS_SEARCH_PLACES", 22),
        ]
        let toolTotal = tools.map(\.1).reduce(0, +) * 1.06
        let toolRows = tools.map { name, calls in
            #"{"tool": "\#(name)", "count": \#(Int((calls * scale).rounded())), "percentage": \#(calls / toolTotal * 100)}"#
        }

        return SystemSamples.decode(#"""
            {
              "period_days": \#(days),
              "daily": [\#(daily.joined(separator: ","))],
              "by_model": [
                {"model": "\#(modelName)", "input_tokens": \#(totals.input), "output_tokens": \#(totals.output), "estimated_cost": 0, "sessions": \#(totals.threads), "api_calls": \#(totals.calls)}
              ],
              "totals": {"total_input": \#(totals.input), "total_output": \#(totals.output), "total_cache_read": 0, "total_estimated_cost": 0, "total_sessions": \#(totals.threads), "total_api_calls": \#(totals.calls)},
              "skills": {"top_skills": [\#(skillRows.joined(separator: ","))]},
              "tools": [\#(toolRows.joined(separator: ","))]
            }
            """#)
    }

    // MARK: Logs

    /// The logs that have something in them. No errors log: nothing has gone wrong.
    static let logFiles: [LogFile] = [.agent, .gateway]

    /// An ordinary morning in Hermes's log format, ending a moment ago. Every line is routine.
    static func logLines(_ file: LogFile, now: Date = .now) -> [String] {
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let messages = file == .agent ? agentLog : serviceLog
        // Oldest first, a few minutes apart, the last one seconds ago.
        return messages.enumerated().map { index, message in
            let stepsBack = Double(messages.count - 1 - index)
            let date = now.addingTimeInterval(-(stepsBack * 213 + (stepsBack == 0 ? 6 : 31)))
            return "\(stamp.string(from: date)),\(String(format: "%03d", (index * 277 + 41) % 1000)) INFO \(message)\n"
        }
    }

    // Nothing in these names a time of day or a date, so they read true whenever they are shown.
    private static let serviceLog: [String] = [
        "gateway.run: inbound message platform=telegram chat=Home length=37",
        "gateway.run: response ready platform=telegram time=4.8s api_calls=2",
        "gateway.platforms.telegram: sent message chat=Home length=148",
        "gateway.platforms.webhook: accepted POST /webhooks/contact-form",
        "gateway.run: response ready platform=webhook time=8.6s api_calls=3",
        "gateway.platforms.telegram: sent message chat=Home length=534",
        "gateway.run: inbound message platform=telegram chat=Home length=112",
        "gateway.run: response ready platform=telegram time=12.4s api_calls=6",
        "gateway.platforms.telegram: sent message chat=Home length=1104",
        "gateway.platforms.webhook: accepted POST /webhooks/stripe-payments event=charge.succeeded",
        "gateway.run: response ready platform=webhook time=11.2s api_calls=4",
        "gateway.platforms.telegram: sent message chat=Home length=203",
        "gateway.run: inbound message platform=telegram chat=Home length=58",
        "gateway.run: response ready platform=telegram time=6.1s api_calls=3",
        "gateway.platforms.telegram: sent message chat=Home length=412",
        "gateway.platforms.webhook: accepted POST /webhooks/stripe-payments event=charge.succeeded",
        "gateway.run: response ready platform=webhook time=9.7s api_calls=4",
        "gateway.platforms.telegram: sent message chat=Home length=188",
        "gateway.run: inbound message platform=telegram chat=Home length=96",
        "gateway.run: response ready platform=telegram time=9.3s api_calls=5",
        "gateway.platforms.telegram: sent message chat=Home length=688",
        "gateway.cron: job started name=\"Inbox triage\"",
        "gateway.run: inbound message platform=telegram chat=Home length=64",
    ]

    private static let agentLog: [String] = [
        "agent.memory: read 9 facts and 5 notes",
        "agent.loop: turn finished tokens_in=3310 tokens_out=148 tools=[] model=hermes-4-70b",
        "agent.skills: loaded reply-drafts, brand-voice",
        "agent.tools.mcp: mail.search returned 4 messages",
        "agent.loop: turn finished tokens_in=5180 tokens_out=388 tools=[\"mail\"] model=hermes-4-70b",
        "agent.skills: loaded calendar-prep, meeting-notes",
        "agent.tools.mcp: calendar.list_events returned 6 events",
        "agent.loop: turn finished tokens_in=9870 tokens_out=731 tools=[\"calendar\", \"read_file\"] model=hermes-4-70b",
        "agent.skills: loaded ledger-entry",
        "agent.tools.mcp: stripe.list_payouts returned 2 payouts",
        "agent.loop: turn finished tokens_in=6240 tokens_out=212 tools=[\"stripe\", \"write_file\"] model=hermes-4-70b",
        "agent.skills: loaded web-research",
        "agent.tools.web_search: 4 queries, 31 results",
        "agent.loop: turn finished tokens_in=14620 tokens_out=842 tools=[\"web_search\", \"read_file\"] model=hermes-4-70b",
        "agent.skills: loaded ledger-entry",
        "agent.tools.mcp: stripe.list_payouts returned 1 payout",
        "agent.loop: turn finished tokens_in=5910 tokens_out=196 tools=[\"stripe\", \"write_file\"] model=hermes-4-70b",
        "agent.skills: loaded restaurant-finder",
        "agent.tools.mcp: maps.search_places returned 12 places",
        "agent.tools.web_search: 3 queries, 21 results",
        "agent.skills: loaded email-triage, receipt-filer",
        "agent.tools.mcp: mail.search returned 9 messages",
        "agent.tools.files: filed 2 receipts",
    ]
}

/// Stands in for the shell's `ConnectionSummaryView` while the showcase set is on: the
/// same rows, about the made-up Mac. The real one shows the paired Mac's name and address,
/// and its button really disconnects; this one asks the same question and then does nothing.
struct SystemShowcaseConnection: View {
    @State private var confirmsUnpair = false

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            SectionHeader("This connection")
            KeyValueRow("Machine", value: SystemShowcase.macName)
            Hairline()
            KeyValueRow("Status") {
                PortalStatusChip(text: "ONLINE", tone: .online, showsDot: true)
            }
            Hairline()
            KeyValueRow("Address", value: SystemShowcase.address, monospaced: true)
            Hairline()
            KeyValueRow("Hermes", value: "Version \(SystemShowcase.version)")
            Button("Disconnect this machine", role: .destructive) {
                confirmsUnpair = true
            }
            .buttonStyle(.hermesSecondary)
            .padding(.top, Spacing.md)
            .confirmationDialog("Disconnect \(SystemShowcase.macName)?", isPresented: $confirmsUnpair, titleVisibility: .visible) {
                Button("Disconnect", role: .destructive) {}
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Hermes keeps running on that machine. To use it from this iPhone again, scan a new pairing code.")
            }
        }
    }
}
#endif
