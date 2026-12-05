import HermesKit
import SwiftUI
import UIKit

/// A bot's face: its picture when Hermes has one (`profiles.get_asset`), else
/// its initials on its own colour. The colour is the one Hermes Desktop paints
/// the bot with when it has one, else one of the app's palette, picked from the
/// name so it stays the same everywhere.
struct BotAvatar: View {
    let bot: BotProfile
    var size: CGFloat = 40
    /// Shows a small marker while the bot is busy on something.
    var isWorking = false

    @Environment(AppModel.self) private var app
    @Environment(BotsStore.self) private var store

    var body: some View {
        face
            .frame(width: size, height: size)
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(.hermesHairline))
            .overlay(alignment: .bottomTrailing) {
                if isWorking {
                    Circle()
                        .fill(.hermesAccentFill)
                        .frame(width: size * 0.3, height: size * 0.3)
                        .overlay(Circle().strokeBorder(.hermesBackground, lineWidth: 2))
                        .offset(x: 2, y: 2)
                }
            }
            .task(id: store.rosterEntry(for: bot.name)?.hasAvatar) { await store.loadAvatarIfNeeded(of: bot.name) }
            .accessibilityHidden(true)
    }

    @ViewBuilder private var face: some View {
        if let data = store.avatar(for: bot.name).value, !data.isEmpty, let image = UIImage(data: data) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
        } else if let hex = store.rosterEntry(for: bot.name)?.botColor, let color = BotAvatarPalette.color(hex: hex) {
            initials.foregroundStyle(.white).background(color)
        } else {
            let color = BotAvatarPalette.color(for: bot.name)
            initials.foregroundStyle(color).background(color.opacity(0.16)).background(.hermesSurface)
        }
    }

    private var initials: some View {
        Text(BotAvatarPalette.initials(of: BotWording.name(bot, agentName: app.agentName)))
            .font(.system(size: size * 0.4, weight: .semibold, design: .rounded))
            .minimumScaleFactor(0.5)
            .lineLimit(1)
            .frame(width: size, height: size)
    }
}

/// The colours and letters of a bot's generated face.
enum BotAvatarPalette {
    static let colors: [Color] = [.hermesAccent, .hermesTeal, .hermesViolet, .hermesSky, .hermesOK, .hermesWarn]

    /// One or two letters: the first of each of the first two words.
    static func initials(of name: String) -> String {
        let words = name.split { $0 == " " || $0 == "-" || $0 == "_" }.filter { !$0.isEmpty }
        let letters = words.prefix(2).compactMap(\.first).map { String($0).uppercased() }
        return letters.isEmpty ? "?" : letters.joined()
    }

    /// The same colour for the same name, on every launch.
    static func color(for name: String) -> Color {
        // djb2: Swift's own hash changes from launch to launch.
        var hash: UInt64 = 5381
        for byte in name.utf8 { hash = (hash &* 33) &+ UInt64(byte) }
        return colors[Int(hash % UInt64(colors.count))]
    }

    /// `#RRGGBB` (or `RRGGBB`) as a colour; nil for anything else.
    static func color(hex: String) -> Color? {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        return Color(
            red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }
}
