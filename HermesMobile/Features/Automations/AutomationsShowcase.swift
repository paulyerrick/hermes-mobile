#if DEBUG
import Foundation
import HermesKit

/// The "showcase" data set for the Automations tab: a well-run agent on a good day, for
/// screenshots that are shown to other people.
///
/// Nothing here is the owner's and nothing is read from or written to a Mac. Every time
/// is worked out from the job's own schedule and the clock, so the next run, the last run
/// and the run history agree with each other and look fresh whenever the picture is taken.
///
/// Reached with `-debugRoute sample/showcase[/<route>]`; see `AutomationsDebug`.
enum AutomationsShowcase {
    /// True when the launch route has `showcase` in it, whichever tab the route names, so
    /// one launch shows the same made-up install on every tab. (Every tab uses this rule.)
    static var isAskedFor: Bool {
        DebugLaunchOptions.routeParts.contains { $0.contains("showcase") }
    }

    static func model() -> AutomationsModel {
        AutomationsModel(sampleJobs: jobs(), webhooks: webhooks, isShowcase: true)
    }

    /// Where the new-job form offers to send results.
    static let deliveryOptions: [CronDeliveryOption] = [
        .local,
        CronDeliveryOption(id: "telegram", serverName: "Telegram"),
    ]

    // MARK: Jobs

    static func jobs(now: Date = .now) -> [CronJob] {
        entries.map { job(for: $0, now: now) }
    }

    /// The made-up run history of a showcase job, newest first; nil for any other job.
    static func runs(for job: CronJob, now: Date = .now) -> [SessionSummary]? {
        guard let entry = entries.first(where: { $0.id == job.id }) else { return nil }
        var runs: [SessionSummary] = []
        if job.isRunning, let started = job.lastRunAt {
            runs.append(SessionSummary(
                id: "\(entry.id)-run-now", source: "cron", title: entry.name, startedAt: started, messageCount: 6, isActive: true))
        }
        // A paused job stopped running when it was paused.
        let until = job.isPaused ? (job.pausedAt ?? now) : now
        let slots = entry.slots.previous(before: until, count: entry.runsKept)
        for (index, slot) in slots.enumerated() {
            let seconds = entry.seconds[index % entry.seconds.count]
            runs.append(SessionSummary(
                id: "\(entry.id)-run-\(index)", source: "cron", title: entry.name, startedAt: slot,
                endedAt: slot.addingTimeInterval(TimeInterval(seconds)), messageCount: entry.messages[index % entry.messages.count]))
        }
        return runs
    }

    /// The slot after `now` on a job's schedule, for a job that is put back on it or whose
    /// slot has just come round. Nil for a schedule that is not one of the simple shapes.
    static func nextRun(for job: CronJob, after now: Date = .now) -> Date? {
        let slots = entries.first { $0.id == job.id }?.slots ?? job.scheduleExpression.flatMap(Slots.init(parsing:))
        return slots?.next(after: now)
    }

    /// A job made on the spot by the new-job form, which has no Mac to create it on.
    static func created(from draft: CronJobDraft, now: Date = .now) -> CronJob {
        CronJob(
            id: "created-\(Int(now.timeIntervalSince1970))", name: draft.name, prompt: draft.prompt, model: modelName, provider: providerName,
            scheduleExpression: draft.schedule, scheduleDisplay: draft.schedule, enabled: !draft.paused,
            state: draft.paused ? "paused" : "scheduled", pausedAt: draft.paused ? now : nil, createdAt: now,
            nextRunAt: draft.paused ? nil : Slots(parsing: draft.schedule)?.next(after: now), deliver: draft.deliver)
    }

    private static let modelName = "hermes-4-70b"
    private static let providerName = "mlx"

    private static func job(for entry: Entry, now: Date) -> CronJob {
        let day: TimeInterval = 86_400
        var job = CronJob(
            id: entry.id, name: entry.name, prompt: entry.prompt, skills: entry.skills, model: modelName, provider: providerName,
            scheduleExpression: entry.slots.expression, scheduleDisplay: entry.slots.expression,
            createdAt: now.addingTimeInterval(-entry.createdDaysAgo * day), nextRunAt: entry.slots.next(after: now),
            lastRunAt: entry.slots.previous(before: now, count: 1).first, lastStatus: "ok", deliver: "telegram")
        switch entry.state {
        case .scheduled:
            break
        case .running:
            // Under way since a moment ago; its next slot is still ahead.
            job.state = "running"
            job.lastRunAt = now.addingTimeInterval(-40)
        case .paused(let daysAgo):
            // Paused in the afternoon, after that morning's run.
            let pausedAt = now.addingTimeInterval(-daysAgo * day)
            job.enabled = false
            job.state = "paused"
            job.pausedAt = pausedAt
            job.nextRunAt = nil
            job.lastRunAt = entry.slots.previous(before: pausedAt, count: 1).first
        }
        return job
    }

