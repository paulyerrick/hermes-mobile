import HermesKit
import SwiftUI

/// One scheduled job: when it runs, how the last run went, what it is told to do,
/// its past runs, and the controls to pause, resume, run or delete it.
///
/// The name and the two everyday actions come first, then the schedule and the last
/// result, so all of that and the start of the run history fit a display about 640
/// points tall. What it asks before acting is kept in the model (`pendingAction`).
struct CronJobDetailView: View {
    let model: AutomationsModel

    @Environment(AppModel.self) private var app
    @State private var runs: Loader<[SessionSummary]>
    @State private var showsAllRuns = false
    @State private var debugStep: String?

    /// Enough to see how it has been going; the rest are one tap away.
    private static let runsShownAtFirst = 5

    /// The job as it was when this screen was opened; the model's copy wins once it has one.
    private let snapshot: CronJob
    /// DEBUG launch routes: a long block to open already expanded (`show-all`, `show-error`).
    private let expandedAtLaunch: String?

    init(job: CronJob, model: AutomationsModel, sampleRuns: [SessionSummary]? = nil, debugStep: String? = nil) {
        self.snapshot = job
        self.model = model
        self.expandedAtLaunch = debugStep
        _runs = State(initialValue: Loader(sampleRuns))
        _debugStep = State(initialValue: debugStep)
    }

    private var job: CronJob { model.job(id: snapshot.id) ?? snapshot }
    private var isBusy: Bool { model.busyJobIDs.contains(snapshot.id) }
    private var watch: CronJobRunWatch? { model.runWatches[snapshot.id] }

    var body: some View {
        ScrollViewReader { proxy in
            List {
                headerSection
                noticeSection
                scheduleSection
                lastRunSection
                runsSection
                instructionsSection
                detailsSection
                deleteSection
            }
            .hermesListStyle()
            .refreshable {
                model.clearSettledNotices()
                await reload()
            }
            .task(id: app.changes(.cron)) {
                await reload()
                await runDebugStep(proxy)
            }
            // While a "Run now" is being followed, the history refreshes with each check.
            .task(id: watch?.checks) {
                if watch != nil { await reloadRuns() }
            }
        }
        .navigationTitle("Scheduled job")
        .navigationBarTitleDisplayMode(.inline)
        .cronJobConfirmation(from: model, asksHere: true, using: app.client)
    }

    // MARK: Sections

    private var headerSection: some View {
        Section {
            VStack(alignment: .leading, spacing: Spacing.md) {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(job.displayName)
                        .font(.hermesTitle)
                        .foregroundStyle(.hermesInk)
                        .accessibilityAddTraits(.isHeader)
                    StatusDot(stateDot.status, label: stateDot.words)
                }
                actions
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .automationsDetailRow()
            .hermesListRow()
            .listRowSeparator(.hidden)
        }
    }

    /// Run now and pause or resume, side by side while both labels fit on one line,
    /// one above the other when they do not (a narrow column, large text).
    private var actions: some View {
        let buttons = Group {
            Button("Run now") {
                model.pendingAction = .runNow(job)
            }
            .disabled(isBusy || watch?.isWatching == true || job.isRunning)

            Button(job.isPaused ? "Resume schedule" : "Pause schedule") {
                model.pendingAction = .toggle(job)
            }
            .disabled(isBusy || job.isFinished)
        }
        .buttonStyle(.hermesSecondary)
        return ViewThatFits(in: .horizontal) {
            AutomationsButtonRow { buttons }
            VStack(spacing: Spacing.sm) { buttons }
        }
    }

    @ViewBuilder private var noticeSection: some View {
        if model.notice != nil || watch != nil {
            Section {
                if let notice = model.notice {
                    InlineBanner(notice.kind, notice.title, message: notice.message, actionTitle: "Dismiss") {
                        model.notice = nil
                    }
                }
                if let watch {
                    CronJobRunWatchBanner(
                        job: job, watch: watch, openRun: model.isShowcase ? nil : { model.openRun($0, in: app) },
                        dismiss: { model.dismissRunWatch(jobID: snapshot.id) })
                }
            }
            .automationsDetailRow()
            .hermesListRow()
            .listRowSeparator(.hidden)
        }
    }

