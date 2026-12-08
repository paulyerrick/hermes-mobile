import HermesKit
import SwiftUI
import UIKit

// MARK: - Portal Agent Orb Palette & Hashing (matches Hermes Agent Canary)

/// The 8 snapped Portal swatches from Canary's `portal-agent-avatar`.
nonisolated enum PortalAgentSwatch: String, CaseIterable, Sendable, Hashable {
    case blue, violet, pink, red, orange, yellow, green, cyan

    var hueDegrees: Double {
        switch self {
        case .blue: 240
        case .violet: 263
        case .pink: 337
        case .red: 0
        case .orange: 23
        case .yellow: 60
        case .green: 150
        case .cyan: 180
        }
    }

    /// Duotone tint color (adapts yellow/green/cyan for legibility on light backgrounds, matching Canary).
    var color: Color {
        switch self {
        case .blue: Color(light: 0x0000F2, dark: 0x0000F2)
        case .violet: Color(light: 0x6D28D9, dark: 0x6D28D9)
        case .pink: Color(light: 0xB0124F, dark: 0xB0124F)
        case .red: Color(light: 0xC40D0D, dark: 0xC40D0D)
        case .orange: Color(light: 0xA33F00, dark: 0xA33F00)
        case .yellow: Color(light: 0x9E7400, dark: 0xD4BE00)
        case .green: Color(light: 0x007A3D, dark: 0x00C964)
        case .cyan: Color(light: 0x00696B, dark: 0x00C8C8)
        }
    }

    private var hexMatch: Set<String> {
        switch self {
        case .blue: ["blue", "#0000f2"]
        case .violet: ["violet", "#6d28d9"]
        case .pink: ["pink", "#b0124f"]
        case .red: ["red", "#c40d0d"]
        case .orange: ["orange", "#a33f00"]
        case .yellow: ["yellow", "#f2f200", "#9e7400"]
        case .green: ["green", "#00f279", "#007a3d"]
        case .cyan: ["cyan", "#00f2f2", "#00696b"]
        }
    }

    /// Snaps any swatch id, `#RRGGBB` hex, or `hsl(...)` string to the nearest Portal swatch.
    static func snapped(from raw: String?) -> PortalAgentSwatch {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !trimmed.isEmpty
        else { return .blue }
        if let exact = Self.allCases.first(where: { $0.hexMatch.contains(trimmed) }) {
            return exact
        }
        if let hue = parseHue(trimmed) {
            return nearest(toHue: hue)
        }
        return .blue
    }

    /// Deterministic swatch for a profile name (matching Canary's `default` -> blue, otherwise 31x char hash hue).
    static func forProfile(_ profileName: String) -> PortalAgentSwatch {
        let normalized = profileName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if normalized.isEmpty || normalized == "default" || normalized == "hermes" {
            return .blue
        }
        var hash: UInt32 = 0
        for codeUnit in normalized.utf16 {
            hash = hash &* 31 &+ UInt32(codeUnit)
        }
        return nearest(toHue: Double(hash % 360))
    }

    private static func nearest(toHue hue: Double) -> PortalAgentSwatch {
        let normalized = (hue.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
        return allCases.min { a, b in
            circularDistance(a.hueDegrees, normalized) < circularDistance(b.hueDegrees, normalized)
        } ?? .blue
    }

    private static func circularDistance(_ a: Double, _ b: Double) -> Double {
        let diff = abs(a - b)
        return min(diff, 360 - diff)
    }

    private static func parseHue(_ value: String) -> Double? {
        if value.hasPrefix("#") {
            let digits = String(value.dropFirst())
            let full: String
            if digits.count == 3 {
                full = digits.map { "\($0)\($0)" }.joined()
            } else if digits.count == 6 {
                full = digits
            } else {
                return nil
            }
            guard let rgb = UInt32(full, radix: 16) else { return nil }
            let r = Double((rgb >> 16) & 0xFF) / 255
            let g = Double((rgb >> 8) & 0xFF) / 255
            let b = Double(rgb & 0xFF) / 255
            let maxC = max(r, g, b)
            let delta = maxC - min(r, g, b)
            guard delta > 0 else { return nil }
            let rawHue: Double
            if maxC == r {
                rawHue = ((g - b) / delta).truncatingRemainder(dividingBy: 6)
            } else if maxC == g {
                rawHue = ((b - r) / delta) + 2
            } else {
                rawHue = ((r - g) / delta) + 4
            }
            return (rawHue * 60 + 360).truncatingRemainder(dividingBy: 360)
        }
        if value.hasPrefix("hsl") {
            guard let open = value.firstIndex(of: "(") else { return nil }
            let afterOpen = value[value.index(after: open)...]
            let token = afterOpen.prefix { $0.isNumber || $0 == "." || $0 == "-" }
            return Double(token)
        }
        return nil
    }
}

/// Resolved orb descriptor for an agent profile, matching Canary Desktop's `portal-agent-avatar`.
nonisolated struct PortalOrbSpec: Sendable, Hashable {
    let index: Int
    let inverted: Bool
    let swatch: PortalAgentSwatch

    /// Resolves an agent's orb tile and swatch from `BotProfile` metadata (`uiMeta["hermes-bots"]`) or deterministic hash.
    static func resolve(profileName: String, uiMeta: JSONValue? = nil, rosterColor: String? = nil) -> PortalOrbSpec {
        let botsMeta = uiMeta?["hermes-bots"]
        let shape = botsMeta?["shape"].stringValue
        let metaColor = botsMeta?["color"].stringValue

        let parsedShape = parseOrbShape(shape)
        let index = parsedShape?.index ?? defaultOrbIndex(for: profileName)
        let inverted = parsedShape?.inverted ?? false

        let swatch: PortalAgentSwatch
        if let explicit = metaColor ?? rosterColor, !explicit.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            swatch = .snapped(from: explicit)
        } else {
            swatch = .forProfile(profileName)
        }
        return PortalOrbSpec(index: index, inverted: inverted, swatch: swatch)
    }

    static func resolve(bot: BotProfile, rosterColor: String? = nil) -> PortalOrbSpec {
        resolve(profileName: bot.name, uiMeta: bot.uiMeta, rosterColor: rosterColor)
    }

    /// Canary FNV-1a orb hash: `"default"` / `"hermes"` always map to tile 30; others hash into `0..<256`.
    static func defaultOrbIndex(for profileName: String) -> Int {
        let normalized = profileName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if normalized.isEmpty || normalized == "default" || normalized == "hermes" {
            return 30
        }
        var hash: UInt32 = 2_166_136_261
        for unit in normalized.utf16 {
            hash ^= UInt32(unit)
            hash = hash &* 16_777_619
        }
        return Int(hash % 256)
    }

    private static func parseOrbShape(_ shape: String?) -> (index: Int, inverted: Bool)? {
        guard let raw = shape?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              raw.hasPrefix("orb:")
        else { return nil }
        let parts = raw.split(separator: ":")
        guard parts.count >= 2, let value = Int(parts[1]), (0..<256).contains(value) else { return nil }
        let inverted = parts.count >= 3 && parts[2] == "inv"
        return (value, inverted)
    }
}