    private struct Entry {
        enum State { case scheduled, running, paused(daysAgo: Double) }

        var id: String
        var name: String
        var slots: Slots
        var state = State.scheduled
        var skills: [String]
        var createdDaysAgo: Double
        /// How many past runs the history keeps.
        var runsKept = 7
        /// How long recent runs took, newest first; repeats when the history is longer.
        var seconds: [Int]
        /// How many messages each of those runs came to.
        var messages: [Int]
        var prompt: String
    }

    private static let entries: [Entry] = [
        Entry(
            id: "morning-briefing", name: "Morning briefing", slots: Slots("0 7 * * *", hours: [7]),
            skills: ["email-triage", "calendar-prep"], createdDaysAgo: 214,
            seconds: [52, 47, 58, 44, 49, 61, 46], messages: [14, 12, 15, 12, 13, 16, 12],
            prompt: """
                Put together my morning briefing.

                1. Today’s calendar in order, with travel time between meetings.
                2. Email that needs a reply today, most urgent first.
                3. Anything that changed overnight on the projects I am watching.
                4. The weather in one line.

                Keep it under 200 words. Lead with whatever needs a decision from me.
                """),
        Entry(
            id: "inbox-triage", name: "Inbox triage",
            slots: Slots("0 8-18/2 * * 1-5", hours: [8, 10, 12, 14, 16, 18], weekdays: Slots.mondayToFriday),
            state: .running, skills: ["email-triage", "receipt-filer"], createdDaysAgo: 163,
            seconds: [74, 38, 112, 56, 41, 93, 67], messages: [22, 9, 31, 17, 11, 26, 19],
            prompt: """
                Triage the studio inbox.

                - **Reply today:** anything from a client or about money. Draft the reply and hold it for me.
                - **Read later:** newsletters and long threads I am only copied on.
                - **Archive:** receipts (file them first), shipping notices and calendar confirmations.

                Finish with three lines: what came in, what is waiting on me, and what you drafted. Never send a reply on my behalf.
                """),
        Entry(
            id: "calendar-prep", name: "Calendar prep", slots: Slots("30 8 * * 1-5", hours: [8], minute: 30, weekdays: Slots.mondayToFriday),
            skills: ["calendar-prep", "meeting-notes"], createdDaysAgo: 198,
            seconds: [36, 41, 29, 44, 38, 33, 47], messages: [10, 12, 8, 13, 11, 9, 13],
            prompt: """
                Prepare me for today’s meetings. For each one give me who is in the room, what we agreed last time, \
                the open questions and the link to join. Flag anything that clashes with the 9:30 standup.
                """),
        Entry(
            id: "invoice-chaser", name: "Invoice chaser", slots: Slots("0 9 * * 1", hours: [9], weekdays: [2]),
            skills: ["invoice-chaser", "ledger-entry"], createdDaysAgo: 121, runsKept: 6,
            seconds: [88, 71, 104, 66, 79, 95], messages: [18, 15, 23, 14, 16, 20],
            prompt: """
                Check the ledger for invoices past their net 15 terms. Draft a reminder for each client, \
                polite at day 16 and firmer at day 30, and send me the list before anything goes out.
                """),
        Entry(
            id: "competitor-watch", name: "Competitor watch", slots: Slots("0 15 * * 5", hours: [15], weekdays: [6]),
            skills: ["competitor-watch", "web-research"], createdDaysAgo: 86, runsKept: 6,
            seconds: [143, 127, 168, 131, 152, 119], messages: [34, 29, 41, 30, 36, 27],
            prompt: """
                Look at the five studios on the watch list. Tell me about new work, pricing changes and \
                job posts since last Friday. Skip anything I have already seen.
                """),
        Entry(
            id: "backup-check", name: "Backup check", slots: Slots("0 2 * * *", hours: [2]),
            skills: ["backup-check"], createdDaysAgo: 240,
            seconds: [19, 17, 22, 18, 21, 16, 20], messages: [5, 5, 6, 5, 5, 5, 6],
            prompt: """
                Confirm that last night’s backup of the Mac finished and that the archive opens. \
                Say so in one line, with the size and how long it took.
                """),
        Entry(
            id: "receipts-to-ledger", name: "Receipts to the ledger", slots: Slots("0 9 1 * *", hours: [9], dayOfMonth: 1),
            skills: ["receipt-filer", "ledger-entry"], createdDaysAgo: 152, runsKept: 5,
            seconds: [206, 187, 231, 174, 198], messages: [47, 41, 53, 38, 44],
            prompt: """
                Collect last month’s receipts from the inbox and the Receipts folder. Add each one to the \
                ledger’s second tab with date, vendor, amount and category, then send me the month’s total.
                """),
        Entry(
            id: "conference-countdown", name: "Conference countdown", slots: Slots("0 8 * * *", hours: [8]),
            state: .paused(daysAgo: 9), skills: ["trip-planner"], createdDaysAgo: 58,
            seconds: [24, 27, 22, 26, 23, 25, 28], messages: [7, 8, 6, 8, 7, 7, 8],
            prompt: """
                Count down to the design conference: days left, what is still unbooked and what to pack. \
                One short message each morning.
                """),
    ]

