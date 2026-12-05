import HermesKit
import SwiftUI

/// One scheduled job in the list, on one line: how its last run went (the dot), its
/// name, and when it runs next.
///
/// A dozen jobs have to fit a display about 640 points tall, so a row only grows a
/// second line when there is something to say: the last run failed or was not
/// delivered. Where the job's own screen is not beside the list (one stack), that
/// line is followed by the reason and a long name may wrap once; in two columns
/// the detail column carries both, and the row stays as short as it can.
struct CronJobRow: View {
    let job: CronJob
    /// A pause, resume or delete request for this job is in flight.
    var isBusy = false
    /// "Run now" was just asked for and the run has not shown up yet.
    var isStarting = false
    /// The bot that owns the job, shown when the Mac has more than one.
    var botName: String?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.showsDetailColumn) private var showsDetailColumn
    /// Half of this above the name's baseline is where the dot's middle sits.
    @ScaledMetric(relativeTo: .headline) private var capHeight: CGFloat = 12

    var body: some View {
        // Relative times ("7 hours ago") stay current while the list is on screen.
        TimelineView(.periodic(from: .now, by: 30)) { context in
            content(now: context.date)
                // The row is terse to look at; VoiceOver still gets the whole story.
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spokenSummary(now: context.date))
        }
        .opacity(isBusy ? 0.5 : 1)
    }

    private func content(now: Date) -> some View {
        let outcome = job.outcome
        let dotLift = capHeight / 2
        return HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
            StatusDot(outcome.status)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + dotLift }

            VStack(alignment: .leading, spacing: Spacing.xxs) {
                titleLine(now: now)

                if outcome.needsAttention {
                    Text(CronJobTiming.lastRunLine(for: job, outcome: outcome, now: now))
                        .font(.hermesFootnote.weight(.medium))
                        .foregroundStyle(outcome.kind == .failed ? .hermesError : .hermesWarn)
                        .monospacedDigit()
                    if !showsDetailColumn, let reason = outcome.reason {
                        Text(reason)
                            .font(.hermesFootnote)
                            .foregroundStyle(.hermesInkSecondary)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 4 : 2)
                    }
                }
                if let botName {
                    Text(botName)
                        .font(.hermesFootnote)
                        .foregroundStyle(.hermesInkTertiary)
                        .lineLimit(1)
                }
            }
        }
        // At the largest text sizes a row can outgrow the screen; without this the list
        // squeezes it back by cutting lines short.
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    /// The name, with the next run on the trailing edge. At the largest text sizes the
    /// two do not fit side by side, so the time drops under the name.
    @ViewBuilder private func titleLine(now: Date) -> some View {
        let name = Text(job.displayName)
            .font(.hermesHeadline)
            .foregroundStyle(.hermesInk)
        let when = Text(CronJobTiming.nextRunShort(for: job, isStarting: isStarting, now: now))
            .font(.hermesSubheadline)
            .foregroundStyle(.hermesInkSecondary)
            .monospacedDigit()

        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                name.lineLimit(3)
                when
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                // Beside the job's own screen, which shows the name in full, a long name is cut
                // short like any other row title in that column; on its own it may take a second line.
                name
                    .lineLimit(showsDetailColumn ? 1 : 2)
                    .allowsTightening(true)
                Spacer(minLength: 0)
                when
                    .lineLimit(1)
                    .fixedSize()
                    .layoutPriority(1)
            }
        }
    }

    /// Everything the longer row used to show, for VoiceOver.
    private func spokenSummary(now: Date) -> String {
        let outcome = job.outcome
        var parts = [
            job.displayName,
            CronJobTiming.nextRunLine(for: job, isStarting: isStarting, now: now),
            job.schedulePhrase(),
            CronJobTiming.lastRunLine(for: job, outcome: outcome, now: now),
        ]
        if let reason = outcome.reason { parts.append(reason) }
        parts.append("Delivers to: \(job.delivery.title)")
        if let botName { parts.append(botName) }
        return parts.joined(separator: ". ")
    }
}

/// The time-dependent lines about a job, shared by the list row and the job's own screen.
nonisolated enum CronJobTiming {
    /// "In 2 hours · 4:00 PM", "Paused since Nov 23", "Due now".
    static func nextRunLine(for job: CronJob, isStarting: Bool = false, now: Date = .now) -> String {
        if isStarting { return "Starting now…" }
        if job.isFinished { return "Finished: no more runs" }
        if job.isPaused {
            guard let since = job.pausedAt else { return "Paused" }
            let sameYear = Calendar.current.isDate(since, equalTo: now, toGranularity: .year)
            return "Paused since \(since.formatted(sameYear ? .dateTime.month(.abbreviated).day() : .dateTime.month(.abbreviated).day().year()))"
        }
        guard let next = job.nextRunAt else { return "No next run set" }
        // A slot that has just passed is being picked up by the Mac, not missed.
        if next <= now {
            if job.isRunning { return "Running now" }
            return now.timeIntervalSince(next) < 300 ? "Due now" : "Was due \(AutomationsTimeFormat.relative(next, now: now))"
        }
        return capitalized(AutomationsTimeFormat.relativeAndAbsolute(next, now: now))
    }

    /// The next run in as few words as a list row has room for: "4:30 PM" today,
    /// "Tue 6 AM" this week, "Feb 1" after that; "Since Nov 23" for a paused job.
    static func nextRunShort(for job: CronJob, isStarting: Bool = false, now: Date = .now) -> String {
        if isStarting { return "Starting now…" }
        if job.isRunning { return "Running now" }
        if job.isFinished { return "Finished" }
        if job.isPaused {
            guard let since = job.pausedAt else { return "Paused" }
            return "Since \(AutomationsTimeFormat.shortDay(since, now: now))"
        }
        guard let next = job.nextRunAt else { return "No next run" }
        if next <= now {
            return now.timeIntervalSince(next) < 300 ? "Due now" : "Overdue"
        }
        return AutomationsTimeFormat.compact(next, now: now)
    }

    /// "Last run OK · 3 hours ago", "Hasn’t run yet".
    static func lastRunLine(for job: CronJob, outcome: CronJobOutcome, now: Date = .now) -> String {
        guard outcome.kind != .running, let last = job.lastRunAt else { return outcome.words }
        return "\(outcome.words) · \(AutomationsTimeFormat.relative(last, now: now))"
    }

    private static func capitalized(_ text: String) -> String {
        text.prefix(1).uppercased() + text.dropFirst()
    }
}

#if DEBUG
#Preview("CronJobRow") {
    List {
        ForEach(AutomationsDebug.sampleJobs) { job in
            CronJobRow(job: job)
                .hermesListRow()
        }
    }
    .hermesListStyle()
}
#endif