// MARK: - Sprite Sheet Tile Cache

/// Crops and caches individual 64x64 orb tiles from `PortalAgentSheet` (16x16 grid, 256 tiles).
@MainActor
private enum PortalAgentSheetCache {
    private static let gridSize = 16
    private static var tiles: [Int: UIImage] = [:]
    private static var sheetCGImage: CGImage? = UIImage(named: "PortalAgentSheet")?.cgImage

    static func tile(at index: Int) -> UIImage? {
        let clamped = ((index % 256) + 256) % 256
        if let cached = tiles[clamped] { return cached }
        guard let cgImage = sheetCGImage else { return nil }
        let tileW = cgImage.width / gridSize
        let tileH = cgImage.height / gridSize
        let row = clamped / gridSize
        let col = clamped % gridSize
        let rect = CGRect(x: col * tileW, y: row * tileH, width: tileW, height: tileH)
        guard let cropped = cgImage.cropping(to: rect) else { return nil }
        let image = UIImage(cgImage: cropped)
        tiles[clamped] = image
        return image
    }
}

// MARK: - Portal Agent Orb Avatar

/// Canary-style halftone orb avatar for an agent. Displays an uploaded photo if present,
/// otherwise renders the agent's cyanotype-tinted Portal orb tile from the 256-orb sprite sheet.
struct PortalAgentOrbAvatar: View {
    let spec: PortalOrbSpec
    var uploadedImage: UIImage?
    var size: CGFloat = 34
    var isWorking: Bool = false

