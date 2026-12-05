import Foundation
import HermesKit

/// One row of the chat screen. A transcript's items map onto rows almost one to
/// one; the exception is Hermes's working steps, which are gathered into groups.
nonisolated enum ChatRow: Identifiable, Hashable, Sendable {
    /// A quiet date line where a new stretch of the conversation starts.
    case timestamp(id: String, date: Date)
    case user(TranscriptItem)
    case assistant(TranscriptItem)
    /// Consecutive reasoning blocks and tool calls.
    case activity(ChatActivity)
    case notice(TranscriptItem)

    var id: String {
        switch self {
        case .timestamp(let id, _): id
        case .user(let item), .assistant(let item), .notice(let item): item.id
        case .activity(let activity): activity.id
        }
    }

    /// The ids whose expanded state changes how this row draws.
    var expandableIDs: [String] {
        switch self {
        case .user(let item): [item.id]
        case .activity(let activity): [activity.id] + activity.entries.map(\.id)
        case .timestamp, .assistant, .notice: []
        }
    }
}

/// A run of working steps between two messages: "Thinking", then a few tool calls.
nonisolated struct ChatActivity: Identifiable, Hashable, Sendable {
    /// Stable while steps are appended: it comes from the first step.
    var id: String
    /// Reasoning and tool-call items, oldest first.
    var entries: [TranscriptItem]

    /// Groups longer than this fold their older steps away.
    static let foldsAbove = 5
    /// How many of the latest steps stay visible when folded.
    static let visibleWhenFolded = 4
}

nonisolated enum ChatTranscriptLayout {
    /// A new date line appears when this much time has passed since the previous item.
    static let timestampGap: TimeInterval = 30 * 60

    static func rows(for items: [TranscriptItem], calendar: Calendar = .current) -> [ChatRow] {
        var rows: [ChatRow] = []
        var previousDate: Date?

        for item in items {
            // Date lines go in front of the owner's messages (and the very first item),
            // never in the middle of one of Hermes's turns.
            if let date = item.timestamp {
                let opensStretch = rows.isEmpty || item.userMessage != nil
                let isNewStretch = previousDate.map {
                    date.timeIntervalSince($0) >= timestampGap || !calendar.isDate(date, inSameDayAs: $0)
                } ?? true
                if opensStretch, isNewStretch {
                    rows.append(.timestamp(id: "time-\(item.id)", date: date))
                }
                previousDate = date
            }

            switch item.kind {
            case .user:
                rows.append(.user(item))
            case .assistant:
                rows.append(.assistant(item))
            case .notice:
                rows.append(.notice(item))
            case .reasoning, .tool:
                if case .activity(var activity) = rows.last {
                    activity.entries.append(item)
                    rows[rows.count - 1] = .activity(activity)
                } else {
                    rows.append(.activity(ChatActivity(id: "activity-\(item.id)", entries: [item])))
                }
            }
        }
        return rows
    }
}

/// The whole conversation as plain text, for copying.
nonisolated enum ChatThreadExport {
    static func text(title: String, items: [TranscriptItem], agentName: String) -> String {
        var parts: [String] = []
        if let title = title.threadsTrimmed { parts.append(title) }
        for item in items {
            switch item.kind {
            case .user(let message):
                let lines = [message.text.threadsTrimmed].compactMap { $0 } + message.attachments.map { "[Attached: \($0.name)]" }
                if !lines.isEmpty { parts.append("You:\n" + lines.joined(separator: "\n")) }
            case .assistant(let message):
                if let text = message.text.threadsTrimmed { parts.append("\(agentName):\n\(text)") }
            case .reasoning, .tool, .notice:
                continue
            }
        }
        return parts.joined(separator: "\n\n")
    }
}
