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
        let uploaded: UIImage? = {
            guard let data = store.avatar(for: bot.name).value, !data.isEmpty else { return nil }
            return UIImage(data: data)
        }()
        let rosterColor = store.rosterEntry(for: bot.name)?.botColor

        PortalAgentOrbAvatar(
            profileName: bot.name,
            uiMeta: bot.uiMeta,
            rosterColor: rosterColor,
            uploadedImage: uploaded,
            size: size,
            isWorking: isWorking
        )
        .task(id: store.rosterEntry(for: bot.name)?.hasAvatar) { await store.loadAvatarIfNeeded(of: bot.name) }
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
