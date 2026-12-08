import SwiftUI
import UIKit

// Color tokens — Hermes Portal design language (Canary).
//
// One navy family on dark (canvas #0A0A1A -> elevated #0D0D1E -> composer #171635 ->
// active agent slab #2E2EA8), crisp white/light-gray layers on light (#F2F2F2 -> #FFFFFF),
// and one electric brand gesture (#0000F2 fill, #8585FF AA ink on dark).
//
// Use the tokens, never a literal: `.foregroundStyle(.hermesInkSecondary)`,
// `.background(.hermesSurface)`, `Color.hermesAccent`.

nonisolated extension Color {
    /// A color with separate light and dark appearances, from `0xRRGGBB` values.
    init(light: UInt32, dark: UInt32, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) {
        self.init(uiColor: UIColor { traits in
            if traits.userInterfaceStyle == .dark {
                UIColor(rgb: dark, alpha: darkAlpha)
            } else {
                UIColor(rgb: light, alpha: lightAlpha)
            }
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
    // MARK: Brand (Portal #0000F2 / #8585FF)

    /// Interactive tint: links, selected tabs, thin rings, counts. Passes AA on navy (#8585FF) and light (#0000F2).
    static let hermesAccent = Color(light: 0x0000F2, dark: 0x8585FF)
    /// Emphasized brand ink beside `hermesAccent`.
    static let hermesAccentStrong = Color(light: 0x0000C8, dark: 0xA8A8FF)
    /// Solid Portal brand fill (#0000F2): primary actions, toggles, Send, active chips.
    static let hermesAccentFill = Color(light: 0x0000F2, dark: 0x0000F2)
    /// Quiet brand wash: selected rows, count badges, highlighted chips (`--portal-surface-brand-selected`).
    static let hermesAccentSoft = Color(light: 0x0000F2, dark: 0x0000F2, lightAlpha: 0.10, darkAlpha: 0.25)
    /// Text and icons on `hermesAccentFill` (`--portal-raw-white` #F2F2F2).
    static let hermesOnAccent = Color(light: 0xF2F2F2, dark: 0xF2F2F2)
    /// Secondary technical accent (Cyan / Teal).
    static let hermesTeal = Color(light: 0x00696B, dark: 0x3FD68A)

    // MARK: Status (Portal status family)

    /// Online / connected (`--portal-raw-mint-deep` light, `--portal-raw-green` dark).
    static let hermesOK = Color(light: 0x0F6D4A, dark: 0x00F279)
    /// Pending / working / attention (`--portal-raw-badge-amber` light, `--portal-raw-orange` dark).
    static let hermesWarn = Color(light: 0x8A4B00, dark: 0xF27900)
    /// Attention amber (`--portal-raw-amber`).
    static let hermesAttention = Color(light: 0x8A4B00, dark: 0xF2C230)
    /// Danger / error ink (`--portal-raw-danger` light, `--portal-raw-danger-bright` dark).
    static let hermesError = Color(light: 0xA22A20, dark: 0xFF7373)
    /// Solid danger slab (`--portal-raw-danger`).
    static let hermesErrorFill = Color(light: 0xA22A20, dark: 0xA22A20)
    static let hermesOKSoft = Color(light: 0xE6F4EC, dark: 0x007A3D, lightAlpha: 1, darkAlpha: 0.30)
    static let hermesWarnSoft = Color(light: 0xFFF4E0, dark: 0x5C3B00, lightAlpha: 1, darkAlpha: 0.55)
    static let hermesErrorSoft = Color(light: 0xFDECEC, dark: 0xA22A20, lightAlpha: 1, darkAlpha: 0.16)

    // MARK: Ink ladder (AA >= 4.5:1 across all Portal surfaces)

    /// Primary text (`#0B0B24` navy ink on light, `#F2F2F2` on dark).
    static let hermesInk = Color(light: 0x0B0B24, dark: 0xF2F2F2)
    /// Supporting text: descriptions, values, previews (70-80% ink).
    static let hermesInkSecondary = Color(light: 0x0B0B24, dark: 0xF2F2F2, lightAlpha: 0.76, darkAlpha: 0.72)
    /// Quiet text: timestamps, mono captions, placeholders (60-64% ink floor).
    static let hermesInkTertiary = Color(light: 0x0B0B24, dark: 0xF2F2F2, lightAlpha: 0.62, darkAlpha: 0.60)

    // MARK: Portal Surfaces (Navy, flat, layered)

    /// The screen canvas (`#F2F2F2` light, `#0A0A1A` dark).
    static let hermesBackground = Color(light: 0xF2F2F2, dark: 0x0A0A1A)
    /// Elevated / floating fill: sheets, menus, cards (`#FFFFFF` light, `#0D0D1E` dark).
    static let hermesSurface = Color(light: 0xFFFFFF, dark: 0x0D0D1E)
    /// Recessed content: code blocks, tool output, chips, input fields.
    static let hermesSurfaceSunken = Color(light: 0xE6E7F0, dark: 0x13132A)
    /// The one-pixel Portal hairline (`10%` ink).
    static let hermesHairline = Color(light: 0x0B0B24, dark: 0xFFFFFF, lightAlpha: 0.10, darkAlpha: 0.10)

    // MARK: Portal Sidebar, Agent Cards & Composer

    /// Machine container card fill (`--portal-sidebar-machine-fill`: 2-4% ink on navy, crisp white on light).
    static let portalMachineCard = Color(light: 0xFFFFFF, dark: 0xFFFFFF, lightAlpha: 0.82, darkAlpha: 0.03)
    /// Resting agent card fill (`--portal-sidebar-agent-fill`: navy card on dark, pale brand wash on light).
    static let portalAgentCard = Color(light: 0x0000F2, dark: 0x141532, lightAlpha: 0.06, darkAlpha: 1.0)
    /// Open / selected agent card fill (`--portal-sidebar-agent-fill-open`: `#2E2EA8` brand slab on dark).
    static let portalAgentCardOpen = Color(light: 0x0000F2, dark: 0x2E2EA8, lightAlpha: 0.10, darkAlpha: 1.0)
    /// Agent card rule (visible in light mode, subtle hairline in dark).
    static let portalAgentCardRule = Color(light: 0x0000F2, dark: 0xFFFFFF, lightAlpha: 0.14, darkAlpha: 0.08)
    /// Open agent card rule (solid brand blue in light, bright translucent edge in dark).
    static let portalAgentCardRuleOpen = Color(light: 0x0000F2, dark: 0x8585FF, lightAlpha: 0.90, darkAlpha: 0.45)
    /// New chat / panel start slab (`--portal-sidebar-action`: light/5 on dark, dark/3 on light).
    static let portalActionSlab = Color(light: 0x0B0B24, dark: 0xFFFFFF, lightAlpha: 0.04, darkAlpha: 0.06)
    /// Docked composer card (`--portal-composer-fill`: `#171635` on dark, `#FFFFFF` on light).
    static let portalComposerFill = Color(light: 0xFFFFFF, dark: 0x171635)
    /// User message bubble (`--portal-raw-ink-5` / subtle neutral surface, never loud blue).
    static let portalUserBubble = Color(light: 0x0B0B24, dark: 0xFFFFFF, lightAlpha: 0.06, darkAlpha: 0.08)
    /// Composer spectrum edge stops (`#0000F2` -> `#AA1515` -> `#DDD61C`).
    static let portalSpectrumRed = Color(light: 0xAA1515, dark: 0xAA1515)
    static let portalSpectrumYellow = Color(light: 0xDDD61C, dark: 0xDDD61C)

    // MARK: Extra tints (thread sources & accents)

    static let hermesSky = Color(light: 0x00696B, dark: 0x00F2F2)
    static let hermesViolet = Color(light: 0x6D28D9, dark: 0xB79CFF)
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
    static var hermesAttention: Color { Color.hermesAttention }
    static var hermesError: Color { Color.hermesError }
    static var hermesErrorFill: Color { Color.hermesErrorFill }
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
    static var portalMachineCard: Color { Color.portalMachineCard }
    static var portalAgentCard: Color { Color.portalAgentCard }
    static var portalAgentCardOpen: Color { Color.portalAgentCardOpen }
    static var portalAgentCardRule: Color { Color.portalAgentCardRule }
    static var portalAgentCardRuleOpen: Color { Color.portalAgentCardRuleOpen }
    static var portalActionSlab: Color { Color.portalActionSlab }
    static var portalComposerFill: Color { Color.portalComposerFill }
    static var portalUserBubble: Color { Color.portalUserBubble }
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
