#if DEBUG
import Foundation
import HermesKit

/// DEBUG-only support for the Automations tab: launch routes that open a screen or
/// state without a tap, and sample data for previews and states the owner's real
/// data does not happen to be in.
///
/// Launch with `-debugTab automations -debugRoute <route>`. With no route, the two-column
/// layout shows the overview beside the list (`sample` shows it over sample data).
///
///     selfcheck                      the schedule formatter's self-check
///     job/<which>[/<step>]           a job's screen. <which>: first, failed, paused, never, test, a job id or a list index
///                                    <step>: confirm-run, confirm-pause, confirm-delete, runs, show-all, show-error, bottom,
///                                            open-run (opens the latest run's thread, as tapping it would),
///                                            close (leaves the screen again, as deleting the job does),
///                                            and, only on the throwaway test job: pause, resume, delete
///     switch/<which>/<which>         one job's screen, then another in its place (a second row tapped in two columns)
///     confirm/<pause|run|delete>/<which>[/open]   the confirmation a swipe on that row would ask;
///                                    `open` asks it with that job's screen open
///     scroll/<paused|finished|webhooks>   the list scrolled to that group
///     webhook[/confirm]              the webhooks group, optionally asking to switch the first one
///     new[/weekdays|weekly|advanced|advanced-unknown|advanced-empty|filled][/bottom]   the new-job form
///     test/create[/save]             the new-job form filled in for the throwaway test job; `save` creates it
///     sample[/<variant>[/<route>]]   any of the above over sample data.
///                                    <variant>: full, empty, webhooks-off, no-webhooks, watching, notice, showcase
///
/// `sample/showcase` is the set for pictures that are shown to other people (`AutomationsShowcase`):
/// a well-run agent, every job healthy, every time worked out from now. Its jobs go by name:
///
///     sample/showcase                        the list (two columns: the overview beside it)
///     sample/showcase/job/morning-briefing   one job's screen; also inbox-triage (running now), calendar-prep,
///                                            invoice-chaser, competitor-watch, backup-check, receipts-to-ledger,
///                                            conference-countdown (paused)
///     sample/showcase/scroll/webhooks        the list scrolled to the two webhooks
///     sample/showcase/job/<name>/<step>      as above, and here `pause`, `resume`, `delete` and `run` go
///                                            through as well, since they only change the made-up data
///
/// What is done to the showcase set happens to the made-up data and goes nowhere. It is used in any
/// launch whose route has `showcase` in it, whichever tab the route names, so one launch shows the
/// same made-up install on every tab.
enum AutomationsDebug {
    /// The one job this app is allowed to create, change and delete on the owner's Mac while being built.
    static let testJobName = "Hermes Mobile test (safe to delete)"

    static func isTestJob(_ job: CronJob) -> Bool {
        job.name == testJobName
    }

    // MARK: Routes

    private static var routeTaken = false

    private static var launchRoute: [String] {
        DebugLaunchOptions.tab == .automations ? DebugLaunchOptions.routeParts : []
    }

    /// The model for a `sample/…` route; nil for routes over the Mac's real data.
    static func launchSampleModel() -> AutomationsModel? {
        if AutomationsShowcase.isAskedFor { return AutomationsShowcase.model() }
        guard launchRoute.first == "sample" else { return nil }
        return sampleModel(variant: launchRoute.dropFirst().first ?? "full")
    }

    /// The launch route, the first time it is asked for. `sample/<variant>/` is already dealt with.
    static func takeRoute() -> [String] {
        guard !routeTaken else { return [] }
        routeTaken = true
        return launchRoute.first == "sample" ? Array(launchRoute.dropFirst(2)) : launchRoute
    }

    /// Finds the job a route names.
    static func pick(_ which: String?, from jobs: [CronJob]) -> CronJob? {
        let groups = AutomationsJobGroups(jobs)
        let ordered = groups.upNext + groups.paused + groups.finished
        switch which {
        case nil, "first": return ordered.first
        case "failed": return ordered.first { $0.outcome.needsAttention }
        case "paused": return groups.paused.first
        case "never": return ordered.first { $0.lastRunAt == nil }
        case "test": return ordered.first(where: isTestJob)
        case let which?:
            if let job = ordered.first(where: { $0.id == which }) { return job }
            return Int(which).flatMap { ordered.indices.contains($0) ? ordered[$0] : nil }
        }
    }

