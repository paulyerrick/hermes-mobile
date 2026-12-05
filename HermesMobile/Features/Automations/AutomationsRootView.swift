import HermesKit
import SwiftUI

/// Root of the Automations tab: everything Hermes does on its own.
///
/// Scheduled jobs come first, soonest next run at the top, then the paused ones,
/// then the inbound webhooks. It is the tab's root: the whole screen in one stack,
/// the leading column when the tab shows two.
///
/// Which job is open (`model.openJob`) and which action is waiting to be confirmed
/// (`model.pendingAction`) are kept in the model, one copy for both layouts. A row
/// opens its job by setting that state, which is how the list knows which row to
/// mark while the job shows beside it.
struct AutomationsRootView: View {
    @Environment(AppModel.self) private var app
    @State private var model: AutomationsModel
    @State private var pendingWebhookToggle: WebhookToggleRequest?
    @State private var newJobSheet: NewJobSheet?
    @State private var showsSelfCheck = false

    init() {
        #if DEBUG
        _model = State(initialValue: AutomationsDebug.launchSampleModel() ?? AutomationsModel())
        #else
        _model = State(initialValue: AutomationsModel())
        #endif
    }

    /// For previews: a screen over data that never talks to a Mac.
    init(model: AutomationsModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        @Bindable var model = model
        ScrollViewReader { proxy in
            LoaderView(model.jobs, loadingLabel: "Loading scheduled jobs…", retry: { await model.reload(using: app.client) }) { jobs in
                content(AutomationsJobGroups(jobs))
            }
            .task(id: app.changes(.cron)) {
                await model.reloadJobs(using: app.client)
                await runDebugRoute(proxy)
            }
            // A job opened from somewhere other than its row (the overview, the new-job
            // form) may be out of sight: bring its row into view, moving no further than needed.
            .onChange(of: model.openJob?.job.id) { _, id in
                guard let id else { return }
                withAnimation { proxy.scrollTo(id) }
            }
            // Webhooks are one of the Mac's channels, so they reload when the channels change.
            .task(id: app.changes(.platforms)) {
                await model.reloadWebhooks(using: app.client)
            }
        }
        .hermesScreenBackground()
        .navigationTitle("Automations")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    newJobSheet = freshJobSheet()
                } label: {
                    Label("New scheduled job", systemImage: "plus")
                }
            }
        }
        // The detail column's overview is created by the shell, apart from this view.
        .onAppear { AutomationsColumns.shared.show(model) }
        .navigationDestination(item: $model.openJob) { destination($0) }
        .navigationDestination(isPresented: $showsSelfCheck) {
            #if DEBUG
            CronScheduleSelfCheckView()
            #endif
        }
        .sheet(item: $newJobSheet) { sheet in
            NewCronJobView(
                model: model, form: sheet.form, deliveryOptions: sheet.deliveryOptions, savesAtOnce: sheet.savesAtOnce,
                startsAtBottom: sheet.startsAtBottom
            ) { created in
                model.open(created)
            }
        }
        .cronJobConfirmation(from: model, asksHere: model.openJob == nil, using: app.client)
        .webhookToggleConfirmation($pendingWebhookToggle) { request in
            Task { await model.setWebhook(request.hook, enabled: request.enable, using: app.client) }
        }
    }

    // MARK: Content

    @ViewBuilder private func content(_ groups: AutomationsJobGroups) -> some View {
        let webhooks = model.webhooks.value
        if groups.isEmpty, webhooks?.subscriptions.isEmpty == true, webhooks?.enabled == true, model.notice == nil {
            EmptyStateView(
                symbol: "calendar.badge.clock",
                title: "Nothing scheduled yet",
                message: "Jobs \(app.agentName) runs on its own show up here: a morning briefing, a weekly review, a reminder. Create one here, or ask \(app.agentName) to set one up in any thread.",
                actionTitle: "New scheduled job"
            ) {
                newJobSheet = freshJobSheet()
            }
        } else {
            List {
                noticeSection
                jobSection("Up next", groups.upNext)
                jobSection("Paused", groups.paused)
                jobSection("Finished", groups.finished)
                if groups.isEmpty {
                    AutomationsGroup("Scheduled jobs") {
                        Text("No scheduled jobs yet. Tap + to create one, or ask \(app.agentName) to set one up in any thread.")
                            .font(.hermesSubheadline)
                            .foregroundStyle(.hermesInkSecondary)
                    }
                }
                webhookSection
            }
            .hermesListStyle()
            .refreshable {
                model.clearSettledNotices()
                await model.reload(using: app.client)
            }
        }
    }

    /// Banners about what the owner just did: a failed action, a run that was started.
    @ViewBuilder private var noticeSection: some View {
        let watched = model.runWatches.keys.sorted().compactMap { id in
            model.job(id: id).flatMap { job in model.runWatches[id].map { (job, $0) } }
        }
        if model.notice != nil || !watched.isEmpty {
            Section {
                if let notice = model.notice {
                    InlineBanner(notice.kind, notice.title, message: notice.message, actionTitle: "Dismiss") {
                        model.notice = nil
                    }
                }
                ForEach(watched, id: \.0.id) { job, watch in
                    CronJobRunWatchBanner(
                        job: job, watch: watch, openRun: model.isShowcase ? nil : { model.openRun($0, in: app) },
                        dismiss: { model.dismissRunWatch(jobID: job.id) })
                }
            }
            .hermesListRow()
            .listRowSeparator(.hidden)
        }
    }

    @ViewBuilder private func jobSection(_ title: String, _ jobs: [CronJob]) -> some View {
        if !jobs.isEmpty {
            AutomationsGroup(title, count: jobs.count) {
                ForEach(jobs) { job in
                    // A button that sets the open job, not a value link: the list has to
                    // know which job is open to mark its row in the two-column layout.
                    // It keeps the list's own button style, which makes the whole row the target.
                    Button {
                        model.open(job)
                    } label: {
                        CronJobRow(
                            job: job,
                            isBusy: model.busyJobIDs.contains(job.id),
                            isStarting: model.runWatches[job.id]?.isWatching == true,
                            botName: botName(for: job))
                    }
                    .hermesSelectedRow(model.isOpen(job))
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button {
                            model.pendingAction = .toggle(job)
                        } label: {
                            Label(job.isPaused ? "Resume" : "Pause", systemImage: job.isPaused ? "play.fill" : "pause.fill")
                        }
                        .tint(job.isPaused ? .hermesOK : .hermesWarn)
                        Button {
                            model.pendingAction = .runNow(job)
                        } label: {
                            Label("Run now", systemImage: "bolt.fill")
                        }
                        .tint(.hermesAccentFill)
                    }
                    .contextMenu {
                        Button {
                            model.pendingAction = .runNow(job)
                        } label: {
                            Label("Run now", systemImage: "bolt")
                        }
                        Button {
                            model.pendingAction = .toggle(job)
                        } label: {
                            Label(job.isPaused ? "Resume schedule" : "Pause schedule", systemImage: job.isPaused ? "play" : "pause")
                        }
                        Button(role: .destructive) {
                            model.pendingAction = .delete(job)
                        } label: {
                            Label("Delete job", systemImage: "trash")
                        }
                    }
                }
            }
        }
    }

    private var webhookSection: some View {
        AutomationsGroup("Webhooks", count: model.webhooks.value.flatMap { $0.subscriptions.isEmpty ? nil : $0.subscriptions.count }) {
            if let list = model.webhooks.value {
                if !list.enabled {
                    InlineBanner(
                        .warning, "Webhooks are turned off on your Mac",
                        message: "Nothing below will answer a call until the Webhooks channel is switched on in \(app.agentName).")
                        .listRowSeparator(.hidden)
                }
                if list.subscriptions.isEmpty {
                    Text("No webhooks. A webhook gives an outside service an address to call when something happens, and \(app.agentName) runs in response. Ask \(app.agentName) to create one.")
                        .font(.hermesSubheadline)
                        .foregroundStyle(.hermesInkSecondary)
                } else {
                    ForEach(list.subscriptions) { hook in
                        WebhookRow(hook: hook, isBusy: model.busyWebhookNames.contains(hook.name)) { enable in
                            pendingWebhookToggle = WebhookToggleRequest(hook: hook, enable: enable)
                        }
                    }
                }
            } else if let error = model.webhooks.error {
                InlineBanner(.warning, "Couldn’t load webhooks", message: error.localizedDescription, actionTitle: "Try again") {
                    Task { await model.reloadWebhooks(using: app.client) }
                }
                .listRowSeparator(.hidden)
            } else {
                HStack(spacing: Spacing.md) {
                    ProgressView()
                    Text("Loading webhooks…")
                        .font(.hermesSubheadline)
                        .foregroundStyle(.hermesInkSecondary)
                }
            }
        }
    }

    private func destination(_ route: CronJobRoute) -> some View {
        CronJobDetailView(job: route.job, model: model, sampleRuns: sampleRuns(for: route.job), debugStep: route.debugStep)
            // In two columns one job replaces another in place; each gets a screen (and run history) of its own.
            .id(route.job.id)
    }

    // MARK: Helpers

    /// The new-job sheet as the + button opens it. The form asks the Mac where results can
    /// go; the showcase set has no Mac to ask, so it brings its own answer.
    private func freshJobSheet() -> NewJobSheet {
        #if DEBUG
        if model.isShowcase { return NewJobSheet(deliveryOptions: AutomationsShowcase.deliveryOptions) }
        #endif
        return NewJobSheet()
    }

    /// The owning bot's name, only when the Mac has more than one bot.
    private func botName(for job: CronJob) -> String? {
        guard app.hasMultipleProfiles, let name = job.profile else { return nil }
        return app.profiles.first { $0.name == name }?.title ?? name
    }

    private func sampleRuns(for job: CronJob) -> [SessionSummary]? {
        #if DEBUG
        if model.isSample { return AutomationsDebug.runs(for: job) }
        #endif
        return nil
    }

    // MARK: DEBUG launch routes

    /// Opens the screen or state a `-debugRoute` asked for, once, after the jobs have loaded.
    private func runDebugRoute(_ proxy: ScrollViewProxy) async {
        #if DEBUG
        guard let jobs = model.jobs.value else { return }
        let route = AutomationsDebug.takeRoute()
        guard let first = route.first else { return }
        let rest = Array(route.dropFirst())

        switch first {
        case "selfcheck":
            showsSelfCheck = true
        case "job":
            guard let job = AutomationsDebug.pick(rest.first, from: jobs) else { return }
            model.openJob = CronJobRoute(job: job, debugStep: rest.dropFirst().first)
        case "switch":
            // One job, then another in its place, as tapping a second row does in two columns.
            guard let first = AutomationsDebug.pick(rest.first, from: jobs),
                  let second = AutomationsDebug.pick(rest.dropFirst().first, from: jobs)
            else { return }
            model.open(first)
            try? await Task.sleep(for: .milliseconds(1500))
            model.open(second)
        case "confirm":
            guard let job = AutomationsDebug.pick(rest.dropFirst().first, from: jobs) else { return }
            // `confirm/<action>/<which>/open` asks with that job's screen open, as its own buttons do.
            if rest.contains("open") {
                model.open(job)
                try? await Task.sleep(for: .milliseconds(800))
            }
            switch rest.first {
            case "run": model.pendingAction = .runNow(job)
            case "delete": model.pendingAction = .delete(job)
            default: model.pendingAction = .toggle(job)
            }
        case "webhook":
            await debugScroll(proxy, to: .webhooks)
            if rest.first == "confirm", let hook = model.webhooks.value?.subscriptions.first {
                pendingWebhookToggle = WebhookToggleRequest(hook: hook, enable: !hook.enabled)
            }
        case "scroll":
            switch rest.first {
            case "paused": await debugScroll(proxy, to: .paused)
            case "finished": await debugScroll(proxy, to: .finished)
            default: await debugScroll(proxy, to: .webhooks)
            }
        case "new":
            newJobSheet = NewJobSheet(
                form: AutomationsDebug.form(route: rest),
                deliveryOptions: model.isSample ? AutomationsDebug.deliveryOptions(for: model) : [.local],
                startsAtBottom: rest.contains("bottom"))
        case "test":
            // The one throwaway job this app is allowed to write: create it through the form's own save path.
            guard rest.first == "create" else { return }
            if let existing = jobs.first(where: AutomationsDebug.isTestJob) {
                model.open(existing)
            } else {
                newJobSheet = NewJobSheet(form: AutomationsDebug.testJobForm(), savesAtOnce: rest.contains("save"))
            }
        default:
            break
        }
        #endif
    }
}

