import SwiftUI

/// A small state indicator: a colored dot, optionally with a text label.
///
///     StatusDot(.ok)                         // dot only, VoiceOver says "OK"
///     StatusDot(.busy, label: "Running")     // dot + visible label
///     StatusDot(.error, accessibilityLabel: "Telegram disconnected")
///
/// Color is never the only signal: with Differentiate Without Color on, each
/// state draws its own symbol.
struct StatusDot: View {
    nonisolated enum Status: String, Sendable, CaseIterable, Hashable {
        case ok, warn, error, idle, busy

        var color: Color {
            switch self {
            case .ok: .hermesOK
            case .warn: .hermesWarn
            case .error: .hermesError
            case .idle: .hermesInkTertiary
            case .busy: .hermesAccent
            }
        }

        /// What VoiceOver says when no label is given.
        var defaultAccessibilityLabel: String {
            switch self {
            case .ok: "OK"
            case .warn: "Needs attention"
            case .error: "Error"
            case .idle: "Idle"
            case .busy: "Busy"
            }
        }

        var symbol: String {
            switch self {
            case .ok: "checkmark.circle.fill"
            case .warn: "exclamationmark.triangle.fill"
            case .error: "xmark.octagon.fill"
            case .idle: "circle"
            case .busy: "circle.dotted"
            }
        }
    }

    let status: Status
    var label: String?
    var accessibilityLabel: String?

    @ScaledMetric(relativeTo: .footnote) private var diameter: CGFloat = 8
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor

    init(_ status: Status, label: String? = nil, accessibilityLabel: String? = nil) {
        self.status = status
        self.label = label
        self.accessibilityLabel = accessibilityLabel
    }

    var body: some View {
        HStack(spacing: Spacing.xs + Spacing.xxs) {
            indicator
            if let label {
                Text(label)
                    .font(.hermesFootnote)
                    .foregroundStyle(.hermesInkSecondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel ?? label ?? status.defaultAccessibilityLabel)
    }

    @ViewBuilder private var indicator: some View {
        if differentiateWithoutColor {
            Image(systemName: status.symbol)
                .font(.caption2.weight(.bold))
                .foregroundStyle(status.color)
        } else if status == .busy && !reduceMotion {
            dot.phaseAnimator([1.0, 0.3]) { view, opacity in
                view.opacity(opacity)
            } animation: { _ in
                .easeInOut(duration: 0.8)
            }
        } else {
            dot
        }
    }

    private var dot: some View {
        Circle()
            .fill(status.color)
            .frame(width: diameter, height: diameter)
    }
}

#Preview("StatusDot") {
    VStack(alignment: .leading, spacing: Spacing.md) {
        ForEach(StatusDot.Status.allCases, id: \.self) { status in
            HStack(spacing: Spacing.xl) {
                StatusDot(status)
                StatusDot(status, label: status.defaultAccessibilityLabel)
            }
        }
    }
    .padding()
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(.hermesBackground)
}