    // MARK: Forms

    static func form(route: [String]) -> NewCronJobForm {
        let form = NewCronJobForm()
        guard let variant = route.first else { return form }
        form.name = "Morning briefing"
        form.prompt = "Summarize my unread email, list today’s meetings and tell me what needs a reply before noon."
        form.hour = 6
        form.minute = 30
        switch variant {
        case "weekdays":
            form.preset = .weekdays
        case "weekly":
            form.preset = .weekly
            form.weekday = 4
        case "advanced":
            form.preset = .advanced
            form.advancedExpression = "*/15 9-17 * * 1-5"
        case "advanced-unknown":
            form.preset = .advanced
            form.advancedExpression = "0 9 1 * 1"
        case "advanced-empty":
            form.preset = .advanced
        default:
            form.deliver = "telegram"
        }
        return form
    }

    /// The form as it must be filled in for the throwaway job: paused, once a year, kept on the Mac.
    static func testJobForm() -> NewCronJobForm {
        let form = NewCronJobForm()
        form.name = testJobName
        form.prompt = "Reply with the single word: ok"
        form.preset = .advanced
        form.advancedExpression = "0 9 1 2 *"
        form.deliver = "local"
        form.startsPaused = true
        return form
    }

    static let sampleDeliveryOptions: [CronDeliveryOption] = [
        .local,
        CronDeliveryOption(id: "telegram", serverName: "Telegram"),
        CronDeliveryOption(id: "sendblue", serverName: "Sendblue"),
        CronDeliveryOption(id: "discord", serverName: "Discord", isReady: false),
    ]

    /// Where the new-job form offers to send results, over made-up data.
    static func deliveryOptions(for model: AutomationsModel) -> [CronDeliveryOption] {
        model.isShowcase ? AutomationsShowcase.deliveryOptions : sampleDeliveryOptions
    }

    /// The made-up run history of a job on a sample route.
    static func runs(for job: CronJob) -> [SessionSummary] {
        if let runs = AutomationsShowcase.runs(for: job) { return runs }
        return job.lastRunAt == nil ? [] : sampleRuns
    }

    // MARK: Sample data

    static func sampleModel(variant: String = "full") -> AutomationsModel {
        switch variant {
        case "empty":
            AutomationsModel(sampleJobs: [], webhooks: sampleWebhooks(enabled: true, count: 0))
        case "webhooks-off":
            AutomationsModel(sampleJobs: sampleJobs, webhooks: sampleWebhooks(enabled: false, count: 2))
        case "no-webhooks":
            AutomationsModel(sampleJobs: sampleJobs, webhooks: sampleWebhooks(enabled: true, count: 0))
        case "showcase":
            AutomationsShowcase.model()
        case "watching":
            // Every stage of following a "Run now", which is never exercised on the owner's real jobs.
            watchingModel()
        case "notice":
            noticeModel()
        default:
            AutomationsModel(sampleJobs: sampleJobs, webhooks: sampleWebhooks(enabled: true, count: 2))
        }
    }

    private static func watchingModel() -> AutomationsModel {
        let model = AutomationsModel(sampleJobs: sampleJobs, webhooks: sampleWebhooks(enabled: true, count: 2))
        var running = sampleRuns[0]
        running.isActive = true
        model.debugShow(runWatches: [
            "sample-brief": CronJobRunWatch(phase: .starting),
            "sample-triage": CronJobRunWatch(phase: .started(running)),
            "sample-check": CronJobRunWatch(phase: .unconfirmed),
            "sample-review": CronJobRunWatch(phase: .failed(HermesError.conflict("Job is already running or was claimed by another scheduler").localizedDescription)),
        ])
        return model
    }

    private static func noticeModel() -> AutomationsModel {
        let model = AutomationsModel(sampleJobs: sampleJobs, webhooks: sampleWebhooks(enabled: true, count: 2))
        model.debugShow(notice: AutomationsNotice(
            kind: .error, title: "Couldn’t pause “Morning briefing”", message: HermesError.timeout.localizedDescription))
        return model
    }