#if DEBUG
extension AutomationsRootView {
    fileprivate enum Anchor: Hashable { case upNext, paused, finished, webhooks }

    /// Scrolls the list so a group's first row sits just under its header. Waits for the
    /// list to exist (and the webhooks to load) first, since routes run right after launch.
    fileprivate func debugScroll(_ proxy: ScrollViewProxy, to anchor: Anchor) async {
        if anchor == .webhooks, model.webhooks.value == nil { await model.reloadWebhooks(using: app.client) }
        try? await Task.sleep(for: .milliseconds(500))
        let groups = AutomationsJobGroups(model.jobs.value ?? [])
        let firstRow: String? =
            switch anchor {
            case .upNext: groups.upNext.first?.id
            case .paused: groups.paused.first?.id
            case .finished: groups.finished.first?.id
            case .webhooks: model.webhooks.value?.subscriptions.first?.id
            }
        if let firstRow { proxy.scrollTo(firstRow, anchor: UnitPoint(x: 0.5, y: 0.12)) }
        try? await Task.sleep(for: .milliseconds(400))
    }
}
#endif

/// A job's own screen as a navigation value.
struct CronJobRoute: Hashable {
    let job: CronJob
    /// DEBUG launch routes: something for the screen to do once it is up.
    var debugStep: String?

    static func == (lhs: CronJobRoute, rhs: CronJobRoute) -> Bool {
        lhs.job.id == rhs.job.id && lhs.debugStep == rhs.debugStep
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(job.id)
        hasher.combine(debugStep)
    }
}

/// One presentation of the new-job sheet and what it starts with.
private struct NewJobSheet: Identifiable {
    let id = UUID()
    var form = NewCronJobForm()
    var deliveryOptions: [CronDeliveryOption] = [.local]
    var savesAtOnce = false
    var startsAtBottom = false
}

#if DEBUG
#Preview("Automations") {
    NavigationStack { AutomationsRootView(model: AutomationsDebug.sampleModel()) }
        .environment(AppModel.preview(status: .connected))
}

#Preview("Automations, empty") {
    NavigationStack { AutomationsRootView(model: AutomationsDebug.sampleModel(variant: "empty")) }
        .environment(AppModel.preview(status: .connected))
}
#endif
