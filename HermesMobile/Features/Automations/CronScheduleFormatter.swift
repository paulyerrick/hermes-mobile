import Foundation

/// Reads a schedule the way a person would say it.
///
///     CronScheduleFormatter().english("0 6 * * *")            // "Every day at 6:00 AM"
///     CronScheduleFormatter().english("0 10,13,16 * * 1-4")   // "Mon–Thu at 10:00 AM, 1:00 PM and 4:00 PM"
///     CronScheduleFormatter().english("0 9 1 * 1")            // "0 9 1 * 1" (not understood: returned as written)
///
/// It understands five-field cron expressions (minute, hour, day of month, month,
/// day of week) built from `*`, numbers, lists, ranges, steps and month or weekday
/// names, plus Hermes's interval form (`every 2h`, `30m`). Anything else comes back
/// unchanged rather than as a guess. Times are the schedule's own: nothing is
/// converted between time zones.
nonisolated struct CronScheduleFormatter: Sendable, Hashable {
    /// Write times as `16:00` instead of `4:00 PM`.
    var uses24HourClock = false

    init(uses24HourClock: Bool = false) {
        self.uses24HourClock = uses24HourClock
    }

    /// The schedule in plain language, or the text as written when it is not understood.
    func english(_ schedule: String) -> String {
        phrase(for: schedule) ?? schedule.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The schedule in plain language, or nil when this formatter does not understand it.
    func phrase(for schedule: String) -> String? {
        phrase(forCron: schedule) ?? phrase(forInterval: schedule)
    }

    // MARK: Cron expressions

    /// A five-field cron expression in plain language; nil for anything else.
    func phrase(forCron expression: String) -> String? {
        let parts = expression.split(whereSeparator: \.isWhitespace).map(String.init)
        guard parts.count == 5,
              let minute = Field(parts[0], in: 0...59),
              let hour = Field(parts[1], in: 0...23),
              let dayOfMonth = Field(parts[2], in: 1...31),
              let month = Field(parts[3], in: 1...12, names: Self.monthNumbers),
              let weekday = Field(parts[4], in: 0...7, names: Self.weekdayNumbers, folding: [7: 0])
        else { return nil }

        guard let time = timePart(minute: minute, hour: hour),
              let days = dayPart(dayOfMonth: dayOfMonth, month: month, weekday: weekday)
        else { return nil }

        switch time {
        case .times(let minutesOfDay):
            return "\(days.leading) at \(Self.list(minutesOfDay.map(clock)))"
        case .frequency(let phrase):
            return phrase + (days.trailing ?? "")
        }
    }

    // MARK: Intervals

    /// Hermes's interval form (`every 120m`, `every 2h`, `30m`, `1d`); nil for anything else.
    func phrase(forInterval text: String) -> String? {
        var rest = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if rest.hasPrefix("every ") { rest = String(rest.dropFirst(6)).trimmingCharacters(in: .whitespaces) }
        let digits = rest.prefix(while: \.isNumber)
        let unit = rest.dropFirst(digits.count).trimmingCharacters(in: .whitespaces)
        let count = digits.isEmpty ? 1 : Int(digits)
        let multiplier: Int? =
            switch unit {
            case "m", "min", "mins", "minute", "minutes": 1
            case "h", "hr", "hrs", "hour", "hours": 60
            case "d", "day", "days": 1440
            default: nil
            }
        guard let count, count > 0, let multiplier else { return nil }
        return phrase(forIntervalMinutes: count * multiplier)
    }

    /// "Every 30 minutes", "Every 2 hours", "Every day".
    func phrase(forIntervalMinutes minutes: Int) -> String? {
        guard minutes > 0 else { return nil }
        if minutes % 1440 == 0 { return Self.every(minutes / 1440, "day") }
        if minutes % 60 == 0 { return Self.every(minutes / 60, "hour") }
        return Self.every(minutes, "minute")
    }

    // MARK: Time of day

    private enum TimePart {
        /// Specific times, as minutes after midnight, in order.
        case times([Int])
        /// A repeating rhythm that already reads as a sentence: "Every 15 minutes".
        case frequency(String)
    }

    /// The most a row lists before a rhythm ("Every hour from…") reads better.
    private static let longestTimeList = 6

    private func timePart(minute: Field, hour: Field) -> TimePart? {
        if hour.isAny {
            if minute.isAny { return .frequency("Every minute") }
            if let step = minute.evenStep(cycle: 60) { return .frequency(Self.every(step, "minute")) }
            if minute.values.count == 1 {
                let value = minute.values[0]
                return .frequency(value == 0 ? "Every hour" : "Every hour at \(Self.minuteMark(value))")
            }
            if minute.values.count <= 4 {
                return .frequency("Every hour at \(Self.list(minute.values.map(Self.minuteMark)))")
            }
            return nil
        }

        if minute.values.count == 1 {
            let value = minute.values[0]
            if let step = hour.wildcardStep, 24 % step == 0 {
                return .frequency(Self.every(step, "hour") + (value == 0 ? "" : " at \(Self.minuteMark(value))"))
            }
            let times = hour.values.map { $0 * 60 + value }
            if times.count <= 4 { return .times(times) }
            if let step = hour.progressionStep, let first = times.first, let last = times.last {
                return .frequency("\(Self.every(step, "hour")) from \(clock(first)) to \(clock(last))")
            }
            return times.count <= Self.longestTimeList ? .times(times) : nil
        }

        let combinations = hour.values.flatMap { hour in minute.values.map { hour * 60 + $0 } }.sorted()
        if combinations.count <= 4 { return .times(combinations) }
        // Several minutes in several hours only reads well as an even rhythm over one stretch of the day.
        guard let first = combinations.first, let last = combinations.last, hour.progressionStep == 1 || hour.values.count == 1
        else { return nil }
        if minute.isAny { return .frequency("Every minute from \(clock(first)) to \(clock(last))") }
        if let step = minute.evenStep(cycle: 60) {
            return .frequency("\(Self.every(step, "minute")) from \(clock(first)) to \(clock(last))")
        }
        return nil
    }

    /// `6:00 AM`, `1:30 PM`; `06:00`, `13:30` on a 24-hour clock.
    private func clock(_ minutesOfDay: Int) -> String {
        let hour = minutesOfDay / 60
        let minute = Self.twoDigits(minutesOfDay % 60)
        if uses24HourClock { return "\(Self.twoDigits(hour)):\(minute)" }
        let hour12 = hour % 12 == 0 ? 12 : hour % 12
        return "\(hour12):\(minute) \(hour < 12 ? "AM" : "PM")"
    }

    // MARK: Days

    private struct DayPart {
        /// Starts a sentence that ends in times: "Weekdays", "Every Feb 1".
        var leading: String
        /// Follows a rhythm, with its own separator: " on weekdays", ", Mon–Thu". Nil for every day.
        var trailing: String?
    }

    private func dayPart(dayOfMonth: Field, month: Field, weekday: Field) -> DayPart? {
        switch (dayOfMonth.isAny, weekday.isAny) {
        case (true, true):
            guard !month.isAny else { return DayPart(leading: "Every day", trailing: nil) }
            guard let months = Self.monthsPhrase(month.values, spelledOut: true) else { return nil }
            return DayPart(leading: "Every day in \(months)", trailing: " in \(months)")

        case (true, false):
            var part = Self.weekdaysPart(weekday.values)
            if !month.isAny {
                guard let months = Self.monthsPhrase(month.values, spelledOut: true) else { return nil }
                part.leading += " in \(months)"
                part.trailing = (part.trailing ?? "") + " in \(months)"
            }
            return part

        case (false, true):
            return Self.datesPart(days: dayOfMonth.values, month: month)

        case (false, false):
            // Cron runs these when either the date or the weekday matches, which
            // no short phrase says without misleading.
            return nil
        }
    }

    private static func weekdaysPart(_ days: [Int]) -> DayPart {
        let set = Set(days)
        if set == [1, 2, 3, 4, 5] { return DayPart(leading: "Weekdays", trailing: " on weekdays") }
        if set == [0, 6] { return DayPart(leading: "Weekends", trailing: " on weekends") }
        if days.count == 1 {
            let name = weekdayNames[days[0]] + "s"
            return DayPart(leading: name, trailing: " on \(name)")
        }
        // A run of three or more neighbouring days, allowed to wrap past Saturday ("Fri–Sun").
        if days.count >= 3, let start = days.first(where: { !set.contains(($0 + 6) % 7) }),
           (0..<days.count).allSatisfy({ set.contains((start + $0) % 7) })
        {
            let range = "\(weekdayShortNames[start])–\(weekdayShortNames[(start + days.count - 1) % 7])"
            return DayPart(leading: range, trailing: ", \(range)")
        }
        // Otherwise a list in the order people say them: Monday first, Sunday last.
        let names = list(days.sorted { ($0 + 6) % 7 < ($1 + 6) % 7 }.map { weekdayShortNames[$0] })
        return DayPart(leading: names, trailing: " on \(names)")
    }

    private static func datesPart(days: [Int], month: Field) -> DayPart? {
        if month.isAny {
            guard let dates = ordinalsPhrase(days) else { return nil }
            return DayPart(leading: "The \(dates) of every month", trailing: " on the \(dates) of every month")
        }
        if month.values.count == 1, days.count <= 3 {
            // "Every Feb 1", "Every Feb 1 and 15".
            let dates = "\(monthShortNames[month.values[0] - 1]) \(list(days.map(String.init)))"
            return DayPart(leading: "Every \(dates)", trailing: " on \(dates)")
        }
        guard let dates = ordinalsPhrase(days), let months = monthsPhrase(month.values, spelledOut: false) else { return nil }
        return DayPart(leading: "The \(dates) of \(months)", trailing: " on the \(dates) of \(months)")
    }

    /// "1st", "1st and 15th", "1st–7th"; nil when it would be too long to read.
    private static func ordinalsPhrase(_ days: [Int]) -> String? {
        if days.count >= 3, isRun(days), let first = days.first, let last = days.last {
            return "\(ordinal(first))–\(ordinal(last))"
        }
        return days.count <= 4 ? list(days.map(ordinal)) : nil
    }

    /// "February", "Jun–Aug", "Jan, Apr, Jul and Oct"; nil when it would be too long to read.
    private static func monthsPhrase(_ months: [Int], spelledOut: Bool) -> String? {
        if months.count == 1 { return (spelledOut ? monthNames : monthShortNames)[months[0] - 1] }
        if months.count >= 3, isRun(months), let first = months.first, let last = months.last {
            return "\(monthShortNames[first - 1])–\(monthShortNames[last - 1])"
        }
        return months.count <= 4 ? list(months.map { monthShortNames[$0 - 1] }) : nil
    }

    // MARK: Words

    private static let weekdayNames = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
    private static let weekdayShortNames = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
    private static let monthNames = [
        "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December",
    ]
    private static let monthShortNames = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    private static let weekdayNumbers: [String: Int] = [
        "sun": 0, "mon": 1, "tue": 2, "wed": 3, "thu": 4, "fri": 5, "sat": 6,
    ]
    private static let monthNumbers: [String: Int] = [
        "jan": 1, "feb": 2, "mar": 3, "apr": 4, "may": 5, "jun": 6, "jul": 7, "aug": 8, "sep": 9, "oct": 10, "nov": 11, "dec": 12,
    ]

    /// "Every hour", "Every 2 hours".
    private static func every(_ count: Int, _ unit: String) -> String {
        count == 1 ? "Every \(unit)" : "Every \(count) \(unit)s"
    }

    /// "a", "a and b", "a, b and c".
    private static func list(_ items: [String]) -> String {
        guard let last = items.last else { return "" }
        if items.count == 1 { return last }
        return items.dropLast().joined(separator: ", ") + " and " + last
    }

    private static func twoDigits(_ value: Int) -> String {
        value < 10 ? "0\(value)" : "\(value)"
    }

    /// The minute within an hour, as on a clock face: ":05", ":30".
    private static func minuteMark(_ minute: Int) -> String {
        ":" + twoDigits(minute)
    }

    private static func ordinal(_ day: Int) -> String {
        let suffix =
            switch (day % 10, day % 100) {
            case (_, 11), (_, 12), (_, 13): "th"
            case (1, _): "st"
            case (2, _): "nd"
            case (3, _): "rd"
            default: "th"
            }
        return "\(day)\(suffix)"
    }

    private static func isRun(_ values: [Int]) -> Bool {
        zip(values, values.dropFirst()).allSatisfy { $1 == $0 + 1 }
    }

    // MARK: One field of the expression

    /// The values one cron field allows, in order.
    private struct Field {
        let values: [Int]
        /// True when the field does not narrow anything: `*`, or a list that covers everything.
        let isAny: Bool
        /// The `n` of a field written exactly as `*/n`, when that allows more than one value.
        let wildcardStep: Int?

        /// Nil for syntax this formatter does not read (`L`, `W`, `#`, `?`) and values out of range.
        init?(_ text: String, in bounds: ClosedRange<Int>, names: [String: Int] = [:], folding: [Int: Int] = [:]) {
            var collected = Set<Int>()
            for part in text.split(separator: ",", omittingEmptySubsequences: false) {
                let pieces = part.split(separator: "/", omittingEmptySubsequences: false)
                guard pieces.count <= 2, let base = pieces.first, !base.isEmpty else { return nil }
                var step = 1
                if pieces.count == 2 {
                    guard let parsed = Int(pieces[1]), parsed >= 1 else { return nil }
                    step = parsed
                }

                func number(_ token: Substring) -> Int? {
                    let value = Int(token) ?? names[token.lowercased()]
                    return value.flatMap { bounds.contains($0) ? $0 : nil }
                }

                let range: ClosedRange<Int>
                if base == "*" {
                    range = bounds
                } else if let dash = base.firstIndex(of: "-") {
                    guard let low = number(base[..<dash]), let high = number(base[base.index(after: dash)...]), low <= high
                    else { return nil }
                    range = low...high
                } else {
                    guard let value = number(base) else { return nil }
                    // `5/10` means "from 5 to the end, every 10".
                    range = pieces.count == 2 ? value...bounds.upperBound : value...value
                }
                for value in stride(from: range.lowerBound, through: range.upperBound, by: step) {
                    collected.insert(folding[value] ?? value)
                }
            }
            guard !collected.isEmpty else { return nil }
            values = collected.sorted()

            let everything = Set(bounds.map { folding[$0] ?? $0 })
            isAny = collected == everything
            if text.hasPrefix("*/"), !text.contains(","), let step = Int(text.dropFirst(2)), step > 1, collected.count > 1 {
                wildcardStep = step
            } else {
                wildcardStep = nil
            }
        }

        /// The step when the values are 0, n, 2n… evenly around a cycle (`*/15`, `0,30`), so
        /// "every n" is exactly true. Nil otherwise, including for steps that do not divide the cycle.
        func evenStep(cycle: Int) -> Int? {
            guard values.count >= 2, values[0] == 0, let step = progressionStep, cycle % step == 0,
                  values.count == cycle / step
            else { return nil }
            return step
        }

        /// The common difference when the values are evenly spaced (at least two of them).
        var progressionStep: Int? {
            guard values.count >= 2 else { return nil }
            let step = values[1] - values[0]
            return zip(values, values.dropFirst()).allSatisfy { $1 - $0 == step } ? step : nil
        }
    }
}

nonisolated extension CronScheduleFormatter {
    /// A formatter that writes times the way this device is set to show them.
    static var device: CronScheduleFormatter {
        let template = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current) ?? ""
        return CronScheduleFormatter(uses24HourClock: !template.contains("a"))
    }
}
