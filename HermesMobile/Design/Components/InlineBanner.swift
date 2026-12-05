import SwiftUI

/// A notice that sits in the flow of a screen: a status, a warning, a failed action.
///
///     InlineBanner(.warning, "Telegram is reconnecting")
///     InlineBanner(.error, "Couldn't pause the job", message: error.localizedDescription,
///                  actionTitle: "Retry") { retry() }
struct InlineBanner: View {
    nonisolated enum Kind: Sendable, CaseIterable, Hashable {
        case info, success, warning, error

        var symbol: String {
            switch self {
            case .info: "info.circle.fill"
            case .success: "checkmark.circle.fill"
            case .warning: "exclamationmark.triangle.fill"
            case .error: "xmark.octagon.fill"
            }
        }

        var tint: Color {
            switch self {
            case .info: .hermesAccent
            case .success: .hermesOK
            case .warning: .hermesWarn
            case .error: .hermesError
            }
        }

        var background: Color {
            switch self {
            case .info: .hermesAccentSoft
            case .success: .hermesOKSoft
            case .warning: .hermesWarnSoft
            case .error: .hermesErrorSoft
            }
        }

        /// Prefix VoiceOver reads so the severity isn't carried by color alone.
        var spokenPrefix: String {
            switch self {
            case .info: "Note"
            case .success: "Done"
            case .warning: "Warning"
            case .error: "Error"
            }
        }
    }

    let kind: Kind
    let title: String
    var message: String?
    var actionTitle: String?
    var action: (() -> Void)?

    init(_ kind: Kind, _ title: String, message: String? = nil, actionTitle: String? = nil, action: (() -> Void)? = nil) {
        self.kind = kind
        self.title = title
        self.message = message
        self.actionTitle = actionTitle
        self.action = action
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.md) {
            Image(systemName: kind.symbol)
                .foregroundStyle(kind.tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(title)
                    .font(.hermesSubheadline.weight(.semibold))
                    .foregroundStyle(.hermesInk)
                if let message {
                    Text(message)
                        .font(.hermesFootnote)
                        .foregroundStyle(.hermesInkSecondary)
                }
                if let actionTitle, let action {
                    Button(actionTitle, action: action)
                        .font(.hermesFootnote.weight(.semibold))
                        .foregroundStyle(kind.tint)
                        .padding(.top, Spacing.xxs)
                        .frame(minHeight: 28, alignment: .leading)
                        .contentShape(Rectangle())
                }
            }
            Spacer(minLength: 0)
        }
        .font(.hermesSubheadline)
        .padding(Spacing.md)
        .background(kind.background, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(kind.spokenPrefix): \(title)\(message.map { ". \($0)" } ?? "")")
    }
}

#Preview("InlineBanner") {
    ScrollView {
        VStack(spacing: Spacing.md) {
            InlineBanner(.info, "Hermes 0.23.5 is available", message: "You’re on 0.23.1.")
            InlineBanner(.success, "Job resumed")
            InlineBanner(.warning, "Telegram is reconnecting", message: "Messages sent now may be delayed.")
            InlineBanner(.error, "Couldn’t pause the job", message: "The Mac didn’t answer.", actionTitle: "Retry") {}
        }
        .padding(Layout.screenMargin)
    }
    .background(.hermesBackground)
}
