import Foundation
import HermesKit

// Plain, pure helpers that turn a scheduled job's fields into the owner's words:
// where results go, how the last run went, why a delivery failed, and when.

// MARK: - Schedule

nonisolated extension CronJob {
    /// The schedule in plain language: "Every day at 6:00 AM". Falls back to the
    /// schedule as Hermes stores it when it is not one the formatter understands.
    func schedulePhrase(_ formatter: CronScheduleFormatter = .device) -> String {
        plainSchedule(formatter) ?? scheduleExpression ?? scheduleDisplay ?? "No schedule"
    }

    /// The schedule in plain language, or nil when all there is to show is the schedule as stored.
    func plainSchedule(_ formatter: CronScheduleFormatter = .device) -> String? {
        if let expression = scheduleExpression, let phrase = formatter.phrase(for: expression) { return phrase }
        if let display = scheduleDisplay {
            if let phrase = formatter.phrase(for: display) { return phrase }
            if scheduleKind == "once" || display.lowercased().hasPrefix("once") { return "Once" }
        }
        return nil
    }

    /// The schedule as Hermes stores it, when showing it adds something to the plain-language line.
    var rawSchedule: String? {
        plainSchedule() == nil ? nil : scheduleExpression ?? scheduleDisplay
    }

    var isRunning: Bool { state == "running" }
    var isFinished: Bool { state == "completed" }
}

// MARK: - Where results go

/// A job's `deliver` value in the owner's words.
nonisolated struct AutomationsDelivery: Hashable, Sendable {
    /// A short name for a row: "Telegram", "iMessage", "Kept on the Mac".
    let title: String
    let symbol: String
    /// Completes "It will run on the Mac and …": "send the result to Telegram".
    let sentence: String

    init(deliver: String?, origin: JSONValue = .null) {
        let targets = (deliver ?? "local")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .filter { !$0.isEmpty }

        if targets.count > 1 {
            let names = targets.map { Self.single($0, origin: origin).title }
            title = Self.list(names)
            symbol = "arrow.triangle.branch"
            sentence = "send the result to \(Self.list(names))"
        } else {
            let one = Self.single(targets.first ?? "local", origin: origin)
            title = one.title
            symbol = one.symbol
            sentence = one.sentence
        }
    }

    private init(title: String, symbol: String, sentence: String) {
        self.title = title
        self.symbol = symbol
        self.sentence = sentence
    }

    private static func single(_ target: String, origin: JSONValue) -> AutomationsDelivery {
        // A target can name a chat after the platform: `telegram:12345`.
        let platform = target.split(separator: ":").first.map(String.init) ?? target
        switch platform {
        case "local":
            return AutomationsDelivery(title: "Kept on the Mac", symbol: "desktopcomputer", sentence: "keep the result on the Mac")
        case "all":
            return AutomationsDelivery(
                title: "All channels", symbol: "dot.radiowaves.left.and.right", sentence: "send the result to every connected channel")
        case "origin":
            if let name = platformName(origin["platform"].stringValue) {
                return AutomationsDelivery(
                    title: "\(name), where it was set up", symbol: "arrowshape.turn.up.left",
                    sentence: "send the result back to the \(name) chat it was set up from")
            }
            return AutomationsDelivery(
                title: "The chat it was set up from", symbol: "arrowshape.turn.up.left",
                sentence: "send the result back to the chat it was set up from")
        case "bot-chat":
            return AutomationsDelivery(title: "Bot chat", symbol: "bubble.left.and.bubble.right", sentence: "post the result in the bot chat")
        default:
            let source = ThreadSource(platform)
            return AutomationsDelivery(title: source.title, symbol: source.symbol, sentence: "send the result to \(source.title)")
        }
    }

    /// The owner's name for a platform id (`sendblue` is iMessage), nil when there is none.
    static func platformName(_ id: String?) -> String? {
        guard let id = id?.trimmingCharacters(in: .whitespaces), !id.isEmpty else { return nil }
        return ThreadSource(id).title
    }

    private static func list(_ items: [String]) -> String {
        guard let last = items.last else { return "" }
        return items.count == 1 ? last : items.dropLast().joined(separator: ", ") + " and " + last
    }
}