    private var scheduleSection: some View {
        AutomationsGroup("Schedule") {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(job.schedulePhrase())
                    .font(job.plainSchedule() == nil ? .hermesMono : .hermesHeadline)
                    .foregroundStyle(.hermesInk)
                if job.plainSchedule() == nil {
                    Text("This app can’t put this schedule into plain language, so it is shown as written.")
                        .font(.hermesFootnote)
                        .foregroundStyle(.hermesInkSecondary)
                }
                if let raw = job.rawSchedule {
                    Text(raw)
                        .font(.hermesMonoSmall)
                        .foregroundStyle(.hermesInkTertiary)
                        .textSelection(.enabled)
                        .accessibilityLabel("Expression: \(raw)")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            KeyValueRow("Next run") {
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    AutomationsValueText(CronJobTiming.nextRunLine(for: job, isStarting: watch?.isWatching == true, now: context.date))
                }
            }
            KeyValueRow("Delivers to") {
                AutomationsValueText(job.delivery.title)
            }
            if let limit = job.repeatTimes {
                KeyValueRow("Runs", value: "\(job.repeatCompleted) of \(limit) done")
            }
        }
    }

    private var lastRunSection: some View {
        let outcome = job.outcome
        return AutomationsGroup("Last run") {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                let result = StatusDot(outcome.status, label: Self.lastRunWords(outcome))
                let when = job.lastRunAt.map { last in
                    Text("\(AutomationsTimeFormat.relative(last, now: context.date)) · \(AutomationsTimeFormat.absoluteWithDay(last, now: context.date))")
                        .font(.hermesSubheadline)
                        .foregroundStyle(.hermesInkSecondary)
                        .monospacedDigit()
                }
                // The result and when, on one line where the column is wide enough for both.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.lg) {
                        result
                        Spacer(minLength: 0)
                        when
                    }
                    .lineLimit(1)
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        result
                        when
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)

