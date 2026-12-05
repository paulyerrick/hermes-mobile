import SwiftUI

// The few pieces the System screens share. Everything else comes from the design system.

/// A titled group of rows with a hairline between neighbours: the flat container
/// every System screen is built from (the same shape as `ConnectionSummaryView`).
///
///     SystemSection("Model") {
///         KeyValueRow("Model", value: "glm-5.3-flash")
///         KeyValueRow("Provider", value: "ollama-cloud")
///     }
///
/// Pass `tappableRows: true` when the rows are links that bring their own vertical
/// padding, so each one keeps a full-height tap target. Pass `compactRows: true`
/// for a list of one-line facts that should be read together on a short screen.
struct SystemSection<Trailing: View, Content: View>: View {
    private let title: String
    private let count: Int?
    private let tappableRows: Bool
    private let compactRows: Bool
    private let trailing: Trailing
    private let content: Content

    init(
        _ title: String, count: Int? = nil, tappableRows: Bool = false, compactRows: Bool = false,
        @ViewBuilder trailing: () -> Trailing, @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.count = count
        self.tappableRows = tappableRows
        self.compactRows = compactRows
        self.trailing = trailing()
        self.content = content()
    }

    private var rowSpacing: CGFloat {
        if tappableRows { return 0 }
        return compactRows ? Spacing.sm : Spacing.md
    }

    var body: some View {
        VStack(alignment: .leading, spacing: tappableRows ? Spacing.xs : Spacing.md) {
            SectionHeader(title, count: count) { trailing }
            VStack(alignment: .leading, spacing: rowSpacing) {
                Group(subviews: content) { rows in
                    ForEach(rows) { row in
                        row
                        if row.id != rows.last?.id { Hairline() }
                    }
                }
            }
        }
    }
}

extension SystemSection where Trailing == EmptyView {
    init(
        _ title: String, count: Int? = nil, tappableRows: Bool = false, compactRows: Bool = false,
        @ViewBuilder content: () -> Content
    ) {
        self.init(
            title, count: count, tappableRows: tappableRows, compactRows: compactRows, trailing: { EmptyView() },
            content: content)
    }
}

/// A thin bar showing a share of a whole. Decorative: the words next to it carry the number.
struct SystemMeter: View {
    /// 0 to 1.
    let fraction: Double
    var tint: Color = .hermesAccent

    @ScaledMetric(relativeTo: .footnote) private var height: CGFloat = 6

    private var clamped: Double { fraction.isFinite ? min(max(fraction, 0), 1) : 0 }

    var body: some View {
        Capsule()
            .fill(.hermesSurfaceSunken)
            .frame(height: height)
            .overlay(alignment: .leading) {
                if clamped > 0 {
                    GeometryReader { proxy in
                        // Never narrower than a dot, so a tiny share is still visible.
                        Capsule()
                            .fill(tint)
                            .frame(width: max(height, proxy.size.width * clamped))
                    }
                }
            }
            .accessibilityHidden(true)
    }
}

/// One row of a ranked list: a name, its share of the total as a number and a bar,
/// and a quiet line of detail.
///
///     SystemShareRow(title: "Terminal", share: 30.6, detail: "1,896 calls")
struct SystemShareRow: View {
    let title: String
    /// 0 to 100.
    let share: Double
    var detail: String?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            // The share sits at the trailing edge, or under the name at the largest sizes.
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.xs))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Spacing.md))
            layout {
                Text(title)
                    .font(.hermesBody)
                    .foregroundStyle(.hermesInk)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(SystemFormat.percent(share))
                    .font(.hermesSubheadline)
                    .monospacedDigit()
                    .foregroundStyle(.hermesInkSecondary)
                    .fixedSize()
            }
            SystemMeter(fraction: share / 100)
            if let detail {
                Text(detail)
                    .font(.hermesFootnote)
                    .foregroundStyle(.hermesInkTertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue([SystemFormat.percent(share), detail].compactMap(\.self).joined(separator: ", "))
    }
}