nonisolated extension CronJob {
    var delivery: AutomationsDelivery { AutomationsDelivery(deliver: deliver, origin: origin) }
}

// MARK: - How the last run went

/// The most recent run's result, as a status and a few words.
nonisolated struct CronJobOutcome: Hashable, Sendable {
    enum Kind: Hashable, Sendable { case running, neverRan, ok, notDelivered, failed }

    let kind: Kind
    let status: StatusDot.Status
    /// What to print beside the dot: "Last run OK".
    let words: String
    /// Why it went wrong, short enough for a row. Nil when nothing went wrong.
    let reason: String?
    /// A one-line statement of the problem for a banner: "Couldn’t deliver to iMessage".
    let headline: String?

    var needsAttention: Bool { kind == .notDelivered || kind == .failed }

    init(job: CronJob) {
        if job.isRunning {
            self.init(kind: .running, status: .busy, words: "Running now")
            return
        }
        switch job.lastStatus {
        case nil where job.lastRunAt == nil:
            self.init(kind: .neverRan, status: .idle, words: "Hasn’t run yet")
        case nil, "ok":
            self.init(kind: .ok, status: .ok, words: "Last run OK")
        case "delivery_failed":
            let summary = job.lastDeliveryError.map(AutomationsErrorSummary.delivery)
            // The job itself ran; with several channels, the others may well have received it.
            let platform = summary?.platform
            self.init(
                kind: .notDelivered, status: .warn,
                words: platform.map { "Not delivered to \($0)" } ?? "Ran, but not delivered",
                reason: summary?.reason ?? "Hermes didn’t say why",
                headline: platform.map { "Couldn’t deliver to \($0)" } ?? "Couldn’t deliver the result")
        default:
            let detail = (job.lastError ?? job.lastDeliveryError).map { AutomationsErrorSummary.brief($0) }
            self.init(
                kind: .failed, status: .error, words: "Last run failed",
                reason: detail ?? "Hermes didn’t say why", headline: "The last run failed")
        }
    }

    private init(kind: Kind, status: StatusDot.Status, words: String, reason: String? = nil, headline: String? = nil) {
        self.kind = kind
        self.status = status
        self.words = words
        self.reason = reason
        self.headline = headline
    }
}

nonisolated extension CronJob {
    var outcome: CronJobOutcome { CronJobOutcome(job: self) }
}

// MARK: - Why a delivery failed

