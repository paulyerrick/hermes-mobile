import Foundation
import HermesKit

/// The sections of the thread list, in display order.
nonisolated enum ThreadListGroup: Int, CaseIterable, Hashable, Sendable {
    case pinned, today, yesterday, previousWeek, earlier

    var title: String {
        switch self {
        case .pinned: "Pinned"
        case .today: "Today"
        case .yesterday: "Yesterday"
        case .previousWeek: "Previous 7 days"
        case .earlier: "Earlier"
        }
    }
}

nonisolated struct ThreadListSection: Identifiable, Hashable, Sendable {
    let group: ThreadListGroup
    var threads: [SessionSummary]

    var id: ThreadListGroup { group }
}

nonisolated enum ThreadListGrouping {
    /// Pinned threads first, then everything else by when it was last active, newest first.
    static func sections(for threads: [SessionSummary], now: Date = .now, calendar: Calendar = .current) -> [ThreadListSection] {
        let newestFirst = threads.enumerated().sorted { left, right in
            let leftDate = left.element.sortDate ?? .distantPast
            let rightDate = right.element.sortDate ?? .distantPast
            // Equal dates keep the backend's order.
            return leftDate == rightDate ? left.offset < right.offset : leftDate > rightDate
        }.map(\.element)

        var buckets: [ThreadListGroup: [SessionSummary]] = [:]
        for thread in newestFirst {
            let group = thread.pinned ? .pinned : group(for: thread.sortDate, now: now, calendar: calendar)
            buckets[group, default: []].append(thread)
        }
        return ThreadListGroup.allCases.compactMap { group in
            buckets[group].map { ThreadListSection(group: group, threads: $0) }
        }
    }

    /// Threads split by the Mac they came from, each Mac's in sections as above.
    /// A row not marked with a Mac counts as `unmarked`'s (the active one).
    static func sectionsByMac(
        for threads: [SessionSummary], unmarked: UUID?, now: Date = .now, calendar: Calendar = .current
    ) -> [UUID?: [ThreadListSection]] {
        Dictionary(grouping: threads) { $0.instanceID ?? unmarked }
            .mapValues { sections(for: $0, now: now, calendar: calendar) }
    }

    static func group(for date: Date?, now: Date = .now, calendar: Calendar = .current) -> ThreadListGroup {
        guard let date else { return .earlier }
        let today = calendar.startOfDay(for: now)
        if date >= today { return .today }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: today), date >= yesterday { return .yesterday }
        if let weekAgo = calendar.date(byAdding: .day, value: -7, to: today), date >= weekAgo { return .previousWeek }
        return .earlier
    }
}

// MARK: - Identity

/// A thread is one Mac's: two Macs could in principle use the same id.
nonisolated struct ThreadKey: Hashable, Sendable {
    var instanceID: UUID?
    var id: String
}

extension SessionSummary {
    nonisolated var threadKey: ThreadKey { ThreadKey(instanceID: instanceID, id: id) }

    /// The same thread on the same Mac (any of its fields may have changed).
    nonisolated func isSameThread(as other: SessionSummary) -> Bool {
        id == other.id && instanceID == other.instanceID
    }
}

// MARK: - Filter

/// What the list is narrowed to.
nonisolated struct ThreadListFilter: Hashable, Sendable {
    /// Only threads that started here; nil shows them all.
    var source: ThreadSource?
    var includesArchived = false
    /// Runs of scheduled jobs. Left out of "All threads" unless asked for: on a
    /// busy install they outnumber conversations several times over. Choosing
    /// "Scheduled" as the origin shows them regardless.
    var includesScheduledRuns = false

    var isDefault: Bool { source == nil && !includesArchived && !includesScheduledRuns }

    /// True when the list is leaving scheduled runs out.
    var hidesScheduledRuns: Bool { source == nil && !includesScheduledRuns }

    func matches(_ thread: SessionSummary) -> Bool {
        // Hermes's own bookkeeping threads (a bot's chat, say); the desktop app hides them too.
        if thread.hidden { return false }
        if !includesArchived, thread.archived { return false }
        if let source { return ThreadSource(thread.source) == source }
        if !includesScheduledRuns, ThreadSource(thread.source) == .cron { return false }
        return true
    }
}

/// One entry of the "started from" menu.
nonisolated struct ThreadSourceOption: Identifiable, Hashable, Sendable {
    let source: ThreadSource
    /// How many threads started there, when the backend has said.
    var count: Int?

    var id: ThreadSource { source }
}

