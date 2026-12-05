import HermesKit
import SwiftUI

/// What the System tab's two columns share.
///
/// The shell builds the root and the detail column's first view side by side
/// and passes nothing between them, so the snapshot the root keeps fresh is
/// handed over here. Only the root loads; the detail column reads.
@Observable
final class SystemColumns {
    static let shared = SystemColumns()

    /// The root's snapshot, while the root is on screen.
    private(set) var snapshot: Loader<SystemSnapshot>?

    func show(_ snapshot: Loader<SystemSnapshot>) {
        self.snapshot = snapshot
    }

    func forget(_ snapshot: Loader<SystemSnapshot>) {
        if self.snapshot === snapshot { self.snapshot = nil }
    }
}

/// What the System tab's detail column shows before anything has been opened
/// (two-column layout only: the iPhone Duo's inner display). It is the root of
/// the detail column's stack, so it has a navigation bar of its own.
///
/// The root beside it answers "is Hermes OK?". This answers the next two
/// questions with the room the root does not have: what Hermes used this week
/// (the totals and a bar per day) and how hard the Mac is working right now.
/// Neither is in the root's rows. It reads the snapshot the root already keeps
/// fresh and asks the Mac for nothing itself; Usage, Logs and This Mac open in
/// its place.
struct SystemDetailPlaceholder: View {
    @Environment(AppModel.self) private var app
    @State private var metric: SystemUsageChart.Metric = .tokens
    @State private var selectedDay: Date?

    private var loader: Loader<SystemSnapshot>? { SystemColumns.shared.snapshot }

    var body: some View {
        Group {
            if let value = loader?.value {
                ScrollView {
                    SystemScreenColumn(spacing: Spacing.xl, isDetail: true) {
                        week(value.weekReport)
                        if let machine = value.machine {
                            SystemGlanceMac(stats: machine)
                        }
                    }
                }
            } else if loader?.error != nil {
                // The root says what went wrong and offers to try again.
                EmptyStateView(
                    symbol: "server.rack", title: "Nothing to show yet",
                    message: "This week’s usage and how busy the Mac is appear here once \(SystemNames.mac(app, fallback: "your Mac")) answers.")
            } else {
                LoadingView("Adding up the last 7 days…")
            }
        }
        .hermesScreenBackground()
        .navigationTitle("At a glance")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// The last seven days: the same totals and chart the Usage screen opens on.
    @ViewBuilder
    private func week(_ report: UsageReport?) -> some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            SectionHeader("Last 7 days") {
                if loader?.error != nil {
                    Text("As last loaded")
                        .foregroundStyle(.hermesInkTertiary)
                }
            }
            if let report, !SystemUsageMath.isEmpty(report) {
                SystemUsageTotalsView(totals: report.totals)
            } else {
                Text(
                    report == nil
                        ? "The last 7 days haven’t been added up yet. Usage has every period."
                        : "Nothing used in the last 7 days.")
                    .font(.hermesCallout)
                    .foregroundStyle(.hermesInkSecondary)
            }
        }
        if let report, !SystemUsageMath.isEmpty(report) {
            SystemUsageChartSection(days: SystemUsageMath.days(in: report), metric: $metric, selectedDay: $selectedDay)
        }
    }
}

/// How busy the Mac is and how much of it Hermes takes: the two readings the
/// root's status rows leave out (those carry memory and disk).
private struct SystemGlanceMac: View {
    let stats: SystemStats

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The load averaged over the last minute, against the cores there are to carry it.
    ///
    /// Not the "% busy" figure the This Mac screen leads with: Hermes measures that
    /// over a tenth of a second, so it jumps between refreshes and now and then
    /// reads 0% on a busy Mac. A number meant to be glanced at should hold still.
    private var processor: SystemStat? {
        let cores = stats.cpuCount.flatMap { $0 > 0 ? $0 : nil }
        guard let load = stats.loadAverage.first else {
            // No load average from this machine: the short reading is all there is.
            return stats.cpuPercent.map {
                SystemStat(
                    label: "Processor", value: "\(SystemFormat.percent($0)) busy", fraction: $0 / 100,
                    detail: cores.map { SystemFormat.counted($0, "core", "cores") })
            }
        }
        let amount = load.formatted(.number.precision(.fractionLength(1)))
        return SystemStat(
            label: "Processor load", value: cores.map { "\(amount) of \(SystemFormat.counted($0, "core", "cores"))" } ?? amount,
            fraction: cores.map { load / Double($0) },
            detail: "averaged over the last minute")
    }

    private var hermes: SystemStat? {
        guard let used = stats.processRSSBytes else { return nil }
        let total = stats.memoryTotalBytes.flatMap { $0 > 0 ? $0 : nil }
        return SystemStat(
            label: "Hermes is using", value: SystemFormat.memory(bytes: used), fraction: total.map { used / $0 },
            detail: total.map { "of this Mac’s \(SystemFormat.memory(bytes: $0)) of memory" } ?? "of memory")
    }

    var body: some View {
        if processor != nil || hermes != nil {
            VStack(alignment: .leading, spacing: Spacing.md) {
                SectionHeader("This Mac right now")
                // Side by side; one under the other at the largest text sizes.
                let layout = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.lg))
                    : AnyLayout(HStackLayout(alignment: .top, spacing: Spacing.xl))
                layout {
                    if let processor { processor.filling }
                    if let hermes { hermes.filling }
                }
            }
        }
    }
}

#if DEBUG
#Preview("At a glance") {
    let loader = Loader(SystemSamples.healthy)
    NavigationStack { SystemDetailPlaceholder() }
        .environment(AppModel.preview(status: .connected))
        .tint(.hermesAccent)
        .onAppear { SystemColumns.shared.show(loader) }
}
#endif
