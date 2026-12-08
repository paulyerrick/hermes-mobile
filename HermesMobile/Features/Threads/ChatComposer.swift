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
    /// Quiet mono readout inside the composer footer (e.g. agent or model name).
    var contextLabel: String? = nil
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
                if let contextLabel, !contextLabel.isEmpty {
                    Text(contextLabel)
                        .font(.hermesMonoMicro)
                        .textCase(.uppercase)
                        .tracking(0.6)
                        .foregroundStyle(.hermesInkTertiary)
                        .lineLimit(1)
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