/// Boils a raw error down to a few words.
///
/// Hermes records a failed delivery as the messaging service's whole answer,
/// often thousands of characters that repeat the undelivered message. The part a
/// person needs is which channel refused and the service's own one-line reason.
nonisolated enum AutomationsErrorSummary {
    struct Delivery: Hashable, Sendable {
        /// The channel that refused, in the owner's words ("iMessage"), when the error names one.
        var platform: String?
        var reason: String
    }

    static func delivery(_ raw: String) -> Delivery {
        // What comes before the service's payload: "live adapter send failed: SendBlue 401: ".
        let lead = String(raw.prefix { $0 != "{" }.prefix(240))
        let platform = platform(in: lead) ?? platform(in: String(raw.suffix(120)))
        let status = firstMatch(#"\b([45]\d\d)\b"#, in: lead).flatMap(Int.init)

        if let message = serviceMessage(in: raw) {
            return Delivery(platform: platform, reason: message)
        }
        // "…: Telegram 403: Forbidden: bot was blocked by the user": the service's words follow the code.
        if let said = firstMatch(#"\b[45]\d\d\b[\s:]+(\S.*)$"#, in: lead).map({ brief($0) }), !said.isEmpty {
            return Delivery(platform: platform, reason: said)
        }
        if let status {
            return Delivery(platform: platform, reason: meaning(ofStatus: status))
        }
        return Delivery(platform: platform, reason: brief(lead.isEmpty ? raw : lead))
    }

    /// The first line of an error, trimmed to fit a row.
    static func brief(_ raw: String, limit: Int = 110) -> String {
        let line = raw.split(whereSeparator: \.isNewline).first.map(String.init) ?? raw
        let trimmed = line.trimmingCharacters(in: CharacterSet(charactersIn: " :;,-\t"))
        guard trimmed.count > limit else { return trimmed }
        return trimmed.prefix(limit).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// The reason field of a service's JSON-like answer, whichever name it goes by.
    private static func serviceMessage(in raw: String) -> String? {
        for key in ["error_message", "description", "detail", "message", "error"] {
            let pattern = #"['"]"# + key + #"['"]\s*:\s*(?:'([^'\n]{3,160})'|"([^"\n]{3,160})")"#
            guard let value = firstMatch(pattern, in: raw) else { continue }
            let text = value.trimmingCharacters(in: .whitespaces)
            if !text.isEmpty, text.lowercased() != "none", text.lowercased() != "null" { return text }
        }
        return nil
    }

    private static func platform(in text: String) -> String? {
        let lowered = text.lowercased()
        let known = ["sendblue", "imessage", "telegram", "discord", "slack", "whatsapp", "email", "sms"]
        let found = known.compactMap { name in lowered.range(of: name).map { (name, $0.lowerBound) } }
        return found.min { $0.1 < $1.1 }.flatMap { AutomationsDelivery.platformName($0.0) }
    }

    private static func meaning(ofStatus status: Int) -> String {
        switch status {
        case 401, 403: "Not authorized (error \(status))"
        case 404: "Chat not found (error 404)"
        case 429: "Too many messages at once (error 429)"
        case 500...: "The service had a problem (error \(status))"
        default: "The message was refused (error \(status))"
        }
    }

    /// The first capture group that matched, for the first match of `pattern`.
    private static func firstMatch(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
        else { return nil }
        for group in 1..<match.numberOfRanges {
            if let range = Range(match.range(at: group), in: text) { return String(text[range]) }
        }
        return nil
    }
}

// MARK: - When

/// Dates and durations the way a person says them.
nonisolated enum AutomationsTimeFormat {
    /// "in 2 hours", "in 3 days", "5 minutes ago".
    static func relative(_ date: Date, now: Date = .now) -> String {
        let seconds = date.timeIntervalSince(now)
        let magnitude = abs(seconds)
        guard magnitude >= 45 else { return seconds >= 0 ? "in a moment" : "just now" }

        let minutes = Int((magnitude / 60).rounded())
        let hours = Int((magnitude / 3600).rounded())
        let days = Int((magnitude / 86_400).rounded())
        let amount: String =
            if minutes < 60 {
                count(minutes, "minute")
            } else if hours < 24 {
                count(hours, "hour")
            } else if days < 14 {
                count(days, "day")
            } else if days < 60 {
                count(Int((Double(days) / 7).rounded()), "week")
            } else if days < 345 {
                count(Int((Double(days) / 30.44).rounded()), "month")
            } else {
                count(max(1, Int((Double(days) / 365.25).rounded())), "year")
            }
        return seconds >= 0 ? "in \(amount)" : "\(amount) ago"
    }

    /// "4:00 PM" today, "Tomorrow at 6:00 AM", "Thursday at 4:00 PM", "Feb 1, 2027 at 9:00 AM".
    static func absolute(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        let time = clock(date)
        if calendar.isDate(date, inSameDayAs: now) { return time }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
            return "Tomorrow at \(time)"
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "Yesterday at \(time)"
        }
        let startOfToday = calendar.startOfDay(for: now)
        let dayDistance = calendar.dateComponents([.day], from: startOfToday, to: calendar.startOfDay(for: date)).day ?? 0
        if (2...6).contains(dayDistance) {
            return "\(date.formatted(.dateTime.weekday(.wide))) at \(time)"
        }
        let sameYear = calendar.isDate(date, equalTo: now, toGranularity: .year)
        let day = date.formatted(sameYear ? .dateTime.month(.abbreviated).day() : .dateTime.month(.abbreviated).day().year())
        return "\(day) at \(time)"
    }

    /// A future time in the fewest words that still say when: "4:30 PM" today,
    /// "Tue 6 AM" within the week, "Feb 1" beyond it.
    static func compact(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return shortClock(date, calendar: calendar) }
        let dayDistance = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        if (1...6).contains(dayDistance) {
            return "\(date.formatted(.dateTime.weekday(.abbreviated))) \(shortClock(date, calendar: calendar))"
        }
        return shortDay(date, now: now, calendar: calendar)
    }

    /// The time of day without its minutes when it is on the hour: "6 AM", "4:30 PM".
    /// A 24-hour clock keeps them ("16:00"), since "16" alone does not read as a time.
    static func shortClock(_ date: Date, calendar: Calendar = .current) -> String {
        guard calendar.component(.minute, from: date) == 0 else { return clock(date) }
        let hourOnly = date.formatted(.dateTime.hour()).replacingOccurrences(of: "\u{202F}", with: " ")
        return hourOnly.allSatisfy(\.isNumber) ? clock(date) : hourOnly
    }

    /// "Nov 23", with the year when it is not this one.
    static func shortDay(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        let sameYear = calendar.isDate(date, equalTo: now, toGranularity: .year)
        return date.formatted(sameYear ? .dateTime.month(.abbreviated).day() : .dateTime.month(.abbreviated).day().year())
    }

    /// The time of day as the device shows it, with an ordinary space before AM or PM so it
    /// matches the schedule phrases (the system puts a narrow one there).
    static func clock(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened).replacingOccurrences(of: "\u{202F}", with: " ")
    }

    /// Like `absolute`, but always names the day: "Today at 4:00 PM".
    static func absoluteWithDay(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        let text = absolute(date, now: now, calendar: calendar)
        return calendar.isDate(date, inSameDayAs: now) ? "Today at \(text)" : text
    }

    /// "in 2 hours · 4:00 PM".
    static func relativeAndAbsolute(_ date: Date, now: Date = .now) -> String {
        "\(relative(date, now: now)) · \(absolute(date, now: now))"
    }

    /// How long something took: "21 sec", "1 min 16 sec", "2 hr 5 min".
    static func duration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        if total < 60 { return "\(max(total, 1)) sec" }
        if total < 3600 {
            let rest = total % 60
            return rest == 0 ? "\(total / 60) min" : "\(total / 60) min \(rest) sec"
        }
        let minutes = (total % 3600) / 60
        return minutes == 0 ? "\(total / 3600) hr" : "\(total / 3600) hr \(minutes) min"
    }

    /// "1 message", "9 messages".
    static func count(_ value: Int, _ noun: String) -> String {
        value == 1 ? "1 \(noun)" : "\(value) \(noun)s"
    }
}

// MARK: - Grouping

/// The scheduled jobs sorted into the groups the list shows.
nonisolated struct AutomationsJobGroups: Hashable, Sendable {
    /// Jobs that will run, soonest first.
    var upNext: [CronJob] = []
    var paused: [CronJob] = []
    /// Jobs that have used up their runs.
    var finished: [CronJob] = []

    var isEmpty: Bool { upNext.isEmpty && paused.isEmpty && finished.isEmpty }
    init(_ jobs: [CronJob]) {
        for job in jobs {
            if job.isFinished {
                finished.append(job)
            } else if job.isPaused {
                paused.append(job)
            } else {
                upNext.append(job)
            }
        }
        // A job with no next run sorts after the ones that have one.
        upNext.sort { ($0.nextRunAt ?? .distantFuture, $0.displayName) < ($1.nextRunAt ?? .distantFuture, $1.displayName) }
        paused.sort { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
        finished.sort { ($0.lastRunAt ?? .distantPast) > ($1.lastRunAt ?? .distantPast) }
    }
}