/// The label of a row that opens another screen: symbol, title, a line of detail, chevron.
///
/// Beside a detail column the chevron is left out: the screen opens next to the
/// row, not over it, and the open row is marked instead (`hermesSelectedRow`).
struct SystemLinkLabel: View {
    let symbol: String
    let title: String
    var detail: String?

    @ScaledMetric(relativeTo: .body) private var symbolWidth: CGFloat = 26
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.showsDetailColumn) private var showsDetailColumn

    var body: some View {
        HStack(spacing: Spacing.md) {
            // Decoration: at the largest sizes the words get its room.
            if !dynamicTypeSize.isAccessibilitySize {
                Image(systemName: symbol)
                    .font(.hermesBody)
                    .foregroundStyle(.hermesAccent)
                    .frame(width: symbolWidth)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(title)
                    .font(.hermesBody)
                    .foregroundStyle(.hermesInk)
                if let detail {
                    Text(detail)
                        .font(.hermesFootnote)
                        .foregroundStyle(.hermesInkSecondary)
                }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: Spacing.sm)
            if !showsDetailColumn {
                Image(systemName: "chevron.right")
                    .font(.hermesFootnote.weight(.semibold))
                    .foregroundStyle(.hermesInkTertiary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, Spacing.xs + Spacing.xxs)
        .frame(maxWidth: .infinity, minHeight: Layout.minTapTarget, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// The scrolling column every System screen puts its sections in.
///
/// The root is a list of short rows, so it stays at the readable width. The
/// screens it opens (`isDetail`) may grow to the detail width, so a chart or a
/// row of numbers uses a wide detail column instead of sitting in the middle of it.
struct SystemScreenColumn<Content: View>: View {
    var spacing: CGFloat = Spacing.xxl
    var isDetail = false
    /// The room above the first section. Less under a large title, which brings its own.
    var topPadding: CGFloat = Spacing.lg
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            content
        }
        .padding(.horizontal, Layout.screenMargin)
        .padding(.top, topPadding)
        .padding(.bottom, Spacing.lg)
        .frame(maxWidth: isDetail ? Layout.detailWidth : Layout.readableWidth, alignment: .leading)
        .frame(maxWidth: .infinity)
    }
}

/// One line of the status list: a part of the install on the leading edge, its
/// state on the trailing edge.
///
/// When the two do not fit side by side (a narrow column, a long state) the
/// state drops under the name in one piece, so neither is broken mid-phrase to
/// make room for the other. At the largest text sizes every row is laid out
/// that way, like `KeyValueRow`.
struct SystemStatusRow: View {
    let name: String
    let status: StatusDot.Status
    let words: String

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                stacked
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.lg) {
                        nameText
                        Spacer(minLength: 0)
                        StatusDot(status, label: words)
                    }
                    .lineLimit(1)
                    stacked
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var stacked: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            nameText
            StatusDot(status, label: words)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var nameText: some View {
        Text(name)
            .font(.hermesSubheadline)
            .foregroundStyle(.hermesInkSecondary)
    }
}

#Preview("System pieces") {
    ScrollView {
        SystemScreenColumn {
            SystemSection("Status") {
                SystemStatusRow(name: "Bot service", status: .ok, words: "Running")
                SystemStatusRow(name: "Telegram", status: .error, words: "Disconnected")
                SystemStatusRow(name: "Right now", status: .busy, words: "Working on 2 tasks, 3 threads active, and a long state besides")
            }
            SystemSection("Details", tappableRows: true) {
                SystemLinkLabel(symbol: "chart.bar", title: "Usage", detail: "2.5M tokens in the last 7 days")
                SystemLinkLabel(symbol: "text.alignleft", title: "Logs")
            }
            SystemSection("Most used tools", count: 3) {
                SystemShareRow(title: "Terminal", share: 30.6, detail: "1,896 calls")
                SystemShareRow(title: "Web search", share: 9.3, detail: "574 calls")
                SystemShareRow(title: "Patch", share: 0.4, detail: "12 calls")
            }
        }
    }
    .hermesScreenBackground()
}
