import HermesKit
import SwiftUI

/// What Hermes used over the last 7, 30 or 90 days: the totals in plain numbers,
/// a bar per day, and where it went by model, skill and tool.
struct SystemUsageView: View {
    @Environment(AppModel.self) private var app

    /// One loader per period, so switching back to a period already seen is instant.
    @State private var reports: [Int: Loader<UsageReport>]
    @State private var period: Int
    @State private var metric: SystemUsageChart.Metric = .tokens
    @State private var selectedDay: Date?
    @State private var scrollPosition = ScrollPosition()

    nonisolated static let periods = [7, 30, 90]

    init() {
        _reports = State(initialValue: Dictionary(uniqueKeysWithValues: Self.periods.map { ($0, Loader<UsageReport>()) }))
        _period = State(initialValue: Self.periods[0])
        #if DEBUG
        if let asked = SystemDebug.parts.compactMap(Int.init).first(where: { Self.periods.contains($0) }) {
            _period = State(initialValue: asked)
        }
        if SystemDebug.has("cost") { _metric = State(initialValue: .cost) }
        #endif
    }

    /// Starts with a report already loaded, for previews.
    init(showing report: UsageReport, metric: SystemUsageChart.Metric = .tokens) {
        var reports = Dictionary(uniqueKeysWithValues: Self.periods.map { ($0, Loader<UsageReport>()) })
        reports[report.periodDays] = Loader(report)
        _reports = State(initialValue: reports)
        _period = State(initialValue: report.periodDays)
        _metric = State(initialValue: metric)
    }

    private var report: Loader<UsageReport> { reports[period] ?? Loader() }

    private struct ReloadKey: Hashable {
        var period: Int
        var isConnected: Bool
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                Picker("Period", selection: $period) {
                    ForEach(Self.periods, id: \.self) { days in
                        Text("\(days) days").tag(days)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, Layout.screenMargin)
                // Close to the totals under it: on a short screen the picker, the
                // totals and the chart are read together, without scrolling.
                .padding(.top, Spacing.sm)
                .hermesDetailWidth()

                // The loader view sits outside the padded column so its own states
                // (spinner, error, the failed-refresh banner) keep their own margins.
                LoaderView(report, loadingLabel: "Adding up the last \(period) days…", retry: { await reload() }) { value in
                    if SystemUsageMath.isEmpty(value) {
                        EmptyStateView(
                            symbol: "chart.bar", title: "Nothing used in the last \(value.periodDays) days",
                            message: "When \(SystemNames.agent(app)) answers a message or runs a scheduled job, the tokens it used and what they cost show up here.")
                    } else {
                        SystemScreenColumn(isDetail: true) {
                            SystemUsageReportView(report: value, metric: $metric, selectedDay: $selectedDay)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity)
        }
        .scrollPosition($scrollPosition)
        .refreshable { await reload() }
        .hermesScreenBackground()
        .navigationTitle("Usage")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: period) { selectedDay = nil }
        .task(id: ReloadKey(period: period, isConnected: app.isConnected)) { await reload() }
        .systemDebugScroll($scrollPosition, isReady: report.value != nil)
    }

    private func reload() async {
        let days = period
        let loader = report
        #if DEBUG
        if SystemDebug.isShowcase {
            await loader.load { SystemShowcase.usage(days: days) }
            return
        }
        if SystemDebug.has("usage"), SystemDebug.has("sample") || SystemDebug.has("empty") {
            await loader.load { SystemDebug.has("empty") ? SystemSamples.emptyUsage : SystemSamples.usage(days: days) }
            return
        }
        #endif
        guard let client = app.client else { return }
        await loader.load { try await client.usage(days: days) }
    }
}

/// A loaded report: totals, the daily chart, then the three ranked lists.
private struct SystemUsageReportView: View {
    let report: UsageReport
    @Binding var metric: SystemUsageChart.Metric
    @Binding var selectedDay: Date?

    @State private var showsAllSkills = false
    @State private var showsAllTools = false

    /// How many rows a ranked list shows before "Show all".
    private static let shortList = 6

