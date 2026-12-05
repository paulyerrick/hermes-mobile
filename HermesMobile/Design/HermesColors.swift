import SwiftUI
import UIKit

// Color tokens.
//
// The light values come straight from the Hermes "daylight" skin so the app
// reads as the same product as the desktop. The dark values are a matching
// night palette tuned for contrast on a deep navy field.
//
// Use the tokens, never a literal: `.foregroundStyle(.hermesInkSecondary)`,
// `.background(.hermesSurface)`, `Color.hermesAccent`.

nonisolated extension Color {
    /// A color with separate light and dark appearances, from `0xRRGGBB` values.
    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { traits in
            UIColor(rgb: traits.userInterfaceStyle == .dark ? dark : light)
        })
    }
}

nonisolated extension UIColor {
    convenience init(rgb: UInt32, alpha: CGFloat = 1) {
        self.init(
            red: CGFloat((rgb >> 16) & 0xFF) / 255,
            green: CGFloat((rgb >> 8) & 0xFF) / 255,
            blue: CGFloat(rgb & 0xFF) / 255,
            alpha: alpha
        )
    }
}

nonisolated extension Color {
    // MARK: Brand

    /// Interactive tint: links, selected tabs, icons that act. Text-safe on every surface.
    static let hermesAccent = Color(light: 0x2563EB, dark: 0x6AA6FF)
    /// A heavier accent for emphasis next to `hermesAccent` (active labels, strong links).
    static let hermesAccentStrong = Color(light: 0x1D4ED8, dark: 0x9CC3FF)
    /// Solid fill that sits under `hermesOnAccent` text (primary buttons, the user's chat bubble).
    static let hermesAccentFill = Color(light: 0x2563EB, dark: 0x2F6BEA)
    /// Quiet accent wash: selected rows, badges, highlighted chips.
    static let hermesAccentSoft = Color(light: 0xDBEAFE, dark: 0x16294D)
    /// Text and icons on `hermesAccentFill`.
    static let hermesOnAccent = Color(light: 0xFFFFFF, dark: 0xFFFFFF)
    /// Hermes's second voice: labels, metadata that should stand apart from the accent.
    static let hermesTeal = Color(light: 0x0F766E, dark: 0x2DD4BF)

    // MARK: Status

    static let hermesOK = Color(light: 0x15803D, dark: 0x4ADE80)
    static let hermesWarn = Color(light: 0xB45309, dark: 0xFBBF24)
    static let hermesError = Color(light: 0xB91C1C, dark: 0xF87171)
    static let hermesOKSoft = Color(light: 0xDCFCE7, dark: 0x0F2E1C)
    static let hermesWarnSoft = Color(light: 0xFEF3C7, dark: 0x33240A)
    static let hermesErrorSoft = Color(light: 0xFEE2E2, dark: 0x3A1517)

    // MARK: Ink

    /// Primary text.
    static let hermesInk = Color(light: 0x0F172A, dark: 0xF1F5F9)
    /// Supporting text: descriptions, values, previews.
    static let hermesInkSecondary = Color(light: 0x475569, dark: 0xA9B6C9)
    /// Quiet text: timestamps, section labels, placeholders. Still passes 4.5:1 on the background.
    static let hermesInkTertiary = Color(light: 0x64748B, dark: 0x8291A7)

    // MARK: Surfaces

    /// The screen itself.
    static let hermesBackground = Color(light: 0xF8FAFC, dark: 0x0B1220)
    /// Raised content: sheets, the composer, a selected card. Use sparingly; screens are flat.
    static let hermesSurface = Color(light: 0xFFFFFF, dark: 0x121B2D)
    /// Recessed content: code and tool output, chips, status strips.
    static let hermesSurfaceSunken = Color(light: 0xE5EDF8, dark: 0x18233A)
    /// The one-pixel rule that separates groups.
    static let hermesHairline = Color(light: 0xD6DFEB, dark: 0x25324A)

    // MARK: Extra tints (thread sources)

    static let hermesSky = Color(light: 0x0369A1, dark: 0x38BDF8)
    static let hermesViolet = Color(light: 0x6D28D9, dark: 0xA78BFA)
}

// Lets the tokens be written in leading-dot form wherever a ShapeStyle is expected:
// `.foregroundStyle(.hermesAccent)`, `.background(.hermesSurfaceSunken)`.
nonisolated extension ShapeStyle where Self == Color {
    static var hermesAccent: Color { Color.hermesAccent }
    static var hermesAccentStrong: Color { Color.hermesAccentStrong }
    static var hermesAccentFill: Color { Color.hermesAccentFill }
    static var hermesAccentSoft: Color { Color.hermesAccentSoft }
    static var hermesOnAccent: Color { Color.hermesOnAccent }
    static var hermesTeal: Color { Color.hermesTeal }
    static var hermesOK: Color { Color.hermesOK }
    static var hermesWarn: Color { Color.hermesWarn }
    static var hermesError: Color { Color.hermesError }
    static var hermesOKSoft: Color { Color.hermesOKSoft }
    static var hermesWarnSoft: Color { Color.hermesWarnSoft }
    static var hermesErrorSoft: Color { Color.hermesErrorSoft }
    static var hermesInk: Color { Color.hermesInk }
    static var hermesInkSecondary: Color { Color.hermesInkSecondary }
    static var hermesInkTertiary: Color { Color.hermesInkTertiary }
    static var hermesBackground: Color { Color.hermesBackground }
    static var hermesSurface: Color { Color.hermesSurface }
    static var hermesSurfaceSunken: Color { Color.hermesSurfaceSunken }
    static var hermesHairline: Color { Color.hermesHairline }
    static var hermesSky: Color { Color.hermesSky }
    static var hermesViolet: Color { Color.hermesViolet }
}

#Preview("Color tokens") {
    let swatches: [(String, Color)] = [
        ("hermesAccent", .hermesAccent), ("hermesAccentStrong", .hermesAccentStrong),
        ("hermesAccentFill", .hermesAccentFill), ("hermesAccentSoft", .hermesAccentSoft),
        ("hermesTeal", .hermesTeal), ("hermesOK", .hermesOK), ("hermesWarn", .hermesWarn),
        ("hermesError", .hermesError), ("hermesOKSoft", .hermesOKSoft), ("hermesWarnSoft", .hermesWarnSoft),
        ("hermesErrorSoft", .hermesErrorSoft), ("hermesInk", .hermesInk),
        ("hermesInkSecondary", .hermesInkSecondary), ("hermesInkTertiary", .hermesInkTertiary),
        ("hermesBackground", .hermesBackground), ("hermesSurface", .hermesSurface),
        ("hermesSurfaceSunken", .hermesSurfaceSunken), ("hermesHairline", .hermesHairline),
        ("hermesSky", .hermesSky), ("hermesViolet", .hermesViolet),
    ]
    return ScrollView {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            ForEach(swatches, id: \.0) { name, color in
                HStack(spacing: Spacing.md) {
                    RoundedRectangle(cornerRadius: Radius.sm)
                        .fill(color)
                        .frame(width: 44, height: 28)
                        .overlay(RoundedRectangle(cornerRadius: Radius.sm).strokeBorder(.hermesHairline))
                    Text(name).font(.hermesMonoSmall).foregroundStyle(.hermesInk)
                }
            }
        }
        .padding(Spacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    .background(.hermesBackground)
}
