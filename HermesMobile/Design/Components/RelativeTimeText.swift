import SwiftUI

/// A timestamp shown relative to now, kept current while on screen.
///
///     RelativeTimeText(session.lastActive)                 // "5m", "3h", "2d", "Nov 12"
///     RelativeTimeText(epochSeconds: row.started_at)       // Hermes session times are epoch seconds
///     RelativeTimeText(iso8601: job.next_run_at, style: .long)   // "in 3 hr", "5 min ago"
///
/// VoiceOver always gets the long form.
struct RelativeTimeText: View {
    nonisolated enum Style: Sendable {
        /// "now", "5m", "3h", "2d", then a date. For dense rows.
        case compact
        /// "just now", "5 min ago", "in 3 hr", then a date.
        case long
    }

    let date: Date?
    var style: Style = .compact
    var placeholder: String = "—"

    init(_ date: Date?, style: Style = .compact, placeholder: String = "—") {
        self.date = date
        self.style = style
        self.placeholder = placeholder
    }

    /// From seconds since 1970, as Hermes stores session and message times.
    init(epochSeconds: Double?, style: Style = .compact, placeholder: String = "—") {
        self.init(epochSeconds.map { Date(timeIntervalSince1970: $0) }, style: style, placeholder: placeholder)
    }

    /// From an ISO 8601 string, as Hermes stores cron and platform times.
    init(iso8601: String?, style: Style = .compact, placeholder: String = "—") {
        self.init(iso8601.flatMap(Self.parseISO8601), style: style, placeholder: placeholder)
    }

    var body: some View {
        if let date {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                Text(Self.string(for: date, relativeTo: context.date, style: style))
                    .monospacedDigit()
                    .accessibilityLabel(Self.string(for: date, relativeTo: context.date, style: .long))
            }
        } else {
            Text(placeholder)
                .accessibilityLabel("Unknown time")
        }
    }

    // MARK: Formatting (pure, so it can be reused outside a view)

    nonisolated static func string(for date: Date, relativeTo now: Date = .now, style: Style = .compact) -> String {
        let seconds = date.timeIntervalSince(now)
        let magnitude = abs(seconds)
        let isFuture = seconds > 0

        func phrase(_ value: Int, short: String, long: String) -> String {
            switch style {
            case .compact: isFuture ? "in \(value)\(short)" : "\(value)\(short)"
            case .long: isFuture ? "in \(value) \(long)" : "\(value) \(long) ago"
            }
        }

        switch magnitude {
        case ..<45:
            return style == .compact ? "now" : (isFuture ? "in a moment" : "just now")
        case ..<3600:
            return phrase(max(1, Int((magnitude / 60).rounded())), short: "m", long: "min")
        case ..<86_400:
            return phrase(Int((magnitude / 3600).rounded()), short: "h", long: "hr")
        case ..<(7 * 86_400):
            let days = Int((magnitude / 86_400).rounded())
            return phrase(days, short: "d", long: days == 1 ? "day" : "days")
        default:
            let sameYear = Calendar.current.isDate(date, equalTo: now, toGranularity: .year)
            return date.formatted(sameYear ? .dateTime.month(.abbreviated).day() : .dateTime.month(.abbreviated).day().year())
        }
    }

    nonisolated static func parseISO8601(_ text: String) -> Date? {
        if let date = try? Date(text, strategy: .iso8601) { return date }
        // Fractional seconds ("2026-11-30T09:33:12.123456+00:00") need their own strategy.
        let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        if let date = try? fractional.parse(text) { return date }
        // Python's naive `isoformat()` has no zone; read it as UTC.
        if !text.hasSuffix("Z"), !text.contains("+"), let date = try? fractional.parse(text + "Z") { return date }
        return try? Date(text + "Z", strategy: .iso8601)
    }
}

#Preview("RelativeTimeText") {
    let offsets: [TimeInterval] = [-10, -300, -3 * 3600, -2 * 86_400, -40 * 86_400, -400 * 86_400, 90, 5 * 3600, 3 * 86_400]
    return VStack(alignment: .leading, spacing: Spacing.sm) {
        ForEach(offsets, id: \.self) { offset in
            HStack {
                RelativeTimeText(Date.now.addingTimeInterval(offset))
                    .frame(width: 110, alignment: .leading)
                RelativeTimeText(Date.now.addingTimeInterval(offset), style: .long)
            }
        }
        RelativeTimeText(nil)
        RelativeTimeText(iso8601: "2026-11-30T09:33:12.123456+00:00", style: .long)
    }
    .font(.hermesFootnote)
    .foregroundStyle(.hermesInkSecondary)
    .padding()
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .background(.hermesBackground)
}
