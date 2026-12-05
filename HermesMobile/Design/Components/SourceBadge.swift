import SwiftUI

/// Where a thread came from, as Hermes records it in a session's `source` field.
nonisolated enum ThreadSource: Hashable, Sendable {
    case telegram
    /// `gui`: the Hermes desktop app.
    case desktop
    /// `tui`: the terminal UI.
    case terminal
    /// `local`: a local CLI session.
    case local
    case cron
    case webhook
    case oneshot
    /// `sendblue`: iMessage / SMS through SendBlue.
    case sendblue
    case discord
    case slack
    case whatsapp
    case email
    case sms
    /// A source this app has no special treatment for; carries the raw value.
    case unknown(String)

    init(_ raw: String?) {
        let value = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch value {
        case "telegram": self = .telegram
        case "gui", "desktop": self = .desktop
        case "tui": self = .terminal
        case "local", "cli": self = .local
        case "cron": self = .cron
        case "webhook": self = .webhook
        case "oneshot": self = .oneshot
        case "sendblue", "bluebubbles", "photon", "imessage": self = .sendblue
        case "discord": self = .discord
        case "slack": self = .slack
        case "whatsapp", "whatsapp_cloud": self = .whatsapp
        case "email": self = .email
        case "sms": self = .sms
        default: self = .unknown(value)
        }
    }

    var title: String {
        switch self {
        case .telegram: "Telegram"
        case .desktop: "Desktop"
        case .terminal: "Terminal"
        case .local: "Local"
        case .cron: "Scheduled"
        case .webhook: "Webhook"
        case .oneshot: "One-shot"
        case .sendblue: "iMessage"
        case .discord: "Discord"
        case .slack: "Slack"
        case .whatsapp: "WhatsApp"
        case .email: "Email"
        case .sms: "SMS"
        case .unknown(let raw):
            raw.isEmpty ? "Unknown" : raw.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    var symbol: String {
        switch self {
        case .telegram: "paperplane.fill"
        case .desktop: "macwindow"
        case .terminal: "terminal"
        case .local: "laptopcomputer"
        case .cron: "clock.arrow.circlepath"
        case .webhook: "arrow.down.left.circle"
        case .oneshot: "bolt.fill"
        case .sendblue: "message.fill"
        case .discord: "gamecontroller.fill"
        case .slack: "number"
        case .whatsapp: "phone.bubble.fill"
        case .email: "envelope.fill"
        case .sms: "text.bubble.fill"
        case .unknown: "bubble.left"
        }
    }

    var tint: Color {
        switch self {
        case .telegram: .hermesSky
        case .desktop: .hermesAccent
        case .terminal, .local: .hermesInkSecondary
        case .cron: .hermesTeal
        case .webhook: .hermesViolet
        case .oneshot: .hermesWarn
        case .sendblue, .whatsapp, .sms: .hermesOK
        case .discord: .hermesViolet
        case .slack: .hermesTeal
        case .email: .hermesSky
        case .unknown: .hermesInkTertiary
        }
    }
}

/// A thread-origin chip: the source's symbol and name in its tint.
///
///     SourceBadge("telegram")                    // from the API's raw `source`
///     SourceBadge(.cron, style: .iconOnly)       // just the glyph, for dense rows
struct SourceBadge: View {
    enum Style {
        /// Symbol and name in a soft capsule.
        case full
        /// Symbol only, no capsule. VoiceOver still reads the name.
        case iconOnly
    }

    let source: ThreadSource
    var style: Style = .full

    init(_ source: ThreadSource, style: Style = .full) {
        self.source = source
        self.style = style
    }

    init(_ rawSource: String?, style: Style = .full) {
        self.init(ThreadSource(rawSource), style: style)
    }

    var body: some View {
        Group {
            switch style {
            case .full:
                Label {
                    Text(source.title)
                } icon: {
                    Image(systemName: source.symbol)
                }
                .labelStyle(BadgeLabelStyle())
                .font(.hermesLabel)
                .foregroundStyle(source.tint)
                .padding(.horizontal, Spacing.sm)
                .padding(.vertical, Spacing.xs)
                .background(source.tint.opacity(0.12), in: Capsule())
            case .iconOnly:
                Image(systemName: source.symbol)
                    .font(.hermesFootnote.weight(.semibold))
                    .foregroundStyle(source.tint)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("From \(source.title)")
    }

    private struct BadgeLabelStyle: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: Spacing.xs) {
                configuration.icon.imageScale(.small)
                configuration.title.lineLimit(1)
            }
        }
    }
}

#Preview("SourceBadge") {
    let sources = ["telegram", "gui", "tui", "local", "cron", "webhook", "oneshot", "sendblue", "discord", "api_server", nil]
    return ScrollView {
        VStack(alignment: .leading, spacing: Spacing.md) {
            ForEach(sources, id: \.self) { raw in
                HStack(spacing: Spacing.lg) {
                    SourceBadge(raw, style: .iconOnly).frame(width: 24)
                    SourceBadge(raw)
                }
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    .background(.hermesBackground)
}