    init(spec: PortalOrbSpec, uploadedImage: UIImage? = nil, size: CGFloat = 34, isWorking: Bool = false) {
        self.spec = spec
        self.uploadedImage = uploadedImage
        self.size = size
        self.isWorking = isWorking
    }

    init(profileName: String, uiMeta: JSONValue? = nil, rosterColor: String? = nil, uploadedImage: UIImage? = nil, size: CGFloat = 34, isWorking: Bool = false) {
        self.spec = PortalOrbSpec.resolve(profileName: profileName, uiMeta: uiMeta, rosterColor: rosterColor)
        self.uploadedImage = uploadedImage
        self.size = size
        self.isWorking = isWorking
    }

    var body: some View {
        face
            .frame(width: size, height: size)
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(.hermesHairline, lineWidth: 1))
            .overlay(alignment: .bottomTrailing) {
                if isWorking {
                    Circle()
                        .fill(.hermesOK)
                        .frame(width: max(8, size * 0.28), height: max(8, size * 0.28))
                        .overlay(Circle().strokeBorder(.hermesBackground, lineWidth: 1.5))
                        .offset(x: 1, y: 1)
                }
            }
            .accessibilityHidden(true)
    }

    @ViewBuilder private var face: some View {
        if let uploadedImage {
            Image(uiImage: uploadedImage)
                .resizable()
                .scaledToFill()
        } else if let tile = PortalAgentSheetCache.tile(at: spec.index) {
            ZStack {
                Image(uiImage: tile)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .modifier(OptionalColorInvert(active: spec.inverted))
                // Cyanotype duotone: black shadows absorb the swatch hue while bright halftone highlights stay crisp white.
                spec.swatch.color
                    .blendMode(.screen)
            }
            .compositingGroup()
        } else {
            Circle()
                .fill(spec.swatch.color.gradient)
        }
    }
}

private struct OptionalColorInvert: ViewModifier {
    let active: Bool

    func body(content: Content) -> some View {
        if active {
            content.colorInvert()
        } else {
            content
        }
    }
}

// MARK: - Portal Wordmark Header

/// Canary's signature `"Hermes"` Oswald wordmark paired with `"// NOUS RESEARCH"` mono micro-tag.
struct PortalWordmarkHeader: View {
    var subtitle: String = "// NOUS RESEARCH"
    var compact: Bool = false
    var alignment: HorizontalAlignment = .leading