            if outcome.needsAttention {
                problem(outcome)
            }
        }
    }

    /// The result under a "Last run" heading, where the row's wording would repeat the heading
    /// or the explanation that follows.
    private static func lastRunWords(_ outcome: CronJobOutcome) -> String {
        switch outcome.kind {
        case .ok: "OK"
        case .notDelivered: "Ran, but the result wasn’t delivered"
        case .failed: "Failed"
        case .running, .neverRan: outcome.words
        }
    }

    /// What went wrong, first in a few words and then exactly as Hermes recorded it.
    private func problem(_ outcome: CronJobOutcome) -> some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            InlineBanner(outcome.kind == .failed ? .error : .warning, outcome.headline ?? outcome.words, message: outcome.reason)
            // The full record, unless the few words above already are all of it.
            if let error = job.lastError, !Self.isSame(error, outcome.reason) {
                rawError("What Hermes recorded", error)
            }
            if let error = job.lastDeliveryError, !Self.isSame(error, outcome.reason) {
                rawError(job.lastError == nil ? "What Hermes recorded" : "Delivery error", error)
            }
        }
    }

    private static func isSame(_ record: String, _ summary: String?) -> Bool {
        record.trimmingCharacters(in: .whitespacesAndNewlines) == summary
    }

    private func rawError(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text(title)
                .font(.hermesLabel)
                .foregroundStyle(.hermesInkTertiary)
            AutomationsExpandable(startsExpanded: expandedAtLaunch == "show-error") {
                Text(text)
                    .font(.hermesMonoSmall)
                    .foregroundStyle(.hermesInkSecondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var runsSection: some View {
        AutomationsGroup("Recent runs") {
            if let runs = runs.value {
                if runs.isEmpty {
                    Text("No runs yet. Each time this job runs, the run shows up here as a thread you can open.")
                        .font(.hermesSubheadline)
                        .foregroundStyle(.hermesInkSecondary)
                } else {
                    ForEach(showsAllRuns ? runs : Array(runs.prefix(Self.runsShownAtFirst))) { run in
                        CronJobRunRow(run: run) { model.openRun(run, in: app) }
                    }
                    if !showsAllRuns, runs.count > Self.runsShownAtFirst {
                        Button("Show \(runs.count - Self.runsShownAtFirst) earlier runs") {
                            showsAllRuns = true
                        }
                        .buttonStyle(.borderless)
                        .font(.hermesSubheadline.weight(.semibold))
                        .foregroundStyle(.hermesAccent)
                        .frame(maxWidth: .infinity, minHeight: Layout.minTapTarget - Spacing.md * 2, alignment: .leading)
                    }
                }
            } else if let error = runs.error {
                InlineBanner(.warning, "Couldn’t load the runs", message: error.localizedDescription, actionTitle: "Try again") {
                    Task { await reloadRuns() }
                }
            } else {
                HStack(spacing: Spacing.md) {
                    ProgressView()
                    Text("Loading runs…")
                        .font(.hermesSubheadline)
                        .foregroundStyle(.hermesInkSecondary)
                }
            }
        }
        .id(Anchor.runs)
    }

    @ViewBuilder private var instructionsSection: some View {
        if !job.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            AutomationsGroup("Instructions") {
                AutomationsExpandable(startsExpanded: expandedAtLaunch == "show-all") {
                    MarkdownText(job.prompt)
                }
                .id(Anchor.instructions)
            }
        }
        if let script = job.script {
            AutomationsGroup(job.noAgent ? "Script it runs instead of Hermes" : "Script it runs first") {
                MonoBlock(script, wraps: true)
                    .listRowSeparator(.hidden)
            }
        }
    }

    @ViewBuilder private var detailsSection: some View {
        let botName = app.hasMultipleProfiles ? job.profile.map { name in app.profiles.first { $0.name == name }?.title ?? name } : nil
        if job.model != nil || !job.skills.isEmpty || botName != nil || job.createdAt != nil || job.pausedReason != nil {
            AutomationsGroup("Details") {
                if let model = job.model {
                    KeyValueRow("Model", value: job.provider.map { "\(model) · \($0)" } ?? model)
                }
                if !job.skills.isEmpty {
                    KeyValueRow(job.skills.count == 1 ? "Skill" : "Skills", value: job.skills.joined(separator: ", "))
                }
                if let botName {
                    KeyValueRow("Bot", value: botName)
                }
                if let reason = job.pausedReason {
                    KeyValueRow("Paused because", value: reason)
                }
                if let created = job.createdAt {
                    KeyValueRow("Created", value: created.formatted(date: .abbreviated, time: .omitted))
                }
            }
        }
    }

    private var deleteSection: some View {
        Section {
            Button("Delete job", role: .destructive) {
                model.pendingAction = .delete(job)
            }
            .buttonStyle(.hermesSecondary)
            .disabled(isBusy)
            .padding(.top, Spacing.lg)
            .automationsDetailRow()
            .hermesListRow()
            .listRowSeparator(.hidden)
            .id(Anchor.bottom)
        }
    }

    // MARK: State

    private var stateDot: (status: StatusDot.Status, words: String) {
        if watch?.isWatching == true { return (.busy, "Starting now") }
        if case .started(let run) = watch?.phase, run.isActive { return (.busy, "Running now") }
        if job.isRunning { return (.busy, "Running now") }
        if job.isFinished { return (.idle, "Finished") }
        if job.isPaused { return (.idle, "Paused") }
        return (.ok, "Scheduled")
    }

    private enum Anchor: Hashable { case runs, instructions, bottom }

    // MARK: Loading

    private func reload() async {
        guard !model.isSample || model.isShowcase else { return }
        await model.refresh(snapshot, using: app.client)
        await reloadRuns()
    }

    private func reloadRuns() async {
        #if DEBUG
        // The showcase set's history follows what is done to the job (a "Run now" adds a run).
        if model.isShowcase, let made = AutomationsShowcase.runs(for: job) {
            runs.set(made)
            return
        }
        #endif
        guard !model.isSample else { return }
        let job = job
        let client = app.client
        await runs.load {
            guard let client else { throw HermesError.notConnected }
            return try await client.cronRuns(jobID: job.id, profile: job.profile)
        }
    }

    /// DEBUG launch routes: open a confirmation, scroll somewhere, or exercise the throwaway test job.
    private func runDebugStep(_ proxy: ScrollViewProxy) async {
        #if DEBUG
        guard let step = debugStep else { return }
        debugStep = nil
        switch step {
        case "confirm-run": model.pendingAction = .runNow(job)
        case "confirm-pause", "confirm-resume": model.pendingAction = .toggle(job)
        case "confirm-delete": model.pendingAction = .delete(job)
        case "runs": proxy.scrollTo(Anchor.runs, anchor: .top)
        case "instructions", "show-all": proxy.scrollTo(Anchor.instructions, anchor: .top)
        case "bottom": proxy.scrollTo(Anchor.bottom, anchor: .bottom)
        case "open-run":
            if let run = runs.value?.first(where: { $0.source == "cron" }) { model.openRun(run, in: app) }
        case "close":
            // What deleting the open job does to the navigation, without deleting anything.
            try? await Task.sleep(for: .milliseconds(1500))
            if model.isOpen(job) { model.openJob = nil }
        case "run":
            // Only the showcase set plays a "Run now" through, on made-up data.
            guard model.isShowcase else { return }
            model.perform(.runNow(job), using: app.client)
        case "pause", "resume", "delete":
            // Writes are only ever exercised on the throwaway job, or on the showcase set,
            // where they change made-up data and nothing else.
            guard AutomationsDebug.isTestJob(job) || model.isShowcase else { return }
            if step == "delete" {
                model.perform(.delete(job), using: app.client)
            } else {
                await model.setPaused(step == "pause", job: job, using: app.client)
            }
        default: break
        }
        #endif
    }
}

/// A value on the trailing side of a `KeyValueRow`, in the row's own type style.
private struct AutomationsValueText: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.hermesSubheadline)
            .foregroundStyle(.hermesInk)
            .monospacedDigit()
    }
}