    private static func hours(_ value: Double) -> Date {
        Date().addingTimeInterval(value * 3600)
    }

    static let sampleJobs: [CronJob] = [
        CronJob(
            id: "sample-brief", name: "Morning briefing",
            prompt: "Give me a morning briefing.\n\n1. Today’s calendar, in order.\n2. Unread email that needs a reply.\n3. Anything that changed overnight in the projects I’m watching.\n\nKeep it under 200 words.",
            skills: ["calendar-digest"], model: "glm-5.2", provider: "ollama-cloud", scheduleExpression: "0 6 * * *",
            scheduleDisplay: "0 6 * * *", createdAt: hours(-2400), nextRunAt: hours(19), lastRunAt: hours(-5), lastStatus: "ok",
            deliver: "telegram"),
        CronJob(
            id: "sample-triage", name: "Inbox triage",
            prompt: sampleLongPrompt, model: "glm-5.2", provider: "ollama-cloud", scheduleExpression: "0 10,13,16 * * 1-4",
            scheduleDisplay: "0 10,13,16 * * 1-4", createdAt: hours(-900), nextRunAt: hours(2), lastRunAt: hours(-1),
            lastStatus: "delivery_failed", lastDeliveryError: sampleDeliveryError, deliver: "all"),
        CronJob(
            id: "sample-review", name: "Weekly review with a deliberately long name to see how a title wraps in the list",
            prompt: "Review the week: what shipped, what slipped, and what to do first on Monday.",
            scheduleExpression: "0 9 * * 1", scheduleDisplay: "every monday 9am", createdAt: hours(-4000), nextRunAt: hours(70),
            lastRunAt: hours(-98), lastStatus: "error",
            lastError: "RuntimeError: the model did not answer within 600 seconds, so the run was stopped before it produced a reply.",
            deliver: "sendblue", failureStreak: 2),
        CronJob(
            id: "sample-check", name: "Server check", prompt: "Check that the site answers and tell me only if it doesn’t.",
            scheduleExpression: "*/15 * * * *", scheduleDisplay: "*/15 * * * *", createdAt: hours(-300), nextRunAt: hours(0.13),
            lastRunAt: hours(-0.12), lastStatus: "ok", deliver: "local"),
        CronJob(
            id: "sample-sync", name: "Sync notes", prompt: "Pull new notes into the vault.", scheduleExpression: nil,
            scheduleDisplay: "every 120m", scheduleKind: "interval", state: "running", createdAt: hours(-300), nextRunAt: hours(1.5),
            lastRunAt: hours(-2), lastStatus: "ok", deliver: "local"),
        CronJob(
            id: "sample-renew", name: "Renew the domain", prompt: "Remind me to renew the domain before it lapses.",
            scheduleExpression: "0 9 1 2 *", scheduleDisplay: "0 9 1 2 *", repeatTimes: 1, repeatCompleted: 0, createdAt: hours(-100),
            nextRunAt: hours(1500), deliver: "origin", origin: ["platform": "telegram", "chat_name": "Home"]),
        CronJob(
            id: "sample-odd", name: "First of the month or a Monday", prompt: "Tidy the downloads folder.",
            scheduleExpression: "0 9 1 * 1", scheduleDisplay: "0 9 1 * 1", createdAt: hours(-100), nextRunAt: hours(150),
            lastRunAt: hours(-18), lastStatus: "ok", deliver: "local"),
        CronJob(
            id: "sample-standup", name: "Standup notes", prompt: "Write my standup notes from yesterday’s commits.",
            scheduleExpression: "30 8 * * 1-5", scheduleDisplay: "30 8 * * 1-5", enabled: false, state: "paused", pausedAt: hours(-170),
            createdAt: hours(-2000), nextRunAt: hours(-150), lastRunAt: hours(-176), lastStatus: "ok", deliver: "telegram"),
        CronJob(
            id: "sample-cleanup", name: "Quarterly cleanup", prompt: "List subscriptions I no longer use.",
            scheduleExpression: "0 9 1 */3 *", scheduleDisplay: "0 9 1 */3 *", enabled: false, state: "paused", pausedAt: hours(-900),
            pausedReason: "Paused after three failed runs in a row", createdAt: hours(-5000), nextRunAt: hours(-400),
            lastRunAt: hours(-1400), lastStatus: "delivery_failed",
            lastDeliveryError: "delivery error: Telegram 403: Forbidden: bot was blocked by the user", deliver: "telegram"),
        CronJob(
            id: "sample-launch", name: "Launch day reminder", prompt: "Remind me that the launch is today.",
            scheduleExpression: nil, scheduleDisplay: "once at 2026-11-02 09:00", scheduleKind: "once", repeatTimes: 1,
            repeatCompleted: 1, enabled: false, state: "completed", createdAt: hours(-900), lastRunAt: hours(-680),
            lastStatus: "ok", deliver: "telegram"),
    ]