/// The places a thread can start, as the backend names them.
nonisolated enum ThreadSourceCatalog {
    /// Every origin this app knows, in menu order, with the raw values the backend stores for it.
    static let known: [(source: ThreadSource, raw: [String])] = [
        (.telegram, ["telegram"]),
        (.sendblue, ["sendblue", "bluebubbles", "photon", "imessage"]),
        (.whatsapp, ["whatsapp", "whatsapp_cloud"]),
        (.discord, ["discord"]),
        (.slack, ["slack"]),
        (.email, ["email"]),
        (.sms, ["sms"]),
        (.desktop, ["gui", "desktop"]),
        (.terminal, ["tui"]),
        (.local, ["local", "cli"]),
        (.cron, ["cron"]),
        (.webhook, ["webhook"]),
        (.oneshot, ["oneshot"]),
    ]

    static func rawSources(for source: ThreadSource) -> [String] {
        if case .unknown(let raw) = source { return [raw] }
        return known.first { $0.source == source }?.raw ?? []
    }

    /// True for origins where the other side is a chat app, so replies normally go back there.
    static func isMessagingChannel(_ source: ThreadSource) -> Bool {
        switch source {
        case .telegram, .sendblue, .whatsapp, .discord, .slack, .email, .sms: true
        default: false
        }
    }

    /// Menu entries: every known origin that has threads, then any other origin seen in `threads`.
    static func options(counts: [ThreadSource: Int], seenIn threads: [SessionSummary]) -> [ThreadSourceOption] {
        let seen = Set(threads.map { ThreadSource($0.source) })
        var options = known.compactMap { entry -> ThreadSourceOption? in
            if let count = counts[entry.source], count > 0 { return ThreadSourceOption(source: entry.source, count: count) }
            return seen.contains(entry.source) ? ThreadSourceOption(source: entry.source, count: nil) : nil
        }
        let listed = Set(options.map(\.source))
        let others = seen.subtracting(listed).sorted { $0.title < $1.title }
        options.append(contentsOf: others.map { ThreadSourceOption(source: $0, count: counts[$0]) })
        return options
    }
}

// MARK: - Search

/// A stretch of a search snippet, marked when it is the text that matched.
nonisolated struct ThreadSnippetPart: Hashable, Sendable {
    var text: String
    var isMatch: Bool
}

nonisolated enum ThreadSearchText {
    /// True when the query appears in what the row shows.
    static func matches(_ thread: SessionSummary, query: String) -> Bool {
        guard let query = query.threadsTrimmed else { return false }
        return [thread.displayTitle, thread.preview, thread.displayName]
            .contains { $0?.localizedStandardContains(query) == true }
    }

    /// Splits a backend snippet (`…text >>>match<<< more…`) into plain and matched parts on one line.
    static func parts(of snippet: String) -> [ThreadSnippetPart] {
        var parts: [ThreadSnippetPart] = []
        var rest = Substring(snippet)
        while let open = rest.range(of: ">>>") {
            append(rest[..<open.lowerBound], isMatch: false, to: &parts)
            rest = rest[open.upperBound...]
            if let close = rest.range(of: "<<<") {
                append(rest[..<close.lowerBound], isMatch: true, to: &parts)
                rest = rest[close.upperBound...]
            } else {
                append(rest, isMatch: true, to: &parts)
                rest = ""
            }
        }
        append(rest, isMatch: false, to: &parts)

        if let first = parts.indices.first { parts[first].text = String(parts[first].text.drop(while: \.isWhitespace)) }
        return parts.filter { !$0.text.isEmpty }
    }

    private static func append(_ text: Substring, isMatch: Bool, to parts: inout [ThreadSnippetPart]) {
        // Snippets come from raw message text: fold line breaks and runs of spaces into single spaces.
        let folded = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !folded.isEmpty else {
            if !text.isEmpty, let last = parts.indices.last, !parts[last].text.hasSuffix(" ") { parts[last].text += " " }
            return
        }
        let leading = text.first?.isWhitespace == true && !parts.isEmpty ? " " : ""
        let trailing = text.last?.isWhitespace == true ? " " : ""
        parts.append(ThreadSnippetPart(text: leading + folded.replacingOccurrences(of: "...", with: "…") + trailing, isMatch: isMatch))
    }
}