/// One past run: when, how long it took and how much was said. Opens the run's thread.
struct CronJobRunRow: View {
    let run: SessionSummary
    let open: () -> Void

    /// Hermes also lists runs that never became a thread (they failed before starting, or only ran a script).
    private var hasThread: Bool { run.source != "cron_output" && !run.id.hasPrefix("cron_output:") }

    var body: some View {
        if hasThread {
            Button(action: open) {
                HStack(alignment: .center, spacing: Spacing.md) {
                    summary
                    Image(systemName: "chevron.right")
                        .font(.hermesFootnote.weight(.semibold))
                        .foregroundStyle(.hermesInkTertiary)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens this run’s thread")
        } else {
            summary
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(run.startedAt.map { AutomationsTimeFormat.absoluteWithDay($0) } ?? "Unknown time")
                .font(.hermesBody)
                .foregroundStyle(.hermesInk)
                .monospacedDigit()
            if run.isActive {
                StatusDot(.busy, label: "Running now")
            } else if hasThread {
                Text(facts)
                    .font(.hermesFootnote)
                    .foregroundStyle(.hermesInkSecondary)
                    .monospacedDigit()
            } else {
                let note = CronJobRunNote(title: run.title)
                StatusDot(note.status, label: note.words)
                if let detail = note.detail {
                    Text(detail)
                        .font(.hermesFootnote)
                        .foregroundStyle(.hermesInkSecondary)
                        .lineLimit(4)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// "21 sec · 9 messages".
    private var facts: String {
        var parts: [String] = []
        if let start = run.startedAt, let end = run.endedAt, end >= start {
            parts.append(AutomationsTimeFormat.duration(end.timeIntervalSince(start)))
        }
        parts.append(AutomationsTimeFormat.count(run.messageCount, "message"))
        return parts.joined(separator: " · ")
    }
}

/// How a run with no thread ended, read from the title Hermes gives it: "FAILED · reason".
nonisolated struct CronJobRunNote: Hashable, Sendable {
    let status: StatusDot.Status
    let words: String
    let detail: String?

    init(title: String?) {
        let pieces = (title ?? "").split(separator: "·", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        let label = pieces.first?.uppercased() ?? ""
        let rest = pieces.count > 1 ? pieces[1] : nil
        switch label {
        case "FAILED":
            status = .error
            words = "Failed before it started a thread"
        case "CANCELLED":
            status = .warn
            words = "Stopped before it finished"
        case "MISSED":
            status = .warn
            words = "Missed: the Mac wasn’t running Hermes"
        case "COMPLETED", "OK":
            status = .ok
            words = "Ran without a thread"
        default:
            status = .idle
            words = "Ran without a thread"
        }
        detail = rest.flatMap { $0.isEmpty ? nil : AutomationsErrorSummary.brief($0, limit: 220) }
    }
}

#if DEBUG
#Preview("Job, delivery failed") {
    NavigationStack {
        CronJobDetailView(
            job: AutomationsDebug.sampleJobs[1], model: AutomationsDebug.sampleModel(), sampleRuns: AutomationsDebug.sampleRuns)
    }
    .environment(AppModel.preview(status: .connected))
}

#Preview("Job, never ran") {
    NavigationStack {
        CronJobDetailView(job: AutomationsDebug.sampleJobs[5], model: AutomationsDebug.sampleModel(), sampleRuns: [])
    }
    .environment(AppModel.preview(status: .connected))
}
#endif