    static let sampleRuns: [SessionSummary] = [
        SessionSummary(
            id: "sample-run-1", source: "cron", title: "Inbox triage", startedAt: hours(-1), endedAt: hours(-1).addingTimeInterval(76),
            messageCount: 22),
        SessionSummary(
            id: "sample-run-2", source: "cron", title: "Inbox triage", startedAt: hours(-4), endedAt: hours(-4).addingTimeInterval(21),
            messageCount: 9),
        SessionSummary(
            id: "cron_output:sample-triage:1", source: "cron_output",
            title: "FAILED · RuntimeError: Skipped to prevent unintended spend: the model this job was created with has changed and the job is not pinned to one.",
            startedAt: hours(-25), endedAt: hours(-25), messageCount: 0),
        SessionSummary(
            id: "sample-run-3", source: "cron", title: "Inbox triage", startedAt: hours(-28),
            endedAt: hours(-28).addingTimeInterval(3900), messageCount: 1),
        SessionSummary(
            id: "sample-run-4", source: "cron", title: "Inbox triage", startedAt: hours(-200), endedAt: hours(-200).addingTimeInterval(64),
            messageCount: 31),
    ]

    private static func sampleWebhooks(enabled: Bool, count: Int) -> WebhookList {
        let hooks = [
            """
            {"name": "github-releases", "description": "New releases of the projects I follow", "events": ["release"],
             "deliver": "telegram", "deliver_only": false, "prompt": "Summarize the release notes.", "skills": ["release-notes"],
             "url": "https://mac-studio.example.ts.net/webhooks/github-releases", "secret_set": true, "enabled": true}
            """,
            """
            {"name": "doorbell", "description": "Agent-created subscription: doorbell", "events": [], "deliver": "sendblue",
             "deliver_only": true, "url": "http://127.0.0.1:8644/webhooks/doorbell", "secret_set": false, "enabled": false}
            """,
        ]
        let json = """
            {"enabled": \(enabled), "base_url": "http://127.0.0.1:8644", "subscriptions": [\(hooks.prefix(count).joined(separator: ","))]}
            """
        // The sample text above is fixed, so a failure here is a typo in this file.
        return try! HermesJSON.decode(WebhookList.self, from: json)
    }

    private static let sampleLongPrompt = """
        Triage my inbox.

        ## Rules

        - **Trash** anything selling something: promotions, sales, cold outreach.
        - **Archive** shipping notices, newsletters and other mail that needs no reply.
        - **Label as Receipts** and archive invoices and payment confirmations.
        - **Keep** everything from a real person, and anything about security or money.

        ## Report

        Finish with a short report: how many messages were handled, what was kept and why, and anything that needs a reply \
        today. Use plain sentences, no tables.

        Never delete anything permanently, and never reply on my behalf.
        """

    /// Shaped like the real thing: the service's whole answer, repeating the undelivered message.
    private static let sampleDeliveryError: String = {
        let payload =
            "SendBlue 401: {'media': None, 'metadata': {'plan': 'inbound_only'}, 'number': '+1555****0100', 'content': "
            + "'Cronjob Response: Inbox triage\\n-------------\\n\\n41 messages handled. 12 trashed, 9 archived, 3 receipts, 17 kept.', "
            + "'status': 'ERROR', 'error_message': 'Unauthorized request to send from this number'}"
        return "live adapter send failed: \(payload); live adapter delivery to sendblue:+1555****0100 failed: \(payload); "
            + "delivery error: Adapter send failed: \(payload) (target sendblue:+1555****0100)"
    }()
}
#endif
