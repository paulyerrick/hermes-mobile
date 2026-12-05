import Foundation
import HermesKit

/// One calendar day of usage, ready to plot.
nonisolated struct SystemUsageDay: Identifiable, Hashable, Sendable {
    var id: Date { date }
    /// Midnight at the start of the day, in the phone's calendar.
    let date: Date
    var tokens = 0
    var cost = 0.0
    var threads = 0
    var requests = 0
}

/// A tool's name for a person, and where it comes from when that is another server.
nonisolated struct SystemToolName: Hashable, Sendable {
    let title: String
    /// The connected tool server (`composio`, `plaud`, …) for tools that are not built in.
    let source: String?
}

/// Turns a usage report into what the Usage screen shows.
nonisolated enum SystemUsageMath {
    /// One entry per calendar day from the start of the period through today.
    ///
    /// The backend only sends days that had activity, so quiet days are filled in
    /// with zeros: a gap in the chart should read as "nothing happened", not vanish.
    static func days(in report: UsageReport, today: Date = .now, calendar: Calendar = .current) -> [SystemUsageDay] {
        var byDate: [Date: SystemUsageDay] = [:]
        for row in report.daily {
            guard let date = localDay(row.day, calendar: calendar) else { continue }
            var day = byDate[date] ?? SystemUsageDay(date: date)
            day.tokens += row.totalTokens
            day.cost += row.estimatedCost
            day.threads += row.sessions
            day.requests += row.apiCalls
            byDate[date] = day
        }

        let now = calendar.startOfDay(for: today)
        let last = max(now, byDate.keys.max() ?? now)
        let span = min(max(report.periodDays, 1), 366)
        var first = calendar.date(byAdding: .day, value: -span, to: last) ?? last
        if let earliest = byDate.keys.min(), earliest < first { first = earliest }

        var days: [SystemUsageDay] = []
        var date = first
        while date <= last, days.count <= 400 {
            days.append(byDate[date] ?? SystemUsageDay(date: date))
            guard let next = calendar.date(byAdding: .day, value: 1, to: date) else { break }
            date = calendar.startOfDay(for: next)
        }
        return days
    }

    /// True when nothing at all was used in the report's period.
    static func isEmpty(_ report: UsageReport) -> Bool {
        let totals = report.totals
        return totals.sessions == 0 && totals.apiCalls == 0 && totals.inputTokens + totals.outputTokens == 0
            && report.daily.isEmpty && report.byModel.isEmpty
    }

    /// Reads `2026-11-23` as that calendar day on the phone.
    ///
    /// The backend groups usage by the Mac's local day, so the label is a date, not
    /// an instant: reading it as midnight UTC would show the day before anywhere
    /// west of Greenwich.
    static func localDay(_ text: String, calendar: Calendar = .current) -> Date? {
        let parts = text.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    /// `web_search` → "Web search"; `mcp__composio__COMPOSIO_SEARCH_TOOLS` → "Search tools" from composio.
    static func toolName(_ raw: String) -> SystemToolName {
        var name = raw
        var source: String?
        if raw.hasPrefix("mcp__") {
            let rest = raw.dropFirst("mcp__".count)
            if let split = rest.range(of: "__") {
                source = String(rest[..<split.lowerBound])
                name = String(rest[split.upperBound...])
            } else {
                name = String(rest)
            }
        }
        // Tool servers often repeat their own name in front of every tool.
        if let source, name.lowercased().hasPrefix(source.lowercased() + "_"), name.count > source.count + 1 {
            name = String(name.dropFirst(source.count + 1))
        }
        // SHOUTING_NAMES are lowered; names with their own casing keep it.
        if name == name.uppercased() { name = name.lowercased() }
        let spaced = name.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
            .trimmingCharacters(in: .whitespaces)
        guard let first = spaced.first else { return SystemToolName(title: raw, source: source) }
        return SystemToolName(title: first.uppercased() + spaced.dropFirst(), source: source)
    }
}
