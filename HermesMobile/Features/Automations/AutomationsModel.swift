import Foundation
import HermesKit
import Observation

/// Something the owner should know about an action they just took, shown as a banner.
nonisolated struct AutomationsNotice: Hashable, Sendable {
    var kind: InlineBanner.Kind
    var title: String
    var message: String?
}

/// Follows one "Run now" from the request until the run shows up in the job's history.
nonisolated struct CronJobRunWatch: Hashable, Sendable {
    enum Phase: Hashable, Sendable {
        /// The Mac was asked; no new run has shown up yet.
        case starting
        /// A new run is in the job's history.
        case started(SessionSummary)
        /// The Mac reported the run finished, without a thread for it.
        case finished
        /// A minute passed and nothing new showed up.
        case unconfirmed
        case failed(String)
    }

    var phase: Phase = .starting
    /// Moves on every check of the Mac, so a screen can refresh alongside.
    var checks = 0
    /// The Mac has answered the request, which it only does once the run is over.
    var requestAnswered = false
    /// Tells this watch apart from an earlier one for the same job whose request is still out.
    let token = UUID()

    var isWatching: Bool { phase == .starting }
}

/// The Automations tab's data and the actions on it.
///
/// One instance backs the list and every screen pushed from it, so a change made
/// on a job's own screen is already in the list when the owner goes back. Each
/// action updates what is on screen first, then asks the Mac, and puts things
/// back with the reason if the Mac refuses.
@Observable
final class AutomationsModel {
    let jobs: Loader<[CronJob]>
    let webhooks: Loader<WebhookList>

    /// Jobs with a pause, resume or delete request in flight.
    private(set) var busyJobIDs: Set<String> = []
    /// Webhooks with an on/off request in flight, by name.
    private(set) var busyWebhookNames: Set<String> = []
    private(set) var runWatches: [String: CronJobRunWatch] = [:]
    /// The latest failed action. Cleared by the next action or a refresh.
    var notice: AutomationsNotice?

    /// The job whose screen is open: pushed on top of the list in one stack, beside it in
    /// two columns. It lives here, not in a view, so the list (which marks the open row),
    /// the open screen and the detail column's overview all read the same value, and it
    /// carries over unchanged when the device opens or closes.
    var openJob: CronJobRoute?
    /// A pause, resume, run or delete waiting for the owner's go-ahead, whichever screen
    /// asked. Kept here so the question is not tied to that screen: see `cronJobConfirmation(from:asksHere:using:)`.
    var pendingAction: CronJobAction?

    /// True for a model filled with sample data, which never talks to a Mac.
    let isSample: Bool
    /// True for the showcase set (DEBUG builds only): made-up data that is shown to other
    /// people. What is done to it happens to the made-up data instead of being refused, so
    /// no screen ends up reporting a failure, and nothing leaves the app.
    let isShowcase: Bool

    @ObservationIgnored private var watchTasks: [String: Task<Void, Never>] = [:]

    init() {
        jobs = Loader()
        webhooks = Loader()
        isSample = false
        isShowcase = false
    }

    /// A model that only ever shows the given data: for previews and DEBUG sample routes.
    init(sampleJobs: [CronJob], webhooks sampleWebhooks: WebhookList?, isShowcase: Bool = false) {
        jobs = Loader(sampleJobs)
        webhooks = Loader(sampleWebhooks)
        isSample = true
        self.isShowcase = isShowcase
        #if DEBUG
        if isShowcase { keepShowcaseTime() }
        #endif
    }

    func job(id: String) -> CronJob? {
        jobs.value?.first { $0.id == id }
    }

    // MARK: Navigation and confirmed actions

    func open(_ job: CronJob) {
        openJob = CronJobRoute(job: job)
    }

    func isOpen(_ job: CronJob) -> Bool {
        openJob?.job.id == job.id
    }

    /// Opens a run's thread in the Threads tab. A showcase run has no thread anywhere, and
    /// the Threads tab would go looking for it on the paired Mac, so it opens nothing.
    func openRun(_ run: SessionSummary, in app: AppModel) {
        guard !isShowcase else { return }
        app.openThread(run)
    }

