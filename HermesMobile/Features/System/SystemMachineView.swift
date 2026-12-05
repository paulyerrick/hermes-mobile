import HermesKit
import SwiftUI

/// The Mac that Hermes runs on: what it is, how hard it is working, and how
/// much of it Hermes itself is using.
struct SystemMachineView: View {
    @Environment(AppModel.self) private var app
    @State private var stats: Loader<SystemStats>

    /// Pass what the System tab already loaded so the screen opens filled in; it refreshes right away.
    init(showing initial: SystemStats? = nil) {
        _stats = State(initialValue: Loader(initial))
    }

    var body: some View {
        LoaderView(stats, loadingLabel: "Asking the Mac…", retry: { await reload() }) { value in
            ScrollView {
                SystemScreenColumn(isDetail: true) {
                    if Self.isBare(value) {
                        EmptyStateView(
                            symbol: "desktopcomputer", title: "No details from this Mac",
                            message: "Hermes answered, but didn’t include anything about the machine it runs on.")
                    } else {
                        identity(value)
                        load(value)
                        hermes(value)
                    }
                }
            }
            .refreshable { await reload() }
        }
        .hermesScreenBackground()
        .navigationTitle("This Mac")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: app.isConnected) { await reload() }
    }

    private static func isBare(_ stats: SystemStats) -> Bool {
        stats.hostname == nil && stats.platform == nil && stats.os == nil && stats.memoryTotalBytes == nil
            && stats.diskTotalBytes == nil && stats.cpuPercent == nil && stats.uptimeSeconds == nil
    }

    // MARK: Sections

    private func identity(_ stats: SystemStats) -> some View {
        SystemSection("Mac") {
            if let name = stats.hostname {
                KeyValueRow("Name", value: name)
            }
            if let system = SystemFormat.operatingSystem(stats) {
                KeyValueRow("System", value: system)
            }
            if let chip = SystemFormat.chip(stats) {
                KeyValueRow("Chip", value: chip)
            }
            if let uptime = stats.uptimeSeconds {
                KeyValueRow("Up for", value: SystemFormat.uptime(seconds: uptime))
            }
        }
    }

    @ViewBuilder
    private func load(_ stats: SystemStats) -> some View {
        let processor = Self.processor(stats)
        let memory = Self.memory(stats)
        let disk = Self.disk(stats)
        if processor != nil || memory != nil || disk != nil {
            SystemSection("In use now") {
                if let processor { SystemMachineGauge(reading: processor) }
                if let memory { SystemMachineGauge(reading: memory) }
                if let disk { SystemMachineGauge(reading: disk) }
            }
        }
    }

    @ViewBuilder
    private func hermes(_ stats: SystemStats) -> some View {
        if stats.processRSSBytes != nil || stats.hermesVersion != nil || stats.pythonVersion != nil {
            SystemSection("Hermes on this Mac") {
                if let memory = stats.processRSSBytes {
                    KeyValueRow("Memory in use", value: SystemFormat.memory(bytes: memory))
                }
                if let version = stats.hermesVersion {
                    KeyValueRow("Version", value: version)
                }
                if let python = stats.pythonVersion {
                    KeyValueRow("Python", value: python)
                }
            }
        }
    }

    // MARK: Readings

    private static func processor(_ stats: SystemStats) -> SystemMachineReading? {
        // The one-minute load average: how many cores' worth of work was waiting or running.
        let load = stats.loadAverage.first.map { "load average \($0.formatted(.number.precision(.fractionLength(1)))) over the last minute" }
        let cores = stats.cpuCount.map { SystemFormat.counted($0, "core", "cores") }
        let detail = [cores, load].compactMap(\.self).joined(separator: ", ")
        guard stats.cpuPercent != nil || load != nil else { return nil }
        return SystemMachineReading(
            title: "Processor", value: stats.cpuPercent.map { "\(SystemFormat.percent($0)) busy" } ?? "Not measured",
            fraction: stats.cpuPercent.map { $0 / 100 }, detail: detail.isEmpty ? nil : detail, pressure: .ok)
    }

    private static func memory(_ stats: SystemStats) -> SystemMachineReading? {
        guard let total = stats.memoryTotalBytes, total > 0 else { return nil }
        // "Used" is everything that isn't available to a new app, which is what the percentage means too.
        let available = stats.memoryAvailableBytes
        guard let used = available.map({ total - $0 }) ?? stats.memoryUsedBytes else { return nil }
        let pressure = available.map { SystemPressure.memory(availableBytes: $0, totalBytes: total) } ?? .ok
        return SystemMachineReading(
            title: "Memory", value: "\(SystemFormat.memory(bytes: used)) of \(SystemFormat.memory(bytes: total))",
            fraction: used / total,
            detail: available.map { "\(SystemFormat.percent(used / total * 100)) used, \(SystemFormat.memory(bytes: $0)) free\(pressure.suffix)" },
            pressure: pressure)
    }

    private static func disk(_ stats: SystemStats) -> SystemMachineReading? {
        guard let total = stats.diskTotalBytes, total > 0 else { return nil }
        let free = stats.diskFreeBytes
        guard let used = stats.diskUsedBytes ?? free.map({ total - $0 }) else { return nil }
        let pressure = free.map { SystemPressure.disk(freeBytes: $0, totalBytes: total) } ?? .ok
        let percent = stats.diskPercent ?? used / total * 100
        return SystemMachineReading(
            title: "Disk", value: "\(SystemFormat.disk(bytes: used)) of \(SystemFormat.disk(bytes: total))",
            fraction: percent / 100,
            detail: free.map { "\(SystemFormat.percent(percent)) used, \(SystemFormat.disk(bytes: $0)) free\(pressure.suffix)" },
            pressure: pressure)
    }

    // MARK: Loading

    private func reload() async {
        #if DEBUG
        if SystemDebug.isShowcase {
            await stats.load { SystemShowcase.machine }
            return
        }
        if SystemDebug.has("machine"), SystemDebug.has("sample") {
            await stats.load { SystemSamples.machine }
            return
        }
        #endif
        guard let client = app.client else { return }
        await stats.load { try await client.systemStats() }
    }
}

/// One measured thing on the Mac: how much of it is in use, in words and as a share.
private nonisolated struct SystemMachineReading: Hashable, Sendable {
    var title: String
    var value: String
    /// 0 to 1, when there is a whole to be a share of.
    var fraction: Double?
    var detail: String?
    var pressure: SystemPressure
}

private extension SystemPressure {
    /// Said after the numbers when they are a concern, so the bar's color is not the only sign.
    nonisolated var suffix: String {
        switch self {
        case .ok: ""
        case .elevated: ": running low"
        case .critical: ": almost none left"
        }
    }
}

private struct SystemMachineGauge: View {
    let reading: SystemMachineReading

    private var tint: Color {
        switch reading.pressure {
        case .ok: .hermesAccent
        case .elevated: .hermesWarn
        case .critical: .hermesError
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            KeyValueRow(reading.title, value: reading.value)
            if let fraction = reading.fraction {
                SystemMeter(fraction: fraction, tint: tint)
            }
            if let detail = reading.detail {
                Text(detail)
                    .font(.hermesFootnote)
                    .foregroundStyle(.hermesInkTertiary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

#if DEBUG
#Preview("This Mac") {
    NavigationStack { SystemMachineView(showing: SystemSamples.machine) }
        .environment(AppModel.preview(status: .connected))
        .tint(.hermesAccent)
}
#endif
