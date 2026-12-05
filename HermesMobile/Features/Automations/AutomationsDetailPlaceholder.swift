import HermesKit
import Observation
import SwiftUI

/// What the Automations tab's detail column shows before anything has been opened
/// (two-column layout only: the iPhone Duo's inner display). It is the root of
/// the detail column's stack, so it has a navigation bar of its own.
///
/// Rather than an empty column it shows what the compact list beside it leaves out:
/// which jobs need attention and why, what runs next, and what ran most recently.
/// Every row opens its job. It is built from what the list has already loaded.
struct AutomationsDetailPlaceholder: View {
    var body: some View {
        Group {
            if let model = AutomationsColumns.shared.model, let jobs = model.jobs.value {
                if jobs.isEmpty {
                    EmptyStateView(
                        symbol: "calendar.badge.clock", title: "No scheduled jobs",
                        message: "A job you create opens here, with its runs and controls.")
                } else {
                    AutomationsOverview(model: model, jobs: jobs)
                }
            } else {
                // Still loading, or the list could not load: it says so itself, beside this.
                EmptyStateView(symbol: "calendar.badge.clock", title: "No job selected", message: "Pick a scheduled job to see its runs and controls.")
            }
        }
        .hermesScreenBackground()
    }
}

/// Hands the model behind the list to the detail column's placeholder.
///
/// The shell creates the placeholder on its own, with no arguments, so the two
/// columns cannot be given the same model the usual way. The tab's root registers
/// its model here when it appears and the placeholder reads it. Held weakly: when
/// the tab goes away (unpairing), so does its model.
@Observable
final class AutomationsColumns {
    static let shared = AutomationsColumns()

    var model: AutomationsModel? {
        access(keyPath: \.model)
        return current
    }

    @ObservationIgnored private weak var current: AutomationsModel?

    func show(_ model: AutomationsModel) {
        guard current !== model else { return }
        withMutation(keyPath: \.model) { current = model }
    }
}

/// The overview itself: a sentence of totals, then the jobs worth a look.
private struct AutomationsOverview: View {
    let model: AutomationsModel
    let jobs: [CronJob]

    /// A glance, not a second list: the list beside it has every job.
    private static let recentShown = 3

