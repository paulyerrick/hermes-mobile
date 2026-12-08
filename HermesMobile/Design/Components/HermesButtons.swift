import SwiftUI

// The two button looks. Call sites pick a style; the style owns size, radius,
// color and the pressed/disabled feedback.
//
//     Button("Scan pairing code") { … }.buttonStyle(.hermesPrimary)
//     Button("Paste a link instead") { … }.buttonStyle(.hermesSecondary)
//     Button("Retry") { … }.buttonStyle(.hermesSecondary(fullWidth: false))
//     Button("Disconnect", role: .destructive) { … }.buttonStyle(.hermesSecondary)
//
// A `Label` works as the button's content; the icon sits before the title.

/// The one action a screen is asking for: a solid accent fill.
struct PrimaryButtonStyle: ButtonStyle {
    var fullWidth = true

    func makeBody(configuration: Configuration) -> some View {
        HermesButtonBody(configuration: configuration, fullWidth: fullWidth, prominence: .primary)
    }
}

/// Everything else: a quiet tinted wash.
struct SecondaryButtonStyle: ButtonStyle {
    var fullWidth = true

    func makeBody(configuration: Configuration) -> some View {
        HermesButtonBody(configuration: configuration, fullWidth: fullWidth, prominence: .secondary)
    }
}

extension ButtonStyle where Self == PrimaryButtonStyle {
    static var hermesPrimary: PrimaryButtonStyle { PrimaryButtonStyle() }
    static func hermesPrimary(fullWidth: Bool) -> PrimaryButtonStyle { PrimaryButtonStyle(fullWidth: fullWidth) }
}

extension ButtonStyle where Self == SecondaryButtonStyle {
    static var hermesSecondary: SecondaryButtonStyle { SecondaryButtonStyle() }
    static func hermesSecondary(fullWidth: Bool) -> SecondaryButtonStyle { SecondaryButtonStyle(fullWidth: fullWidth) }
}

private struct HermesButtonBody: View {
    enum Prominence { case primary, secondary }

    let configuration: ButtonStyleConfiguration
    let fullWidth: Bool
    let prominence: Prominence

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isDestructive: Bool { configuration.role == .destructive }

    private var foreground: Color {
        switch prominence {
        case .primary: .hermesOnAccent
        case .secondary: isDestructive ? .hermesError : .hermesInk
        }
    }

    private var background: Color {
        switch prominence {
        case .primary: isDestructive ? .hermesErrorFill : .hermesAccentFill
        case .secondary: isDestructive ? .hermesErrorSoft : .portalActionSlab
        }
    }

    private var border: Color {
        switch prominence {
        case .primary: .clear
        case .secondary: isDestructive ? .hermesError.opacity(0.45) : .hermesHairline
        }
    }

    var body: some View {
        configuration.label
            .font(.hermesHeadline)
            .multilineTextAlignment(.center)
            .foregroundStyle(foreground)
            .padding(.horizontal, Spacing.xl)
            .padding(.vertical, Spacing.md)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: fullWidth ? 46 : Layout.minTapTarget)
            .background(background, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous).strokeBorder(border, lineWidth: 1))
            .opacity(isEnabled ? (configuration.isPressed ? 0.78 : 1) : 0.4)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.99 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
            .contentShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
    }
}

#Preview("Buttons") {
    VStack(spacing: Spacing.md) {
        Button {} label: { Label("Scan pairing code", systemImage: "qrcode.viewfinder") }
            .buttonStyle(.hermesPrimary)
        Button("Paste a link instead") {}
            .buttonStyle(.hermesSecondary)
        Button("Disconnect this Mac", role: .destructive) {}
            .buttonStyle(.hermesSecondary)
        Button("Delete thread", role: .destructive) {}
            .buttonStyle(.hermesPrimary)
        Button("Disabled") {}
            .buttonStyle(.hermesPrimary)
            .disabled(true)
        HStack {
            Button("Retry") {}.buttonStyle(.hermesSecondary(fullWidth: false))
            Button("Continue") {}.buttonStyle(.hermesPrimary(fullWidth: false))
        }
    }
    .padding(Layout.screenMargin)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(.hermesBackground)
}