    private var totals: UsageTotals { report.totals }
    private var totalTokens: Int { totals.inputTokens + totals.outputTokens }
    private var days: [SystemUsageDay] { SystemUsageMath.days(in: report) }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxl) {
            // The two parts read at a glance sit closer together than the lists that follow.
            VStack(alignment: .leading, spacing: Spacing.xl) {
                summary
                SystemUsageChartSection(days: days, metric: $metric, selectedDay: $selectedDay)
            }
            models
            skills
            tools
        }
        #if DEBUG
        .onAppear {
            if SystemDebug.has("all") { (showsAllSkills, showsAllTools) = (true, true) }
            if let index = SystemDebug.value(after: "select").flatMap(Int.init), days.indices.contains(index) {
                selectedDay = days[index].date
            }
        }
        #endif
    }

    // MARK: Totals

    private var summary: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            SectionHeader("Last \(report.periodDays) days")
            SystemUsageTotalsView(totals: totals)
            Text(costNote)
                .font(.hermesFootnote)
                .foregroundStyle(.hermesInkTertiary)
        }
    }

    /// The one place costs are labelled as estimates.
    private var costNote: String {
        let basis = "Cost is Hermes’s estimate from each model’s token prices, not a bill."
        guard totals.estimatedCost <= 0, totalTokens > 0 else { return basis }
        return basis + " It recorded none for this period, which usually means the models used aren’t billed per token (a subscription or a local model)."
    }

    // MARK: Ranked lists

    @ViewBuilder private var models: some View {
        let rows = report.byModel.filter { !$0.model.isEmpty }
        let allTokens = rows.map { $0.inputTokens + $0.outputTokens }.reduce(0, +)
        if !rows.isEmpty {
            SystemSection("By model", count: rows.count) {
                ForEach(rows) { row in
                    let tokens = row.inputTokens + row.outputTokens
                    SystemShareRow(
                        title: row.model, share: allTokens > 0 ? Double(tokens) / Double(allTokens) * 100 : 0,
                        detail: [
                            SystemFormat.tokens(tokens),
                            SystemFormat.counted(row.sessions, "thread", "threads"),
                            SystemFormat.counted(row.apiCalls, "request", "requests"),
                            row.estimatedCost > 0 ? SystemFormat.cost(row.estimatedCost) : nil,
                        ].compactMap(\.self).joined(separator: " · "))
                }
            }
        }
    }

    private var skills: some View {
        let rows = report.topSkills.filter { !$0.skill.isEmpty }
        return SystemSection("Most used skills", count: rows.isEmpty ? nil : rows.count) {
            if rows.isEmpty {
                emptyList("No skills were used in this period.")
            }
            ForEach(showsAllSkills ? rows : Array(rows.prefix(Self.shortList))) { row in
                SystemShareRow(
                    title: row.skill, share: row.percentage,
                    detail: [
                        SystemFormat.counted(row.totalCount, "use", "uses"),
                        row.lastUsedAt.map { "last used \(RelativeTimeText.string(for: $0, style: .long))" },
                    ].compactMap(\.self).joined(separator: " · "))
            }
            if rows.count > Self.shortList {
                showAllButton(isOn: $showsAllSkills, count: rows.count, noun: "skills")
            }
        }
    }

    private var tools: some View {
        let rows = report.tools.filter { !$0.tool.isEmpty }
        return SystemSection("Most used tools", count: rows.isEmpty ? nil : rows.count) {
            if rows.isEmpty {
                emptyList("No tools were used in this period.")
            }
            ForEach(showsAllTools ? rows : Array(rows.prefix(Self.shortList))) { row in
                let name = SystemUsageMath.toolName(row.tool)
                SystemShareRow(
                    title: name.title, share: row.percentage,
                    detail: [
                        SystemFormat.counted(row.count, "call", "calls"),
                        name.source.map { "through \($0)" },
                    ].compactMap(\.self).joined(separator: " · "))
            }
            if rows.count > Self.shortList {
                showAllButton(isOn: $showsAllTools, count: rows.count, noun: "tools")
            }
        }
    }

    private func emptyList(_ text: String) -> some View {
        Text(text)
            .font(.hermesCallout)
            .foregroundStyle(.hermesInkSecondary)
    }

    private func showAllButton(isOn: Binding<Bool>, count: Int, noun: String) -> some View {
        Button {
            isOn.wrappedValue.toggle()
        } label: {
            Text(isOn.wrappedValue ? "Show fewer" : "Show all \(count) \(noun)")
                .font(.hermesSubheadline.weight(.semibold))
                .foregroundStyle(.hermesAccent)
                .frame(maxWidth: .infinity, minHeight: Layout.minTapTarget, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // The row's own height is the tap target; pull in the section's row spacing around it.
        .padding(.vertical, -Spacing.md)
    }
}

#if DEBUG
#Preview("Usage, 30 days") {
    NavigationStack { SystemUsageView(showing: SystemSamples.usage(days: 30)) }
        .environment(AppModel.preview(status: .connected))
        .tint(.hermesAccent)
}

#Preview("Usage, a week by cost") {
    NavigationStack { SystemUsageView(showing: SystemSamples.usage(days: 7), metric: .cost) }
        .environment(AppModel.preview(status: .connected))
        .tint(.hermesAccent)
}

#Preview("Usage, nothing yet") {
    NavigationStack { SystemUsageView(showing: SystemSamples.emptyUsage) }
        .environment(AppModel.preview(status: .connected))
        .tint(.hermesAccent)
}
#endif
