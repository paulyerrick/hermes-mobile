import HermesKit
import SwiftUI

/// The message field, the plus button for photos and files, the attachments
/// waiting to go, and Send (or Stop while a reply streams).
struct ChatComposer: View {
    @Binding var text: String
    /// Pictures and files that go with the next message.
    var attachments: [OutgoingAttachment] = []
    /// Attachments still being read.
    var preparing = 0
    var removeAttachment: (OutgoingAttachment.ID) -> Void = { _ in }
    /// Nil hides the plus button.
    var attach: ChatAttachActions?
    /// The model the thread runs on, shown in the footer. Nil hides it.
    var modelLabel: String? = nil
    /// Opens the model menu. Nil shows the model without a way to change it.
    var pickModel: (() -> Void)? = nil
    /// The `/` menu for what is typed.
    var suggestions: [SlashSuggestion] = []
    var pickSuggestion: (SlashSuggestion) -> Void = { _ in }
    var isFocused: FocusState<Bool>.Binding
    let placeholder: String
    /// A reply is being written; the button stops it instead of sending.
    let isStreaming: Bool
    /// False while the Mac is unreachable. Typing still works.
    let canSend: Bool
    let send: () -> Void
    let stop: () -> Void

    @ScaledMetric(relativeTo: .body) private var scaledButtonDiameter: CGFloat = 32

    /// Grows with the text, but not so far that it crowds the field at the largest sizes.
    private var buttonDiameter: CGFloat { min(scaledButtonDiameter, Layout.minTapTarget) }

