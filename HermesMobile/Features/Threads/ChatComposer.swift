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
    var isFocused: FocusState<Bool>.Binding
    let placeholder: String
    /// A reply is being written; the button stops it instead of sending.
    let isStreaming: Bool
    /// False while the Mac is unreachable. Typing still works.
    let canSend: Bool
    let send: () -> Void
    let stop: () -> Void

    @ScaledMetric(relativeTo: .body) private var scaledButtonDiameter: CGFloat = 34

    /// Grows with the text, but not so far that it crowds the field at the largest sizes.
    private var buttonDiameter: CGFloat { min(scaledButtonDiameter, Layout.minTapTarget + Spacing.md) }

    private var fieldShape: RoundedRectangle {
        // A capsule at one line that keeps its corners as the field grows.
        RoundedRectangle(cornerRadius: Layout.minTapTarget / 2, style: .continuous)
    }

    private var hasText: Bool { text.threadsTrimmed != nil }
    private var hasSomethingToSend: Bool { (hasText || !attachments.isEmpty) && preparing == 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            if !attachments.isEmpty || preparing > 0 {
                ChatAttachmentTray(attachments: attachments, preparing: preparing, remove: removeAttachment)
            }
            row
        }
    }

    private var row: some View {
        HStack(alignment: .bottom, spacing: Spacing.sm) {
            if let attach {
                ChatAttachButton(actions: attach, diameter: buttonDiameter)
            }
            TextField(placeholder, text: $text, axis: .vertical)
                .lineLimit(1...6)
                .font(.hermesBody)
                .foregroundStyle(.hermesInk)
                .focused(isFocused)
                .padding(.horizontal, Spacing.lg)
                .padding(.vertical, Spacing.sm + Spacing.xxs)
                .frame(minHeight: Layout.minTapTarget)
                .background(.hermesSurface, in: fieldShape)
                .overlay(fieldShape.strokeBorder(.hermesHairline))
                .contentShape(fieldShape)
                .onTapGesture { isFocused.wrappedValue = true }

            if isStreaming {
                button(symbol: "stop.fill", label: "Stop", fill: .hermesInk, ink: .hermesBackground, action: stop)
            } else {
                button(symbol: "arrow.up", label: "Send", fill: .hermesAccentFill, ink: .hermesOnAccent, action: send)
                    .disabled(!canSend || !hasSomethingToSend)
                    .opacity(canSend && hasSomethingToSend ? 1 : 0.4)
            }
        }
    }

    private func button(symbol: String, label: String, fill: Color, ink: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.hermesSubheadline.weight(.bold))
                .foregroundStyle(ink)
                .frame(width: buttonDiameter, height: buttonDiameter)
                .background(fill, in: Circle())
                .frame(minWidth: Layout.minTapTarget, minHeight: Layout.minTapTarget)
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
