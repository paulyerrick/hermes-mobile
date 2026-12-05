import HermesKit
import SwiftUI

// Small pieces the Automations screens share.

/// Where a job's results go: the channel's glyph and name.
struct AutomationsDeliveryLabel: View {
    let delivery: AutomationsDelivery

    var body: some View {
        Label {
            Text(delivery.title)
        } icon: {
            Image(systemName: delivery.symbol)
                .imageScale(.small)
                .foregroundStyle(.hermesInkTertiary)
        }
        .labelStyle(AutomationsTightLabelStyle())
        .font(.hermesFootnote)
        .foregroundStyle(.hermesInkSecondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Delivers to: \(delivery.title)")
    }
}

/// Icon and title a small, fixed gap apart, the icon on the first line of the title.
struct AutomationsTightLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.xs + Spacing.xxs) {
            configuration.icon
            configuration.title
        }
    }
}

/// A titled group of list rows.
///
/// The title is a row of its own rather than a `Section` header: a plain list pins
/// its section headers under the navigation bar, where they would sit on top of the
/// rows scrolling beneath them.
struct AutomationsGroup<Content: View>: View {
    private let title: String
    private let count: Int?
    private let content: Content

    init(_ title: String, count: Int? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.count = count
        self.content = content()
    }

    var body: some View {
        Section {
            SectionHeader(title, count: count)
                .automationsDetailRow()
                .listRowBackground(Color.hermesBackground)
                .listRowSeparator(.hidden)
                .listRowInsets(
                    EdgeInsets(top: Spacing.xl, leading: Layout.screenMargin, bottom: Spacing.xs, trailing: Layout.screenMargin))
            content
                .automationsDetailRow()
                .hermesListRow()
        }
    }
}

extension View {
    /// `hermesDetailWidth()` for a row of a list: keeps the row's content, and the rule
    /// under it, from stretching across a detail column wider than `Layout.detailWidth`.
    /// The content stays leading-aligned inside that width. No effect in a narrower column.
    func automationsDetailRow() -> some View {
        frame(maxWidth: Layout.detailWidth, alignment: .leading)
            // Rows that open with a status dot would otherwise start their rule after the dot.
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            .alignmentGuide(.listRowSeparatorTrailing) { $0[.trailing] }
            .frame(maxWidth: .infinity)
    }
}

/// Buttons side by side at equal widths. A button whose label needs more than an equal
/// share gets what it needs, and the others share the rest.
///
/// Its ideal width is the least that keeps every label on one line, so inside a
/// `ViewThatFits` it gives way to a stack when the labels do not fit:
///
///     ViewThatFits(in: .horizontal) {
///         AutomationsButtonRow { buttons }
///         VStack { buttons }
///     }
struct AutomationsButtonRow: SwiftUI.Layout {
    var spacing: CGFloat = Spacing.md

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ideals = subviews.map { $0.sizeThatFits(.unspecified) }
        let natural = ideals.reduce(0) { $0 + $1.width } + gaps(subviews.count)
        let height = ideals.map(\.height).max() ?? 0
        guard let width = proposal.width, width.isFinite else { return CGSize(width: natural, height: height) }
        return CGSize(width: max(width, natural), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let ideals = subviews.map { $0.sizeThatFits(.unspecified).width }
        let widths = Self.widths(for: ideals, sharing: bounds.width - gaps(subviews.count))
        var x = bounds.minX
        for (subview, width) in zip(subviews, widths) {
            subview.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: width, height: bounds.height))
            x += width + spacing
        }
    }

    private func gaps(_ count: Int) -> CGFloat {
        spacing * CGFloat(max(count - 1, 0))
    }

    /// Equal shares of `total`, except that anything needing more than its share keeps
    /// what it needs and the rest divide what is left.
    static func widths(for ideals: [CGFloat], sharing total: CGFloat) -> [CGFloat] {
        var widths = ideals
        var sharing = Array(ideals.indices)
        var remaining = total
        while !sharing.isEmpty {
            let share = remaining / CGFloat(sharing.count)
            let needsMore = sharing.filter { ideals[$0] > share }
            if needsMore.isEmpty {
                for index in sharing { widths[index] = share }
                break
            }
            for index in needsMore { remaining -= ideals[index] }
            sharing.removeAll { needsMore.contains($0) }
        }
        return widths
    }
}