    /// Carries out an action the owner has confirmed.
    func perform(_ action: CronJobAction, using client: HermesClient?) {
        switch action {
        case .pause(let job):
            Task { await setPaused(true, job: job, using: client) }
        case .resume(let job):
            Task { await setPaused(false, job: job, using: client) }
        case .runNow(let job):
            runNow(job, using: client)
        case .delete(let job):
            // Leave its screen first; if the Mac refuses, the list puts the job back and says why.
            if isOpen(job) { openJob = nil }
            Task { await delete(job, using: client) }
        }
    }

    // MARK: Loading

    func reload(using client: HermesClient?) async {
        await reloadJobs(using: client)
        await reloadWebhooks(using: client)
    }

    func reloadJobs(using client: HermesClient?) async {
        guard !isSample else { return }
        await jobs.load {
            guard let client else { throw HermesError.notConnected }
            return try await client.cronJobs()
        }
    }

    func reloadWebhooks(using client: HermesClient?) async {
        guard !isSample else { return }
        await webhooks.load {
            guard let client else { throw HermesError.notConnected }
            return try await client.webhooks()
        }
    }

    /// Fetches one job again and puts the fresh copy in the list.
    func refresh(_ job: CronJob, using client: HermesClient?) async {
        guard !isSample, let client, let fresh = try? await client.cronJob(id: job.id, profile: job.profile) else { return }
        replace(fresh, inheritingFrom: job)
    }

    /// Clears banners about things that are over: a refresh starts clean.
    func clearSettledNotices() {
        notice = nil
        runWatches = runWatches.filter { $0.value.isWatching }
    }

    // MARK: Pause and resume

    @discardableResult
    func setPaused(_ paused: Bool, job: CronJob, using client: HermesClient?) async -> Bool {
        guard !busyJobIDs.contains(job.id) else { return false }
        #if DEBUG
        if isShowcase {
            setPausedInShowcase(paused, job: job)
            return true
        }
        #endif
        guard let client, !isSample else {
            notice = AutomationsNotice(kind: .error, title: "Not connected to your Mac", message: HermesError.notConnected.localizedDescription)
            return false
        }
        busyJobIDs.insert(job.id)
        defer { busyJobIDs.remove(job.id) }
        notice = nil

        let before = self.job(id: job.id) ?? job
        var optimistic = before
        optimistic.enabled = !paused
        optimistic.state = paused ? "paused" : "scheduled"
        optimistic.pausedAt = paused ? Date() : nil
        replace(optimistic, inheritingFrom: before)

        do {
            let fresh =
                paused
                ? try await client.pauseCronJob(id: job.id, profile: job.profile)
                : try await client.resumeCronJob(id: job.id, profile: job.profile)
            replace(fresh, inheritingFrom: before)
            return true
        } catch {
            replace(before, inheritingFrom: before)
            notice = AutomationsNotice(
                kind: .error,
                title: paused ? "Couldn’t pause “\(job.displayName)”" : "Couldn’t resume “\(job.displayName)”",
                message: HermesError.wrap(error).localizedDescription)
            return false
        }
    }

    // MARK: Delete

    @discardableResult
    func delete(_ job: CronJob, using client: HermesClient?) async -> Bool {
        guard !busyJobIDs.contains(job.id) else { return false }
        #if DEBUG
        if isShowcase {
            jobs.update { $0.removeAll { $0.id == job.id } }
            watchTasks.removeValue(forKey: job.id)?.cancel()
            runWatches[job.id] = nil
            return true
        }
        #endif
        guard let client, !isSample else {
            notice = AutomationsNotice(kind: .error, title: "Not connected to your Mac", message: HermesError.notConnected.localizedDescription)
            return false
        }
        busyJobIDs.insert(job.id)
        defer { busyJobIDs.remove(job.id) }
        notice = nil

        let removed = self.job(id: job.id) ?? job
        jobs.update { $0.removeAll { $0.id == job.id } }
        do {
            try await client.deleteCronJob(id: job.id, profile: job.profile)
        } catch {
            let wrapped = HermesError.wrap(error)
            // Already gone on the Mac is the outcome that was asked for.
            if case .http(status: 404, _) = wrapped {} else {
                jobs.update { list in
                    if !list.contains(where: { $0.id == removed.id }) { list.append(removed) }
                }
                notice = AutomationsNotice(
                    kind: .error, title: "Couldn’t delete “\(job.displayName)”", message: wrapped.localizedDescription)
                return false
            }
        }
        watchTasks.removeValue(forKey: job.id)?.cancel()
        runWatches[job.id] = nil
        return true
    }

