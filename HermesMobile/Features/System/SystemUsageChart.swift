import Charts
import SwiftUI

/// Daily usage as bars: one per calendar day, tokens or estimated cost.
///
/// Tap a bar to select that day (tap it again to let go); the screen writes the
/// selected day's numbers out under the chart. The axis picks its own rhythm so a
/// week, a month and a quarter all read cleanly: weekdays, week starts, month names.
struct SystemUsageChart: View {
    nonisolated enum Metric: String, CaseIterable, Identifiable, Sendable {
        case tokens, cost

        var id: Self { self }

        var title: String {
            switch self {
            case .tokens: "Tokens"
            case .cost: "Cost"
            }
        }
    }

    let days: [SystemUsageDay]
    let metric: Metric
    /// The start of the selected day, or nil.
    @Binding var selectedDay: Date?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.calendar) private var calendar
    /// Grows with the text size, so larger axis labels do not squeeze the bars.
    @ScaledMetric(relativeTo: .body) private var textScale: CGFloat = 1

    var body: some View {
        Chart(days) { day in
            if day.date == selectedDay {
                // Marks the chosen day even when it has no bar to highlight.
                RuleMark(x: .value("Selected day", day.date, unit: .day, calendar: calendar))
                    .foregroundStyle(Color.hermesHairline)
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .accessibilityHidden(true)
            }
            BarMark(
                x: .value("Day", day.date, unit: .day, calendar: calendar),
                y: .value(metric.title, Self.value(of: day, metric)),
                width: .ratio(0.72)
            )
            .cornerRadius(2)
            .foregroundStyle(Color.hermesAccent)
            .opacity(selectedDay == nil || selectedDay == day.date ? 1 : 0.35)
            .accessibilityLabel(day.date.formatted(.dateTime.weekday(.wide).month(.wide).day()))
            .accessibilityValue(Self.valueText(of: day, metric))
        }
        .chartXAxis {
            AxisMarks(values: axis.dates) { _ in
                AxisTick(length: axis.tickLength).foregroundStyle(Color.hermesHairline)
                AxisValueLabel(format: axis.format, anchor: axis.anchor)
                    .font(.hermesCaption)
                    .foregroundStyle(Color.hermesInkTertiary)
            }
        }
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { value in
                AxisGridLine().foregroundStyle(Color.hermesHairline)
                AxisValueLabel {
                    if let amount = value.as(Double.self) {
                        Text(Self.axisText(amount, metric))
                    }
                }
                .font(.hermesCaption)
                .foregroundStyle(Color.hermesInkTertiary)
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                Rectangle()
                    .fill(.clear)
                    .contentShape(Rectangle())
                    .onTapGesture { location in
                        guard let plot = proxy.plotFrame else { return }
                        select(at: location.x - geometry[plot].origin.x, proxy: proxy)
                    }
            }
        }
        // Axis numbers stop growing two steps into the accessibility sizes so the
        // bars keep their room; the summary under the chart is at full size.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        // About a third of the screen it scrolls in, so on a short screen the totals
        // above it and the words under it are read with it; never too small to read
        // a bar, never taller than it has a use for. It takes all the width it is given.
        .containerRelativeFrame(.vertical) { length, _ in
            min(min(max(length * 0.3, 150), 220) * min(textScale, 1.4), 280)
        }
    }

    private func select(at x: CGFloat, proxy: ChartProxy) {
        guard let date: Date = proxy.value(atX: x) else { return }
        let day = calendar.startOfDay(for: date)
        guard days.contains(where: { $0.date == day }) else { return }
        selectedDay = selectedDay == day ? nil : day
    }

    // MARK: Axis rhythm

    /// Where the x axis puts its labels and how it writes them.
    private struct Axis {
        var dates: [Date]
        var format: Date.FormatStyle
        /// `.top` centers a label under its date; nil starts it at the tick.
        var anchor: UnitPoint?
        var tickLength: CGFloat
    }

    private var axis: Axis {
        let roomy = !dynamicTypeSize.isAccessibilitySize
        guard let first = days.first?.date, let last = days.last?.date else {
            return Axis(dates: [], format: .dateTime.day(), anchor: nil, tickLength: 0)
        }

        // A week or so: name the weekday under each bar (every other bar at large sizes),
        // counting back from today so the newest bar is always named.
        if days.count <= 10 {
            let step = roomy ? 1 : 2
            let named = days.enumerated()
                .filter { (days.count - 1 - $0.offset) % step == 0 }
                .compactMap { calendar.date(byAdding: .hour, value: 12, to: $0.element.date) }
            // Two letters at the largest sizes, so the name under the last bar is never cut off.
            return Axis(
                dates: named, format: .dateTime.weekday(roomy ? .abbreviated : .short), anchor: .top, tickLength: 0)
        }

        // Longer: mark the start of each week, or of each month, and leave out a
        // mark so close to the trailing edge that its label would be cut off.
        let byWeek = days.count <= 45
        let component: Calendar.Component = byWeek ? .weekOfYear : .month
        let step = byWeek && !roomy ? 2 : 1
        let labelShare = (byWeek ? 0.15 : 0.09) * (roomy ? 1 : 2)
        let cutoff = calendar.date(byAdding: .day, value: -Int((Double(days.count) * labelShare).rounded(.up)), to: last) ?? last

        var dates: [Date] = []
        var cursor = calendar.dateInterval(of: component, for: first)?.start ?? first
        var index = 0
        while cursor <= last, dates.count < 64 {
            if cursor >= first {
                if index % step == 0, cursor <= cutoff { dates.append(cursor) }
                index += 1
            }
            guard let next = calendar.date(byAdding: component, value: 1, to: cursor) else { break }
            cursor = next
        }
        return Axis(
            dates: dates, format: byWeek ? .dateTime.month(.abbreviated).day() : .dateTime.month(.abbreviated),
            anchor: nil, tickLength: 5)
    }

    // MARK: Values and words

    nonisolated static func value(of day: SystemUsageDay, _ metric: Metric) -> Double {
        switch metric {
        case .tokens: Double(day.tokens)
        case .cost: day.cost
        }
    }

    /// "458K tokens" or "$0.42".
    nonisolated static func valueText(of day: SystemUsageDay, _ metric: Metric) -> String {
        switch metric {
        case .tokens: SystemFormat.tokens(day.tokens)
        case .cost: SystemFormat.cost(day.cost)
        }
    }

    nonisolated static func axisText(_ amount: Double, _ metric: Metric) -> String {
        switch metric {
        case .tokens: SystemFormat.compact(Int(amount))
        case .cost: SystemFormat.costAxis(amount)
        }
    }
}

#if DEBUG
#Preview("Usage chart") {
    @Previewable @State var selected: Date?
    let days = SystemUsageMath.days(in: SystemSamples.usage(days: 30))
    VStack(spacing: Spacing.xl) {
        SystemUsageChart(days: days, metric: .tokens, selectedDay: $selected)
        SystemUsageChart(days: Array(days.suffix(8)), metric: .cost, selectedDay: $selected)
    }
    .padding(Layout.screenMargin)
    .frame(maxHeight: .infinity)
    .background(.hermesBackground)
}
#endif