    var body: some View {
        // Relative times ("in 2 hours") stay current while the overview is on screen.
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let now = context.date
            let groups = AutomationsJobGroups(jobs)
            let troubled = (groups.upNext + groups.paused + groups.finished).filter { $0.outcome.needsAttention }
            let recent = jobs.filter { $0.lastRunAt != nil }
                .sorted { ($0.lastRunAt ?? .distantPast) > ($1.lastRunAt ?? .distantPast) }
                .prefix(Self.recentShown)

            List {
                Section {
                    Text(Self.totals(groups, webhooks: model.webhooks.value))
                        .font(.hermesTitle3)
                        .foregroundStyle(.hermesInk)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, Spacing.sm)
                        .automationsDetailRow()
                        .hermesListRow()
                        .listRowSeparator(.hidden)
                }

                AutomationsGroup("Needs attention", count: troubled.isEmpty ? nil : troubled.count) {
                    if troubled.isEmpty {
                        StatusDot(.ok, label: jobs.contains { $0.lastRunAt != nil } ? "Every job’s last run went through." : "Nothing has run yet.")
                    } else {
                        ForEach(troubled) { job in
                            row(job) { TroubledJobSummary(job: job, now: now) }
                        }
                    }
                }

                if let next = groups.upNext.first {
                    AutomationsGroup("Runs next") {
                        row(next) { NextJobSummary(job: next, isStarting: model.runWatches[next.id]?.isWatching == true, now: now) }
                    }
                }

                if !recent.isEmpty {
                    AutomationsGroup("Ran most recently") {
                        ForEach(recent) { job in
                            row(job) { RecentJobSummary(job: job, now: now) }
                        }
                    }
                }
            }
            .hermesListStyle()
        }
        .navigationTitle("Overview")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// A row that opens its job in this column, the same way its row in the list does.
    private func row<Label: View>(_ job: CronJob, @ViewBuilder label: () -> Label) -> some View {
        Button {
            model.open(job)
        } label: {
            HStack(alignment: .center, spacing: Spacing.md) {
                label()
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.hermesFootnote.weight(.semibold))
                    .foregroundStyle(.hermesInkTertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        // The list's own button style: the whole row is the target.
        .accessibilityHint("Opens this job")
    }

    /// "9 jobs are on a schedule and 3 are paused. 2 webhooks are listening."
    static func totals(_ groups: AutomationsJobGroups, webhooks: WebhookList?) -> String {
        let scheduled = groups.upNext.count
        let paused = groups.paused.count
        var sentence =
            switch scheduled {
            case 0: "No jobs are on a schedule"
            case 1: "1 job is on a schedule"
            default: "\(scheduled) jobs are on a schedule"
            }
        if paused > 0 { sentence += paused == 1 ? " and 1 is paused" : " and \(paused) are paused" }
        sentence += "."
        if let webhooks, webhooks.enabled {
            let listening = webhooks.subscriptions.filter(\.enabled).count
            if listening > 0 { sentence += listening == 1 ? " 1 webhook is listening." : " \(listening) webhooks are listening." }
        }
        return sentence
    }
}

/// A job whose last run failed or was not delivered: what happened, when, and why.
private struct TroubledJobSummary: View {
    let job: CronJob
    let now: Date

    var body: some View {
        let outcome = job.outcome
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(job.displayName)
                .font(.hermesHeadline)
                .foregroundStyle(.hermesInk)
            StatusDot(outcome.status, label: CronJobTiming.lastRunLine(for: job, outcome: outcome, now: now))
            if let reason = outcome.reason {
                Text(reason)
                    .font(.hermesFootnote)
                    .foregroundStyle(outcome.kind == .failed ? .hermesError : .hermesWarn)
                    .lineLimit(3)
            }
        }
    }
}

/// The job that runs soonest: when, on what schedule, and where the result goes.
private struct NextJobSummary: View {
    let job: CronJob
    let isStarting: Bool
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(job.displayName)
                .font(.hermesHeadline)
                .foregroundStyle(.hermesInk)
            Text(CronJobTiming.nextRunLine(for: job, isStarting: isStarting, now: now))
                .font(.hermesSubheadline.weight(.medium))
                .foregroundStyle(.hermesInk)
                .monospacedDigit()
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.md) {
                    schedule
                    Spacer(minLength: 0)
                    AutomationsDeliveryLabel(delivery: job.delivery)
                }
                .lineLimit(1)
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    schedule
                    AutomationsDeliveryLabel(delivery: job.delivery)
                }
            }
        }
    }

    // A schedule this app cannot put into words is shown as written, and looks like it.
    private var schedule: some View {
        Text(job.schedulePhrase())
            .font(job.plainSchedule() == nil ? .hermesMonoSmall : .hermesSubheadline)
            .foregroundStyle(.hermesInkSecondary)
    }
}

/// A job that ran lately: how it went and how long ago.
private struct RecentJobSummary: View {
    let job: CronJob
    let now: Date

    var body: some View {
        let outcome = job.outcome
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.md) {
                name
                Spacer(minLength: 0)
                StatusDot(outcome.status, label: CronJobTiming.lastRunLine(for: job, outcome: outcome, now: now))
            }
            .lineLimit(1)
            VStack(alignment: .leading, spacing: Spacing.xs) {
                name
                StatusDot(outcome.status, label: CronJobTiming.lastRunLine(for: job, outcome: outcome, now: now))
            }
        }
    }

    private var name: some View {
        Text(job.displayName)
            .font(.hermesBody)
            .foregroundStyle(.hermesInk)
    }
}

#if DEBUG
#Preview("Overview") {
    let model = AutomationsDebug.sampleModel()
    NavigationStack { AutomationsOverview(model: model, jobs: AutomationsDebug.sampleJobs) }
        .environment(AppModel.preview(status: .connected))
}
#endif