    private var cardShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
    }

    private var hasText: Bool { text.threadsTrimmed != nil }
    private var hasSomethingToSend: Bool { (hasText || !attachments.isEmpty) && preparing == 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            if !suggestions.isEmpty {
                ChatSlashMenu(suggestions: suggestions, pick: pickSuggestion)
            }
            if !attachments.isEmpty || preparing > 0 {
                ChatAttachmentTray(attachments: attachments, preparing: preparing, remove: removeAttachment)
            }
            card
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            TextField(placeholder, text: $text, axis: .vertical)
                .lineLimit(1...6)
                .font(.hermesBody)
                .foregroundStyle(.hermesInk)
                .focused(isFocused)
                .padding(.horizontal, Spacing.md)
                .padding(.top, Spacing.sm + 3)
                .padding(.bottom, Spacing.xs + 2)
                .frame(minHeight: 40, alignment: .topLeading)
                .contentShape(Rectangle())
                .onTapGesture { isFocused.wrappedValue = true }

            HStack(spacing: Spacing.sm) {
                if let attach {
                    ChatAttachButton(actions: attach, diameter: buttonDiameter)
                }
                if let modelLabel = modelLabel?.nonEmptyTrimmed {
                    modelButton(modelLabel)
                }
                Spacer(minLength: 0)

                if isStreaming {
                    actionButton(symbol: "stop.fill", label: "Stop", fill: .hermesErrorFill, ink: .hermesOnAccent, action: stop)
                } else {
                    actionButton(symbol: "arrow.up", label: "Send", fill: .hermesAccentFill, ink: .hermesOnAccent, action: send)
                        .disabled(!canSend || !hasSomethingToSend)
                        .opacity(canSend && hasSomethingToSend ? 1 : 0.35)
                }
            }
            .padding(.horizontal, Spacing.sm)
            .padding(.bottom, Spacing.xs + 2)

            PortalSpectrumEdge(isFocused: isFocused.wrappedValue)
        }
        .background(.portalComposerFill, in: cardShape)
        .clipShape(cardShape)
        .overlay(cardShape.strokeBorder(.hermesHairline, lineWidth: 1))
    }

    /// The model, as a quiet chip that opens the model menu.
    @ViewBuilder private func modelButton(_ label: String) -> some View {
        let chip = HStack(spacing: 3) {
            Image(systemName: "cpu")
                .imageScale(.small)
            Text(label.shortModelName)
                .lineLimit(1)
                .truncationMode(.middle)
            if pickModel != nil {
                Image(systemName: "chevron.up.chevron.down")
                    .imageScale(.small)
            }
        }
        .font(.hermesMonoMicro)
        .tracking(0.4)
        .foregroundStyle(pickModel == nil ? Color.hermesInkTertiary : Color.hermesInkSecondary)
        .padding(.horizontal, Spacing.sm)
        .frame(minHeight: 28)
        .background(.hermesSurface.opacity(pickModel == nil ? 0 : 1), in: Capsule())
        .overlay(Capsule().strokeBorder(.hermesHairline, lineWidth: pickModel == nil ? 0 : 1))

        if let pickModel {
            Button(action: pickModel) {
                chip
                    .frame(minHeight: 38)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Model: \(label)")
            .accessibilityHint("Switches the model this thread runs on")
        } else {
            chip
                .accessibilityLabel("Model: \(label)")
        }
    }

    private func actionButton(symbol: String, label: String, fill: Color, ink: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.hermesSubheadline.weight(.bold))
                .foregroundStyle(ink)
                .frame(width: buttonDiameter, height: buttonDiameter)
                .background(fill, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                .frame(minWidth: 40, minHeight: 38)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// The `/` menu: commands and skills that match what is typed, above the field.
struct ChatSlashMenu: View {
    let suggestions: [SlashSuggestion]
    let pick: (SlashSuggestion) -> Void

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Radius.md, style: .continuous) }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(suggestions) { suggestion in
                    Button {
                        pick(suggestion)
                    } label: {
                        row(suggestion)
                    }
                    .buttonStyle(.plain)
                    if suggestion.id != suggestions.last?.id {
                        Divider().overlay(Color.hermesHairline)
                    }
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: 196)
        .fixedSize(horizontal: false, vertical: true)
        .background(.portalComposerFill, in: shape)
        .clipShape(shape)
        .overlay(shape.strokeBorder(.hermesHairline, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Commands")
    }

    private func row(_ suggestion: SlashSuggestion) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
            Text(suggestion.display)
                .font(.hermesMonoSmall.weight(.semibold))
                .foregroundStyle(suggestion.isSkill ? Color.hermesAccentStrong : Color.hermesInk)
                .lineLimit(1)
                .layoutPriority(1)
            if !suggestion.meta.isEmpty {
                Text(suggestion.meta)
                    .font(.hermesCaption)
                    .foregroundStyle(.hermesInkTertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Spacing.md)
        .frame(minHeight: Layout.minTapTarget)
        .contentShape(Rectangle())
    }
}

private extension String {
    var nonEmptyTrimmed: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// Unsent text and attachments per thread, so leaving a thread and coming back does not lose them.
enum ChatDrafts {
    private static var drafts: [UUID: String] = [:]
    private static var attachments: [UUID: [OutgoingAttachment]] = [:]

    static func save(_ text: String, for chat: UUID) {
        drafts[chat] = text.threadsTrimmed == nil ? nil : text
    }

    static func draft(for chat: UUID) -> String? {
        drafts[chat]
    }

    static func save(_ items: [OutgoingAttachment], for chat: UUID) {
        attachments[chat] = items.isEmpty ? nil : items
    }

    static func attachments(for chat: UUID) -> [OutgoingAttachment] {
        attachments[chat] ?? []
    }
}

#Preview("ChatComposer") {
    @Previewable @State var empty = ""
    @Previewable @State var long = "A longer message that wraps onto a second line so the field has grown past one row of text."
    @Previewable @FocusState var focus: Bool
    return VStack(spacing: Spacing.lg) {
        ChatComposer(text: $empty, isFocused: $focus, placeholder: "Message Hermes", isStreaming: false, canSend: true, send: {}, stop: {})
        ChatComposer(text: $long, isFocused: $focus, placeholder: "Message Hermes", isStreaming: false, canSend: true, send: {}, stop: {})
        ChatComposer(text: $long, isFocused: $focus, placeholder: "Message Hermes", isStreaming: true, canSend: true, send: {}, stop: {})
        ChatComposer(text: $long, isFocused: $focus, placeholder: "Message Hermes", isStreaming: false, canSend: false, send: {}, stop: {})
        ChatComposer(
            text: $empty,
            attachments: [OutgoingAttachment(kind: .file, name: "Quarterly report.pdf", mimeType: "application/pdf", data: Data([1]))],
            preparing: 1, attach: ChatAttachActions(pickPhotos: {}, takePhoto: {}, pickFiles: {}),
            isFocused: $focus, placeholder: "Message Hermes", isStreaming: false, canSend: true, send: {}, stop: {})
    }
    .padding(Layout.screenMargin)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(.hermesBackground)
}
