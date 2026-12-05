import Foundation
import HermesKit

/// Numbers, sizes and durations written the way a person would say them.
/// Pure functions, so every System screen (and its tests or previews) formats alike.
nonisolated enum SystemFormat {
    // MARK: Counts

    /// `1_234_567` → "1.2M", `45_300` → "45K", `812` → "812".
    static func compact(_ value: Int) -> String {
        value.formatted(.number.notation(.compactName))
    }

    /// `2_515_323` → "2.5M tokens", `1` → "1 token".
    static func tokens(_ value: Int) -> String {
        "\(compact(value)) \(value == 1 ? "token" : "tokens")"
    }

    /// `3` → "3 threads", `1` → "1 thread". Counts under ten thousand are written out in full.
    static func counted(_ value: Int, _ singular: String, _ plural: String) -> String {
        let number = value < 10_000 ? value.formatted(.number) : compact(value)
        return "\(number) \(value == 1 ? singular : plural)"
    }

    // MARK: Money

    /// "$4.20", "$1,280", and "under $0.01" rather than "$0.00" for an amount too small to round up.
    static func cost(_ dollars: Double) -> String {
        guard dollars.isFinite, dollars > 0 else { return currency(0, fraction: 2) }
        if dollars < 0.01 { return "under \(currency(0.01, fraction: 2))" }
        return currency(dollars, fraction: dollars >= 1000 ? 0 : 2)
    }

    /// A short money label for a chart axis: "$0", "$0.05", "$12".
    static func costAxis(_ dollars: Double) -> String {
        if dollars == 0 { return currency(0, fraction: 0) }
        return currency(dollars, fraction: dollars < 10 ? 2 : 0)
    }

    private static func currency(_ value: Double, fraction: Int) -> String {
        value.formatted(.currency(code: "USD").precision(.fractionLength(fraction)))
    }

    // MARK: Shares

    /// A share from 0 to 100: `67.8` → "68%", `0.4` → "under 1%".
    static func percent(_ value: Double) -> String {
        guard value.isFinite else { return "—" }
        if value > 0, value < 1 { return "under 1%" }
        // 99.9% must not read as "100% used" next to "3 GB free".
        if value > 99, value < 100 { return "over 99%" }
        return (value / 100).formatted(.percent.precision(.fractionLength(0)))
    }

    // MARK: Sizes

    /// Memory in the binary units a Mac is sold in: 103_079_215_104 → "96 GB".
    static func memory(bytes: Double) -> String {
        size(bytes, step: 1024)
    }

    /// Disk space in the decimal units Finder shows: 3_996_329_328_640 → "4 TB".
    static func disk(bytes: Double) -> String {
        size(bytes, step: 1000)
    }

    /// Two significant figures are plenty on a phone: "22 GB", "2.6 TB", "457 MB".
    private static func size(_ bytes: Double, step: Double) -> String {
        guard bytes.isFinite, bytes >= 0 else { return "—" }
        let units = ["bytes", "KB", "MB", "GB", "TB", "PB"]
        var value = bytes
        var unit = 0
        while value >= step, unit < units.count - 1 {
            value /= step
            unit += 1
        }
        // 999.6 MB would print as "1,000 MB": say it in the next unit instead.
        if value >= 999.5, unit < units.count - 1 {
            value /= step
            unit += 1
        }
        let digits = unit > 0 && value < 9.95 ? 1 : 0
        return "\(value.formatted(.number.precision(.fractionLength(0...digits)))) \(units[unit])"
    }

    // MARK: Time

    /// How long something has been running: "11 days, 19 hours", "42 minutes".
    /// Pass `units: 1` for the short form ("11 days").
    static func uptime(seconds: Double, units: Int = 2) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "—" }
        if seconds < 60 { return "Less than a minute" }
        // Rounded down, so the short and long forms never disagree ("12 days" beside "11 days, 20 hours").
        return Duration.seconds(seconds.rounded(.down)).formatted(.units(
            allowed: [.days, .hours, .minutes], width: .wide, maximumUnitCount: units,
            fractionalPart: .hide(rounded: .down)))
    }

    // MARK: The Mac

    /// "macOS 26.2" from Python's platform label (`macOS-26.2-arm64-arm-64bit-Mach-O`),
    /// falling back to the kernel name and release.
    static func operatingSystem(_ stats: SystemStats) -> String? {
        if let platform = stats.platform, let match = platform.firstMatch(of: /^macOS-([0-9]+(?:\.[0-9]+)*)/) {
            return "macOS \(match.1)"
        }
        guard let name = stats.os else { return stats.platform }
        let friendly = name == "Darwin" ? "macOS (Darwin)" : name
        return stats.osRelease.map { "\(friendly) \($0)" } ?? friendly
    }

    /// "Apple silicon, 28 cores" from the CPU architecture and core count.
    static func chip(_ stats: SystemStats) -> String? {
        let isMac = stats.os == "Darwin" || (stats.platform ?? "").hasPrefix("macOS")
        let family: String? = switch stats.arch?.lowercased() {
        case "arm64", "aarch64": isMac ? "Apple silicon" : "ARM"
        case "x86_64", "amd64": "Intel"
        case let other?: other
        case nil: nil
        }
        let cores = stats.cpuCount.map { counted($0, "core", "cores") }
        let parts = [family, cores].compactMap(\.self)
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}
