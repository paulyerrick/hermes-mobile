#if DEBUG
import SwiftUI

/// Representative schedules and how `CronScheduleFormatter` must read them.
///
/// There is no test target, so this is the formatter's regression check: open it
/// with `-debugTab automations -debugRoute selfcheck`, or in the preview below.
nonisolated enum CronScheduleSelfCheck {
    struct Case: Identifiable, Sendable {
        let schedule: String
        let expected: String
        var uses24HourClock = false

        var id: String { "\(schedule)|\(uses24HourClock)" }
        var actual: String { CronScheduleFormatter(uses24HourClock: uses24HourClock).english(schedule) }
        var passes: Bool { actual == expected }
    }

    static let cases: [Case] = [
        // The owner's real schedules.
        Case(schedule: "0 6 * * *", expected: "Every day at 6:00 AM"),
        Case(schedule: "0 8 * * *", expected: "Every day at 8:00 AM"),
        Case(schedule: "0 10 * * *", expected: "Every day at 10:00 AM"),
        Case(schedule: "0 14 * * *", expected: "Every day at 2:00 PM"),
        Case(schedule: "0 16 * * *", expected: "Every day at 4:00 PM"),
        Case(schedule: "0 10,13,16 * * 1-4", expected: "Mon–Thu at 10:00 AM, 1:00 PM and 4:00 PM"),
        Case(schedule: "0 9 * * 1", expected: "Mondays at 9:00 AM"),
        Case(schedule: "0 16 * * 2", expected: "Tuesdays at 4:00 PM"),
        Case(schedule: "0 16 * * 4", expected: "Thursdays at 4:00 PM"),
        Case(schedule: "0 9 1 2 *", expected: "Every Feb 1 at 9:00 AM"),

        // Rhythms.
        Case(schedule: "* * * * *", expected: "Every minute"),
        Case(schedule: "*/15 * * * *", expected: "Every 15 minutes"),
        Case(schedule: "0,30 * * * *", expected: "Every 30 minutes"),
        Case(schedule: "0 * * * *", expected: "Every hour"),
        Case(schedule: "30 * * * *", expected: "Every hour at :30"),
        Case(schedule: "5,35,50 * * * *", expected: "Every hour at :05, :35 and :50"),
        Case(schedule: "0 */2 * * *", expected: "Every 2 hours"),
        Case(schedule: "15 */6 * * *", expected: "Every 6 hours at :15"),
        Case(schedule: "0 9-17 * * 1-5", expected: "Every hour from 9:00 AM to 5:00 PM on weekdays"),
        Case(schedule: "0 8-18/2 * * *", expected: "Every 2 hours from 8:00 AM to 6:00 PM"),
        Case(schedule: "*/15 9-17 * * 1-5", expected: "Every 15 minutes from 9:00 AM to 5:45 PM on weekdays"),
        Case(schedule: "*/5 * * * 1-4", expected: "Every 5 minutes, Mon–Thu"),
        Case(schedule: "* 9 * * *", expected: "Every minute from 9:00 AM to 9:59 AM"),

        // Times of day.
        Case(schedule: "0 0 * * *", expected: "Every day at 12:00 AM"),
        Case(schedule: "0 12 * * *", expected: "Every day at 12:00 PM"),
        Case(schedule: "5 7 * * *", expected: "Every day at 7:05 AM"),
        Case(schedule: "0,30 9 * * *", expected: "Every day at 9:00 AM and 9:30 AM"),
        Case(schedule: "0 */5 * * *", expected: "Every 5 hours from 12:00 AM to 8:00 PM"),
        Case(schedule: "0 */24 * * *", expected: "Every day at 12:00 AM"),
        Case(schedule: "*/20 8 * * *", expected: "Every day at 8:00 AM, 8:20 AM and 8:40 AM"),
        Case(schedule: "5/15 * * * *", expected: "Every hour at :05, :20, :35 and :50"),
        Case(schedule: "  0   6  * * *  ", expected: "Every day at 6:00 AM"),
        Case(schedule: "0 16 * * *", expected: "Every day at 16:00", uses24HourClock: true),
        Case(schedule: "0 9 * * 1", expected: "Mondays at 09:00", uses24HourClock: true),

        // Days of the week.
        Case(schedule: "0 9 * * 1-5", expected: "Weekdays at 9:00 AM"),
        Case(schedule: "30 7 * * MON-FRI", expected: "Weekdays at 7:30 AM"),
        Case(schedule: "0 9 * * 0,6", expected: "Weekends at 9:00 AM"),
        Case(schedule: "0 9 * * 6,7", expected: "Weekends at 9:00 AM"),
        Case(schedule: "0 9 * * 7", expected: "Sundays at 9:00 AM"),
        Case(schedule: "0 22 * * sun", expected: "Sundays at 10:00 PM"),
        Case(schedule: "0 9 * * 2,4", expected: "Tue and Thu at 9:00 AM"),
        Case(schedule: "0 9 * * 1,3,5", expected: "Mon, Wed and Fri at 9:00 AM"),
        Case(schedule: "0 9 * * 0,3", expected: "Wed and Sun at 9:00 AM"),
        Case(schedule: "0 9 * * 5-7", expected: "Fri–Sun at 9:00 AM"),
        Case(schedule: "0 9 * * 0-6", expected: "Every day at 9:00 AM"),

        // Dates and months.
        Case(schedule: "0 9 1 * *", expected: "The 1st of every month at 9:00 AM"),
        Case(schedule: "0 9 1,15 * *", expected: "The 1st and 15th of every month at 9:00 AM"),
        Case(schedule: "0 9 1-7 * *", expected: "The 1st–7th of every month at 9:00 AM"),
        Case(schedule: "0 9 22,23 * *", expected: "The 22nd and 23rd of every month at 9:00 AM"),
        Case(schedule: "0 0 1 1 *", expected: "Every Jan 1 at 12:00 AM"),
        Case(schedule: "0 9 1,15 FEB *", expected: "Every Feb 1 and 15 at 9:00 AM"),
        Case(schedule: "0 9 1 */3 *", expected: "The 1st of Jan, Apr, Jul and Oct at 9:00 AM"),
        Case(schedule: "0 9 * 2 *", expected: "Every day in February at 9:00 AM"),
        Case(schedule: "0 9 * 6-8 1", expected: "Mondays in Jun–Aug at 9:00 AM"),
        Case(schedule: "*/30 * 1 * *", expected: "Every 30 minutes on the 1st of every month"),

        // Hermes's interval form.
        Case(schedule: "every 30m", expected: "Every 30 minutes"),
        Case(schedule: "every 120m", expected: "Every 2 hours"),
        Case(schedule: "every 90m", expected: "Every 90 minutes"),
        Case(schedule: "every 1440m", expected: "Every day"),
        Case(schedule: "2h", expected: "Every 2 hours"),
        Case(schedule: "every hour", expected: "Every hour"),

        // Not understood: returned exactly as written, never guessed.
        Case(schedule: "0 9 1 * 1", expected: "0 9 1 * 1"),
        Case(schedule: "0 9 L * *", expected: "0 9 L * *"),
        Case(schedule: "0 9 * * 1#2", expected: "0 9 * * 1#2"),
        Case(schedule: "*/7 * * * *", expected: "*/7 * * * *"),
        Case(schedule: "61 9 * * *", expected: "61 9 * * *"),
        Case(schedule: "0 24 * * *", expected: "0 24 * * *"),
        Case(schedule: "0 9 * * 5-1", expected: "0 9 * * 5-1"),
        Case(schedule: "0 9 * *", expected: "0 9 * *"),
        Case(schedule: "0 0 9 * * *", expected: "0 0 9 * * *"),
        Case(schedule: "1-50 1-20 * * *", expected: "1-50 1-20 * * *"),
        Case(schedule: "every monday 9am", expected: "every monday 9am"),
        Case(schedule: "once at 2027-02-03 14:00", expected: "once at 2027-02-03 14:00"),
        Case(schedule: "", expected: ""),
    ]

    static var failures: [Case] { cases.filter { !$0.passes } }
}

