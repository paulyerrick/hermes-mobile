import Foundation

/// How the Threads tab words numbers, durations and dates.
nonisolated enum ThreadsFormat {
    /// "950", "12.3K", "1.2M".
    static func tokens(_ count: Int) -> String {
        count.formatted(.number.notation(.compactName).precision(.significantDigits(1...3)))
    }

    /// "0.4s", "12s", "1m 05s", "1h 02m".
    static func duration(_ seconds: Double) -> String {
        switch seconds {
        case ..<0.05:
            return "0s"
        case ..<10:
            return seconds.formatted(.number.precision(.fractionLength(1))) + "s"
        case ..<60:
            return "\(Int(seconds.rounded()))s"
        case ..<3600:
            let total = Int(seconds.rounded())
            return "\(total / 60)m " + (total % 60).formatted(.number.precision(.integerLength(2))) + "s"
        default:
            let minutes = Int((seconds / 60).rounded())
            return "\(minutes / 60)h " + (minutes % 60).formatted(.number.precision(.integerLength(2))) + "m"
        }
    }

    /// The same duration for VoiceOver: "12 seconds", "1 minute, 5 seconds".
    static func spokenDuration(_ seconds: Double) -> String {
        Duration.seconds(max(seconds.rounded(), 1)).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))
    }

    /// "Today at 6:00 AM", "Yesterday at 9:12 PM", "Nov 12 at 3:14 PM", "Nov 12, 2025 at 3:14 PM".
    static func dateTime(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        "\(day(date, now: now, calendar: calendar)) at \(date.formatted(date: .omitted, time: .shortened))"
    }

    /// The line between two stretches of a transcript: "Today 3:14 PM", "Nov 12, 3:14 PM".
    static func transcriptStamp(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        if calendar.isDate(date, inSameDayAs: now) || calendar.isDate(date, inSameDayAs: now.addingTimeInterval(-86_400)) {
            return "\(day(date, now: now, calendar: calendar)) \(time)"
        }
        return "\(day(date, now: now, calendar: calendar)), \(time)"
    }

    private static func day(_ date: Date, now: Date, calendar: Calendar) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "Yesterday"
        }
        let sameYear = calendar.isDate(date, equalTo: now, toGranularity: .year)
        return date.formatted(sameYear ? .dateTime.month(.abbreviated).day() : .dateTime.month(.abbreviated).day().year())
    }
}

nonisolated extension String {
    /// The text without surrounding whitespace, or nil when nothing is left.
    var threadsTrimmed: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