    // MARK: Webhooks

    private static let webhooks: WebhookList = {
        let json = """
            {"enabled": true, "base_url": "https://studio.example.ts.net", "subscriptions": [
              {"name": "Stripe payments", "description": "Payments, refunds and failed charges from Stripe",
               "events": ["charge.succeeded", "charge.refunded", "charge.failed"], "deliver": "telegram", "deliver_only": false,
               "prompt": "Add the payment to the ledger and tell me who paid and how much.", "skills": ["ledger-entry"],
               "url": "https://studio.example.ts.net/webhooks/stripe-payments", "secret_set": true, "enabled": true},
              {"name": "Website contact form", "description": "New enquiries from the studio website",
               "events": [], "deliver": "telegram", "deliver_only": false,
               "prompt": "Summarize the enquiry in two lines and draft a first reply.", "skills": [],
               "url": "https://studio.example.ts.net/webhooks/contact-form", "secret_set": true, "enabled": true}
            ]}
            """
        // The text above is fixed, so a failure here is a typo in this file.
        return try! HermesJSON.decode(WebhookList.self, from: json)
    }()
}

/// The times a showcase job runs at: enough of its schedule to find the slots either side of now.
private struct Slots {
    /// The schedule as Hermes would store it. The screens read this; the rest must agree with it.
    var expression: String
    var hours: [Int]
    var minute: Int
    /// `Calendar` weekday numbers (1 is Sunday); nil for every day.
    var weekdays: Set<Int>?
    /// The one day of the month it runs on; nil for any.
    var dayOfMonth: Int?

    static let mondayToFriday: Set<Int> = [2, 3, 4, 5, 6]

    init(_ expression: String, hours: [Int], minute: Int = 0, weekdays: Set<Int>? = nil, dayOfMonth: Int? = nil) {
        self.expression = expression
        self.hours = hours
        self.minute = minute
        self.weekdays = weekdays
        self.dayOfMonth = dayOfMonth
    }

    /// Reads the schedules the new-job form's presets write: `m h * * *`, `m h * * 1-5` and `m h * * d`.
    init?(parsing expression: String) {
        let fields = expression.split(separator: " ").map(String.init)
        guard fields.count == 5, let minute = Int(fields[0]), let hour = Int(fields[1]), fields[2] == "*", fields[3] == "*" else { return nil }
        let days: Set<Int>?
        switch fields[4] {
        case "*": days = nil
        case "1-5": days = Self.mondayToFriday
        default:
            // Cron counts from Sunday as 0 (or 7); `Calendar` from Sunday as 1.
            guard let day = Int(fields[4]), (0...7).contains(day) else { return nil }
            days = [day % 7 + 1]
        }
        self.init(expression, hours: [hour], minute: minute, weekdays: days)
    }

    func next(after now: Date) -> Date? {
        slots(from: now, forward: true, count: 1).first
    }

    /// The most recent slots before `now`, newest first.
    func previous(before now: Date, count: Int) -> [Date] {
        slots(from: now, forward: false, count: count)
    }

    /// Walks the calendar a day at a time from `now`, collecting the slots on the days the schedule names.
    private func slots(from now: Date, forward: Bool, count: Int, calendar: Calendar = .current) -> [Date] {
        var found: [Date] = []
        var day = calendar.startOfDay(for: now)
        // A little over a year covers a monthly job's whole history.
        for _ in 0..<400 {
            if found.count >= count { break }
            let parts = calendar.dateComponents([.weekday, .day], from: day)
            let runsThatDay = (weekdays.map { $0.contains(parts.weekday ?? 0) } ?? true)
                && (dayOfMonth.map { $0 == parts.day } ?? true)
            if runsThatDay {
                let times = hours.compactMap { calendar.date(bySettingHour: $0, minute: minute, second: 0, of: day) }
                let wanted = times.filter { forward ? $0 > now : $0 < now }
                found.append(contentsOf: forward ? wanted.sorted() : wanted.sorted(by: >))
            }
            guard let neighbour = calendar.date(byAdding: .day, value: forward ? 1 : -1, to: day) else { break }
            day = calendar.startOfDay(for: neighbour)
        }
        return Array(found.prefix(count))
    }
}
#endif