/// Lists every self-check case with what the formatter produced.
struct CronScheduleSelfCheckView: View {
    private let cases = CronScheduleSelfCheck.cases

    var body: some View {
        let failures = cases.filter { !$0.passes }
        List {
            Section {
                InlineBanner(
                    failures.isEmpty ? .success : .error,
                    failures.isEmpty ? "All \(cases.count) schedules read correctly" : "\(failures.count) of \(cases.count) schedules read wrong"
                )
                .hermesListRow()
                .listRowSeparator(.hidden)
            }
            Section {
                ForEach(failures + cases.filter(\.passes)) { item in
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text(item.schedule.isEmpty ? "(empty)" : item.schedule)
                            .font(.hermesMonoSmall)
                            .foregroundStyle(.hermesInkTertiary)
                        StatusDot(item.passes ? .ok : .error, label: item.actual.isEmpty ? "(empty)" : item.actual)
                        if !item.passes {
                            Text("Expected: \(item.expected)")
                                .font(.hermesFootnote)
                                .foregroundStyle(.hermesError)
                        }
                    }
                    .hermesListRow()
                }
            }
        }
        .hermesListStyle()
        .navigationTitle("Schedule self-check")
        .navigationBarTitleDisplayMode(.inline)
    }
}

#Preview("Schedule self-check") {
    NavigationStack { CronScheduleSelfCheckView() }
}
#endif
