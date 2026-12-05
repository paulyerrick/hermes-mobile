import HermesKit
import SwiftUI

// The two pieces of a usage report that are read at a glance: the period's
// totals and the daily chart. The Usage screen shows them above its ranked
// lists; the detail column's first view (`SystemDetailPlaceholder`) shows them
// for the last seven days.

/// One headline number: a quiet label, the number, an optional bar for a share
/// of a whole, and a line of detail.
struct SystemStat: View {
    let label: String
    let value: String
    /// 0 to 1, when the number is a share of something.
    var fraction: Double?
    var detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text(label)
                .font(.hermesFootnote)
                .foregroundStyle(.hermesInkSecondary)
            Text(value)
                .font(.hermesTitle)
                .monospacedDigit()
                .foregroundStyle(.hermesInk)
            if let fraction {
                SystemMeter(fraction: fraction)
                    .padding(.vertical, Spacing.xs)
            }
            if let detail {
                Text(detail)
                    .font(.hermesCaption)
                    .foregroundStyle(.hermesInkTertiary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// Takes the whole width it is offered, for a cell of a grid or a column.
    var filling: some View {
        frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A period's totals: estimated cost, tokens, threads and requests.
///
/// One row where the four fit at their own widths (a detail column), two rows of
/// two where they do not (a phone-width stack), one under another at the largest
/// text sizes. Chosen by the room there is, so a short screen is not spent on a
/// second row it did not need.
struct SystemUsageTotalsView: View {
    let totals: UsageTotals

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                cost
                tokens
                threads
                requests
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 0) {
                    cost.fixedSize()
                    Spacer(minLength: Spacing.lg)
                    tokens.fixedSize()
                    Spacer(minLength: Spacing.lg)
                    threads.fixedSize()
                    Spacer(minLength: Spacing.lg)
                    requests.fixedSize()
                    Spacer(minLength: 0)
                }
                Grid(alignment: .topLeading, horizontalSpacing: Spacing.lg, verticalSpacing: Spacing.lg) {
                    GridRow {
                        cost.filling
                        tokens.filling
                    }
                    GridRow {
                        threads.filling
                        requests.filling
                    }
                }
            }
        }
    }

    private var cost: SystemStat {
        SystemStat(
            label: "Estimated cost", value: SystemFormat.cost(totals.estimatedCost),
            detail: totals.actualCost > 0 ? "\(SystemFormat.cost(totals.actualCost)) billed, as reported by providers" : nil)
    }

    private var tokens: SystemStat {
        SystemStat(
            label: "Tokens", value: SystemFormat.compact(totals.inputTokens + totals.outputTokens),
            detail: [
                "\(SystemFormat.compact(totals.inputTokens)) in, \(SystemFormat.compact(totals.outputTokens)) out",
                totals.cacheReadTokens > 0 ? "\(SystemFormat.compact(totals.cacheReadTokens)) more read from cache" : nil,
            ].compactMap(\.self).joined(separator: "\n"))
    }

    private var threads: SystemStat {
        SystemStat(label: "Threads", value: totals.sessions.formatted(.number))
    }

    private var requests: SystemStat {
        SystemStat(label: "Requests to models", value: totals.apiCalls.formatted(.number))
    }
}

/// The daily chart under its heading, with the switch between tokens and cost
/// and a line of words: the selected day's numbers, or the busiest day and the
/// daily average.
struct SystemUsageChartSection: View {
    let days: [SystemUsageDay]
    @Binding var metric: SystemUsageChart.Metric
    @Binding var selectedDay: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: Spacing.md) {
                    title
                    metricPicker
                }
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    title
                    metricPicker
                }
            }
            if metric == .cost, !days.contains(where: { $0.cost > 0 }) {
                Text("No cost was estimated on any day in this period.")
                    .font(.hermesCallout)
                    .foregroundStyle(.hermesInkSecondary)
                    .padding(.vertical, Spacing.sm)
            } else {
                SystemUsageChart(days: days, metric: metric, selectedDay: $selectedDay)
                Text(caption)
                    .font(.hermesFootnote)
                    .foregroundStyle(.hermesInkSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var title: some View {
        SectionHeader(metric == .tokens ? "Tokens per day" : "Estimated cost per day")
    }

    private var metricPicker: some View {
        Picker("Chart shows", selection: $metric) {
            ForEach(SystemUsageChart.Metric.allCases) { metric in
                Text(metric.title).tag(metric)
            }
        }
        .pickerStyle(.segmented)
        .fixedSize()
    }

    /// The selected day's numbers, or the busiest day and the daily average.
    private var caption: String {
        let dayFormat = Date.FormatStyle.dateTime.weekday(.abbreviated).month(.abbreviated).day()
        if let selectedDay, let day = days.first(where: { $0.date == selectedDay }) {
            guard day.threads > 0 || day.tokens > 0 else { return "\(day.date.formatted(dayFormat)): nothing used." }
            let threads = SystemFormat.counted(day.threads, "thread", "threads")
            return "\(day.date.formatted(dayFormat)): \(SystemUsageChart.valueText(of: day, metric)) in \(threads)."
        }
        guard let busiest = days.max(by: { SystemUsageChart.value(of: $0, metric) < SystemUsageChart.value(of: $1, metric) }),
              SystemUsageChart.value(of: busiest, metric) > 0
        else { return "Tap a bar to see that day." }
        var average = SystemUsageDay(date: busiest.date)
        average.tokens = days.map(\.tokens).reduce(0, +) / max(days.count, 1)
        average.cost = days.map(\.cost).reduce(0, +) / Double(max(days.count, 1))
        return "Busiest day: \(busiest.date.formatted(dayFormat)), \(SystemUsageChart.valueText(of: busiest, metric)). "
            + "Average \(SystemUsageChart.valueText(of: average, metric)) a day. Tap a bar to see that day."
    }
}

#if DEBUG
#Preview("Usage at a glance") {
    @Previewable @State var metric = SystemUsageChart.Metric.tokens
    @Previewable @State var selected: Date?
    let report = SystemSamples.usage(days: 7)
    ScrollView {
        SystemScreenColumn(spacing: Spacing.xl, isDetail: true) {
            SystemUsageTotalsView(totals: report.totals)
            SystemUsageChartSection(days: SystemUsageMath.days(in: report), metric: $metric, selectedDay: $selected)
        }
    }
    .hermesScreenBackground()
}
#endif