    var body: some View {
        VStack(alignment: alignment, spacing: 2) {
            Text("Hermes")
                .font(compact ? .hermesTitle : .hermesDisplayXL)
                .tracking(-0.6)
                .foregroundStyle(.hermesInk)
            Text(subtitle)
                .font(.hermesMonoMicro)
                .tracking(1.1)
                .foregroundStyle(.hermesInkTertiary)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Portal Status Chip

/// Uppercase monospace status chip (`ONLINE`, `OFFLINE`, `RUNNING`, `NEEDS PAIRING`),
/// matching Canary's square-edged (`Radius.xs`) semantic pills.
struct PortalStatusChip: View {
    enum Tone {
        case online, offline, busy, warn, neutral, accent

        var ink: Color {
            switch self {
            case .online: .hermesOK
            case .offline: .hermesError
            case .busy: .hermesAccent
            case .warn: .hermesWarn
            case .neutral: .hermesInkSecondary
            case .accent: .hermesAccent
            }
        }

        var fill: Color {
            switch self {
            case .online: .hermesOKSoft
            case .offline: .hermesErrorSoft
            case .busy: .hermesAccentSoft
            case .warn: .hermesWarnSoft
            case .neutral: .hermesSurfaceSunken
            case .accent: .hermesAccentSoft
            }
        }
    }

    let text: String
    let tone: Tone
    var showsDot: Bool = false

    var body: some View {
        HStack(spacing: 5) {
            if showsDot {
                Circle()
                    .fill(tone.ink)
                    .frame(width: 6, height: 6)
            }
            Text(text)
                .textCase(.uppercase)
                .tracking(0.8)
        }
        .font(.hermesMonoMicro)
        .foregroundStyle(tone.ink)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(tone.fill, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
        .fixedSize()
    }
}

// MARK: - Portal Spectrum Edge (Composer Signature)

/// Canary's 2pt chromatic composer edge (`#0000F2` -> `#AA1515` @ 84% -> `#DDD61C`).
/// Full opacity when focused, 0.4 at rest.
struct PortalSpectrumEdge: View {
    var isFocused: Bool

    var body: some View {
        LinearGradient(
            stops: [
                .init(color: .hermesAccentFill, location: 0),
                .init(color: .portalSpectrumRed, location: 0.84),
                .init(color: .portalSpectrumYellow, location: 1.0),
            ],
            startPoint: .leading,
            endPoint: .trailing
        )
        .frame(height: 2)
        .opacity(isFocused ? 1.0 : 0.42)
        .animation(.easeOut(duration: 0.2), value: isFocused)
        .accessibilityHidden(true)
    }
}

// MARK: - Portal Artwork Veils & Banners

/// Subtle Canary artwork banner for section heads (`PortalHeroTide` on Agents, `PortalHeroVeil` on System).
struct PortalHeroBanner: View {
    enum Artwork: String {
        case tide = "PortalHeroTide"
        case veil = "PortalHeroVeil"
    }

    let artwork: Artwork
    var height: CGFloat = 96
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Image(artwork.rawValue)
            .resizable()
            .scaledToFill()
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .clipped()
            .opacity(colorScheme == .dark ? 0.34 : 0.16)
            .blendMode(colorScheme == .dark ? .screen : .multiply)
            .mask(
                LinearGradient(
                    colors: [.black, .black.opacity(0.6), .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Atmospheric Portal wing backdrop for empty chat canvases, detail placeholders, and pairing.
struct PortalBackdropView: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { proxy in
            let inkColor = colorScheme == .dark
                ? Color(red: 0.24, green: 0.30, blue: 1.0)
                : Color.hermesAccent
            inkColor
                .mask {
                    Image("PortalBackdropWing")
                        .resizable()
                        .scaledToFit()
                        .frame(width: min(proxy.size.width * 1.08, 760))
                        .colorInvert()
                        .luminanceToAlpha()
                        .frame(width: proxy.size.width, height: proxy.size.height, alignment: .center)
                }
                .opacity(colorScheme == .dark ? 0.26 : 0.14)
                .mask(
                    RadialGradient(
                        colors: [.black, .black.opacity(0.65), .clear],
                        center: .center,
                        startRadius: 20,
                        endRadius: max(proxy.size.width, proxy.size.height) * 0.62
                    )
                )
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

#Preview("Portal Components") {
    ScrollView {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            PortalWordmarkHeader()
            HStack(spacing: Spacing.md) {
                PortalAgentOrbAvatar(profileName: "default", size: 42, isWorking: true)
                PortalAgentOrbAvatar(profileName: "finance", size: 42)
                PortalAgentOrbAvatar(profileName: "receipts", size: 42)
                PortalAgentOrbAvatar(profileName: "research", size: 42)
            }
            HStack(spacing: Spacing.sm) {
                PortalStatusChip(text: "Online", tone: .online, showsDot: true)
                PortalStatusChip(text: "Offline", tone: .offline, showsDot: true)
                PortalStatusChip(text: "Running", tone: .busy)
                PortalStatusChip(text: "Needs pairing", tone: .warn)
            }
            PortalSpectrumEdge(isFocused: true)
            PortalSpectrumEdge(isFocused: false)
        }
        .padding(Layout.screenMargin)
    }
    .background(.hermesBackground)
}