    // MARK: Run now

    /// Asks the Mac to run `job` immediately and follows it until the new run
    /// shows up in the job's history, or a minute passes. Returns at once.
    func runNow(_ job: CronJob, using client: HermesClient?) {
        guard runWatches[job.id]?.isWatching != true else { return }
        #if DEBUG
        if isShowcase {
            runNowInShowcase(job)
            return
        }
        #endif
        guard let client, !isSample else {
            runWatches[job.id] = CronJobRunWatch(phase: .failed(HermesError.notConnected.localizedDescription))
            return
        }
        notice = nil
        let watch = CronJobRunWatch()
        runWatches[job.id] = watch
        watchTasks[job.id]?.cancel()
        watchTasks[job.id] = Task { [weak self] in
            await self?.followRun(of: job, token: watch.token, using: client)
        }
    }

    func dismissRunWatch(jobID: String) {
        guard runWatches[jobID]?.isWatching == false else { return }
        runWatches[jobID] = nil
    }

    private func followRun(of job: CronJob, token: UUID, using client: HermesClient) async {
        let id = job.id
        let asked = Date()
        // What the history holds already, so the new run can be told apart from it.
        let known = (try? await client.cronRuns(jobID: id, profile: job.profile, limit: 10)).map { Set($0.map(\.id)) }

        // The Mac answers this request only once the run has finished, which can
        // take minutes, so nothing waits on it: the loop below watches the history.
        let request = Task { [weak self] in
            do {
                let after = try await client.triggerCronJob(id: id, profile: job.profile)
                self?.replace(after, inheritingFrom: job)
                self?.updateWatch(id, token) { $0.requestAnswered = true }
            } catch {
                let wrapped = HermesError.wrap(error)
                // Timing out only means the run outlasted one request; it is still going on the Mac.
                guard wrapped != .timeout, wrapped != .cancelled else { return }
                self?.updateWatch(id, token) { watch in
                    if watch.isWatching { watch.phase = .failed(wrapped.localizedDescription) }
                }
            }
        }
        defer { if Task.isCancelled { request.cancel() } }

        func stillWatching() -> Bool {
            !Task.isCancelled && runWatches[id]?.token == token && runWatches[id]?.isWatching == true
        }

        let deadline = ContinuousClock.now + .seconds(60)
        while stillWatching(), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .seconds(3))
            guard stillWatching() else { break }