/// Long content cut off after a few lines, with a button to show the rest.
///
///     AutomationsExpandable { MarkdownText(job.prompt) }
///
/// The button only appears when there is more to show.
struct AutomationsExpandable<Content: View>: View {
    private let content: Content
    private let startsExpanded: Bool

    @State private var isExpanded = false
    @State private var fullHeight: CGFloat = 0
    /// About seven lines of body text; grows with Dynamic Type.
    @ScaledMetric(relativeTo: .body) private var collapsedHeight: CGFloat = 150
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(startsExpanded: Bool = false, @ViewBuilder content: () -> Content) {
        self.content = content()
        self.startsExpanded = startsExpanded
        _isExpanded = State(initialValue: startsExpanded)
    }

    /// A line or two over the limit is not worth hiding.
    private var overflows: Bool { fullHeight > collapsedHeight * 1.25 }
    private var isCut: Bool { overflows && !isExpanded }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            content
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fullHeight = $0 }
                .frame(maxWidth: .infinity, maxHeight: isCut ? collapsedHeight : nil, alignment: .topLeading)
                .clipped()
                .mask {
                    // Fade the last lines out so the cut reads as "there is more", not as the end.
                    LinearGradient(
                        stops: [.init(color: .black, location: isCut ? 0.7 : 1), .init(color: isCut ? .clear : .black, location: 1)],
                        startPoint: .top, endPoint: .bottom)
                }
            if overflows {
                Button(isExpanded ? "Show less" : "Show all") {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { isExpanded.toggle() }
                }
                .buttonStyle(.borderless)
                .font(.hermesSubheadline.weight(.semibold))
                .foregroundStyle(.hermesAccent)
                .frame(minHeight: Layout.minTapTarget, alignment: .leading)
                .contentShape(Rectangle())
            }
        }
    }
}

/// What happened after "Run now": started, where the result goes, or why not.
struct CronJobRunWatchBanner: View {
    let job: CronJob
    let watch: CronJobRunWatch
    var openRun: ((SessionSummary) -> Void)?
    var dismiss: (() -> Void)?

    var body: some View {
        let name = "“\(job.displayName)”"
        let destination = Self.whereItGoes(job)
        switch watch.phase {
        case .starting:
            InlineBanner(.info, "Starting \(name) on the Mac", message: "\(destination) The run will appear under its recent runs.")
        case .started(let run):
            InlineBanner(
                .success, run.isActive ? "\(name) is running" : "\(name) ran",
                message: destination,
                actionTitle: openRun == nil ? nil : "Open the run",
                action: openRun.map { open in { open(run) } })
        case .finished:
            InlineBanner(.success, "\(name) ran", message: destination, actionTitle: dismiss == nil ? nil : "Dismiss", action: dismiss)
        case .unconfirmed:
            InlineBanner(
                .warning, "No new run yet for \(name)",
                message: "Hermes was asked to run it, but nothing has shown up after a minute. It may still be starting: pull down to check again.",
                actionTitle: dismiss == nil ? nil : "Dismiss", action: dismiss)
        case .failed(let reason):
            InlineBanner(.error, "Couldn’t run \(name)", message: reason, actionTitle: dismiss == nil ? nil : "Dismiss", action: dismiss)
        }
    }

    /// "The result goes to Telegram." / "The result stays on the Mac."
    static func whereItGoes(_ job: CronJob) -> String {
        let delivery = job.delivery
        if (job.deliver ?? "local") == "local" { return "The result stays on the Mac." }
        // "send the result to Telegram" → "Hermes will send the result to Telegram."
        return "Hermes will \(delivery.sentence)."
    }
}
