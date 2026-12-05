import HermesKit
import SwiftUI

/// The first thing on the System tab: one calm line when all is well, or each
/// problem with what to do about it, most serious first.
struct SystemVerdictView: View {
    let health: SystemHealth
    let macName: String
    let checkedAt: Date?
    /// The latest refresh failed, so this describes the last time the Mac answered.
    var isStale = false
    let act: (SystemHealth.Issue.Remedy) -> Void

    var body: some View {
        if health.isAllClear {
            SystemVerdictHeadline(
                mark: .status(isStale ? .idle : .ok),
                title: isStale ? "Everything was running normally" : "Everything is running normally"
            ) {
                checked
            }
        } else {
            VStack(alignment: .leading, spacing: Spacing.md) {
                ForEach(health.issues) { issue in
                    InlineBanner(
                        issue.severity == .error ? .error : .warning, issue.title, message: issue.message,
                        actionTitle: issue.remedy?.title, action: issue.remedy.map { remedy in { act(remedy) } })
                }
                checked
            }
        }
    }

    /// "Mac Studio, checked 2 min ago", kept current while on screen.
    @ViewBuilder private var checked: some View {
        if let checkedAt {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                let when = RelativeTimeText.string(for: checkedAt, relativeTo: context.date, style: .long)
                Text("\(macName), \(isStale ? "last checked" : "checked") \(when)")
            }
            .font(.hermesFootnote)
            .foregroundStyle(.hermesInkTertiary)
        }
    }
}

/// The verdict when the Mac did not answer at all: what happened and a way to try again.
struct SystemUnreachableVerdict: View {
    let error: HermesError
    let macName: String
    let isRetrying: Bool
    let retry: () -> Void

    private var title: String {
        if error.needsRepairing { return "\(macName) needs pairing again" }
        return error.isConnectivity ? "\(macName) isn’t answering" : "Couldn’t check on Hermes"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            SystemVerdictHeadline(mark: .status(.error), title: title) {
                Text(error.localizedDescription)
                    .font(.hermesCallout)
                    .foregroundStyle(.hermesInkSecondary)
            }
            Button(isRetrying ? "Trying…" : "Try again", action: retry)
                .buttonStyle(.hermesSecondary(fullWidth: false))
                .disabled(isRetrying)
        }
    }
}

/// A large state mark, a title beside it and a quieter line underneath.
struct SystemVerdictHeadline<Detail: View>: View {
    enum Mark {
        case status(StatusDot.Status)
        /// Still finding out.
        case progress
    }

    let mark: Mark
    let title: String
    @ViewBuilder var detail: Detail

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // Beside the words normally; above them at the largest sizes, where the
        // words need the whole width.
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.sm))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Spacing.md))
        layout {
            switch mark {
            case .status(let status):
                // The same symbol and color `StatusDot` uses for this state, at headline size.
                Image(systemName: status.symbol)
                    .font(.hermesTitle)
                    .foregroundStyle(status.color)
                    .accessibilityLabel(status.defaultAccessibilityLabel)
            case .progress:
                ProgressView()
            }
            VStack(alignment: .leading, spacing: Spacing.xs) {
                // On one line when it fits, a step smaller if that is what it takes,
                // and wrapped at full size otherwise. The screens this sits on are
                // short: a second line here is a status row pushed off the bottom.
                ViewThatFits(in: .horizontal) {
                    titleText(.hermesTitle).lineLimit(1)
                    titleText(.hermesTitle3).lineLimit(1)
                    titleText(.hermesTitle)
                }
                detail
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func titleText(_ font: Font) -> some View {
        Text(title)
            .font(font)
            .foregroundStyle(.hermesInk)
            .accessibilityAddTraits(.isHeader)
    }
}

#if DEBUG
#Preview("Verdicts") {
    ScrollView {
        SystemScreenColumn {
            SystemVerdictView(health: SystemHealth(SystemSamples.healthy), macName: "Mac Studio", checkedAt: .now) { _ in }
            SystemVerdictView(health: SystemHealth(SystemSamples.degraded), macName: "Mac Studio", checkedAt: .now) { _ in }
            SystemVerdictView(health: SystemHealth(SystemSamples.stopped), macName: "Mac Studio", checkedAt: .now.addingTimeInterval(-600), isStale: true) { _ in }
            SystemUnreachableVerdict(error: .unreachable("Could not connect to the server."), macName: "Mac Studio", isRetrying: false) {}
            SystemVerdictHeadline(mark: .progress, title: "Checking on Hermes…") { EmptyView() }
        }
    }
    .hermesScreenBackground()
}
#endif