            if let runs = try? await client.cronRuns(jobID: id, profile: job.profile, limit: 10) {
                let fresh = runs.first { run in
                    if let known { return !known.contains(run.id) }
                    return (run.startedAt ?? .distantPast) > asked.addingTimeInterval(-30)
                }
                if let fresh {
                    updateWatch(id, token) { watch in
                        if watch.isWatching { watch.phase = .started(fresh) }
                    }
                }
            }
            if let current = try? await client.cronJob(id: id, profile: job.profile) {
                replace(current, inheritingFrom: job)
            }
            updateWatch(id, token) { $0.checks += 1 }
        }
        updateWatch(id, token) { watch in
            if watch.isWatching { watch.phase = watch.requestAnswered ? .finished : .unconfirmed }
        }
    }

    /// Changes the watch for a job, unless a newer "Run now" has replaced it.
    private func updateWatch(_ jobID: String, _ token: UUID, _ change: (inout CronJobRunWatch) -> Void) {
        guard var watch = runWatches[jobID], watch.token == token else { return }
        change(&watch)
        runWatches[jobID] = watch
    }

    // MARK: Create

    /// Creates the job on the Mac and adds it to the list.
    func create(_ draft: CronJobDraft, profile: String?, using client: HermesClient?) async throws -> CronJob {
        #if DEBUG
        if isShowcase {
            let created = AutomationsShowcase.created(from: draft)
            jobs.update { $0.append(created) }
            return created
        }
        #endif
        guard let client, !isSample else { throw HermesError.notConnected }
        var job = try await client.createCronJob(draft, profile: profile)
        if job.profile == nil { job.profile = profile }
        let created = job
        jobs.update { list in
            list.removeAll { $0.id == created.id }
            list.append(created)
        }
        return created
    }

    // MARK: Webhooks

    func setWebhook(_ hook: WebhookSubscription, enabled: Bool, using client: HermesClient?) async {
        guard !busyWebhookNames.contains(hook.name) else { return }
        #if DEBUG
        if isShowcase {
            setWebhookEnabledLocally(hook.name, enabled)
            return
        }
        #endif
        guard let client, !isSample else {
            notice = AutomationsNotice(kind: .error, title: "Not connected to your Mac", message: HermesError.notConnected.localizedDescription)
            return
        }
        busyWebhookNames.insert(hook.name)
        defer { busyWebhookNames.remove(hook.name) }
        notice = nil

        setWebhookEnabledLocally(hook.name, enabled)
        do {
            try await client.setWebhookEnabled(name: hook.name, enabled: enabled)
        } catch {
            setWebhookEnabledLocally(hook.name, hook.enabled)
            notice = AutomationsNotice(
                kind: .error,
                title: enabled ? "Couldn’t turn on “\(hook.name)”" : "Couldn’t turn off “\(hook.name)”",
                message: HermesError.wrap(error).localizedDescription)
        }
    }

    private func setWebhookEnabledLocally(_ name: String, _ enabled: Bool) {
        webhooks.update { list in
            guard let index = list.subscriptions.firstIndex(where: { $0.name == name }) else { return }
            list.subscriptions[index].enabled = enabled
        }
    }

    #if DEBUG
    /// Puts the model in a state that otherwise takes a live "Run now" or a failed request to reach.
    func debugShow(notice: AutomationsNotice? = nil, runWatches: [String: CronJobRunWatch] = [:]) {
        self.notice = notice
        self.runWatches = runWatches
    }

    // MARK: Showcase: what is done to made-up data

    private func setPausedInShowcase(_ paused: Bool, job: CronJob) {
        var changed = self.job(id: job.id) ?? job
        changed.enabled = !paused
        changed.state = paused ? "paused" : "scheduled"
        changed.pausedAt = paused ? Date() : nil
        changed.nextRunAt = paused ? nil : AutomationsShowcase.nextRun(for: changed)
        replace(changed, inheritingFrom: job)
    }

    /// "Run now" on made-up data: a moment of starting, then the job is under way.
    private func runNowInShowcase(_ job: CronJob) {
        let watch = CronJobRunWatch()
        runWatches[job.id] = watch
        watchTasks[job.id]?.cancel()
        watchTasks[job.id] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, !Task.isCancelled, var running = self.job(id: job.id) else { return }
            let started = Date()
            running.enabled = true
            running.state = "running"
            running.pausedAt = nil
            running.lastRunAt = started
            running.lastStatus = "ok"
            if running.nextRunAt == nil { running.nextRunAt = AutomationsShowcase.nextRun(for: running) }
            self.replace(running, inheritingFrom: job)
            let run = SessionSummary(
                id: "\(job.id)-run-now", source: "cron", title: job.displayName, startedAt: started, messageCount: 4, isActive: true)
            self.updateWatch(job.id, watch.token) { watch in
                watch.phase = .started(run)
                watch.checks += 1
            }
        }
    }

    /// Keeps the made-up schedule moving while the app stays open: a slot that comes round
    /// becomes that job's last run and the job moves on to its next one, as it would on a Mac.
    private func keepShowcaseTime() {
        watchTasks["showcase clock"] = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(20))
                guard let self else { return }
                let now = Date()
                guard self.jobs.value?.contains(where: { !$0.isPaused && ($0.nextRunAt ?? .distantFuture) <= now }) == true else { continue }
                self.jobs.update { list in
                    for index in list.indices where !list[index].isPaused {
                        guard let due = list[index].nextRunAt, due <= now else { continue }
                        if !list[index].isRunning {
                            list[index].lastRunAt = due
                            list[index].lastStatus = "ok"
                        }
                        list[index].nextRunAt = AutomationsShowcase.nextRun(for: list[index], after: now)
                    }
                }
            }
        }
    }
    #endif

    // MARK: Helpers

    /// Puts `job` in the list in place of the copy with the same id. Answers to
    /// single-job requests can leave out which bot owns the job; keep what the list knew.
    private func replace(_ job: CronJob, inheritingFrom known: CronJob) {
        var job = job
        if job.profile == nil { job.profile = known.profile }
        jobs.update { list in
            guard let index = list.firstIndex(where: { $0.id == job.id }) else { return }
            list[index] = job
        }
    }
}
