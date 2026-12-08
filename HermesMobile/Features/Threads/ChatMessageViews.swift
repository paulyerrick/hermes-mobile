import HermesKit
import SwiftUI
import UIKit

/// What a transcript row can ask the chat screen to do.
struct ChatRowActions {
    /// Expands or collapses the thing with this id (a long message, a step, a group of steps).
    var toggle: (String) -> Void
    /// Opens a sheet where part of a message can be selected.
    var selectText: (String) -> Void
}

/// Draws one transcript row. Equatable, so a reply streaming into the last row
/// does not redraw the rows above it.
struct ChatRowView: View, Equatable {
    let row: ChatRow
    /// The expanded ids that belong to this row.
    let expanded: Set<String>
    let actions: ChatRowActions

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.row == rhs.row && lhs.expanded == rhs.expanded
    }

    var body: some View {
        switch row {
        case .timestamp(_, let date):
            Text(ThreadsFormat.transcriptStamp(date))
                .font(.hermesCaption)
                .foregroundStyle(.hermesInkTertiary)
                .frame(maxWidth: .infinity)
                .accessibilityAddTraits(.isHeader)

        case .user(let item):
            if let message = item.userMessage {
                ChatUserBubble(message: message, isExpanded: expanded.contains(item.id)) { actions.toggle(item.id) }
            }

        case .assistant(let item):
            if let message = item.assistantMessage {
                ChatAssistantMessage(text: message.text, selectText: actions.selectText)
            }

        case .activity(let activity):
            ChatActivityView(activity: activity, expanded: expanded, toggle: actions.toggle)

        case .notice(let item):
            if let notice = item.notice {
                ChatNoticeView(notice: notice)
            }
        }
    }
}

// MARK: - The owner's message

/// A compact bubble on the trailing side. Long messages (a pasted document, a
/// schedule's prompt) fold to a few lines.
struct ChatUserBubble: View {
    let message: UserMessage
    let isExpanded: Bool
    let toggle: () -> Void

    private static let foldedLines = 10
    /// A bubble stays a bubble in a wide column: past this it would read as a banner.
    private static let maxWidth: CGFloat = 400

    private var isLong: Bool {
        message.text.count > 600 || message.text.count(where: \.isNewline) >= Self.foldedLines
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Radius.sm, style: .continuous) }

    var body: some View {
        VStack(alignment: .trailing, spacing: Spacing.xs) {
            if !message.attachments.isEmpty {
                ChatSentAttachments(attachments: message.attachments)
                    .opacity(message.delivery == .sent ? 1 : 0.6)
            }
            if !message.text.isEmpty { textBubble }

            if isLong {
                Button(isExpanded ? "Show less" : "Show all", action: toggle)
                    .buttonStyle(.borderless)
                    .font(.hermesFootnote.weight(.semibold))
                    .frame(minHeight: Layout.minTapTarget, alignment: .top)
            }
            deliveryNote
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, Spacing.xxxl)
    }

    private var textBubble: some View {
        Text(message.text)
            .font(.hermesBody)
            .foregroundStyle(.hermesInk)
            .lineLimit(isLong && !isExpanded ? Self.foldedLines : nil)
            .padding(.horizontal, Spacing.md)
            .padding(.vertical, Spacing.sm + 2)
            .background(.portalUserBubble, in: shape)
            .overlay(shape.strokeBorder(.hermesHairline, lineWidth: 1))
            .opacity(message.delivery == .sent ? 1 : 0.6)
            .contentShape(.contextMenuPreview, shape)
            .contextMenu {
                Button {
                    UIPasteboard.general.string = message.text
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                }
            }
            .accessibilityLabel("You: \(message.text)")
            .frame(maxWidth: Self.maxWidth, alignment: .trailing)
    }

    @ViewBuilder private var deliveryNote: some View {
        switch message.delivery {
        case .sent:
            EmptyView()
        case .sending:
            Text("Sending…")
                .font(.hermesCaption)
                .foregroundStyle(.hermesInkTertiary)
        case .failed(let reason):
            Label {
                Text("Not sent. \(reason)")
            } icon: {
                Image(systemName: "exclamationmark.circle.fill")
            }
            .font(.hermesFootnote)
            .foregroundStyle(.hermesError)
            .multilineTextAlignment(.leading)
        }
    }
}

/// The pictures and files that went with a message, in rows of up to three on the trailing side.
struct ChatSentAttachments: View {
    let attachments: [MessageAttachment]

    private static let perRow = 3

    var body: some View {
        if attachments.count == 1, let only = attachments.first, only.kind == .image, only.preview != nil {
            ChatAttachmentThumbnail(attachment: only, side: 180)
        } else {
            VStack(alignment: .trailing, spacing: Spacing.xs) {
                ForEach(Array(stride(from: 0, to: attachments.count, by: Self.perRow)), id: \.self) { start in
                    HStack(spacing: Spacing.xs) {
                        ForEach(start..<min(start + Self.perRow, attachments.count), id: \.self) { index in
                            ChatAttachmentThumbnail(attachment: attachments[index], side: 88)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Hermes's reply

/// Full-width Markdown with no bubble, so a long answer reads like a page.
struct ChatAssistantMessage: View {
    let text: String
    let selectText: (String) -> Void

    var body: some View {
        // Selection is off inside: one long press copies the whole reply, and
        // "Select text" opens it where a part can be picked.
        MarkdownText(text, isSelectable: false)
            .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            .contextMenu {
                Button {
                    UIPasteboard.general.string = text
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                }
                Button {
                    selectText(text)
                } label: {
                    Label("Select text", systemImage: "text.cursor")
                }
                ShareLink(item: text) {
                    Label("Share…", systemImage: "square.and.arrow.up")
                }
            }
    }
}

// MARK: - Notices

struct ChatNoticeView: View {
    let notice: Notice

    var body: some View {
        switch notice.style {
        case .info:
            Label {
                Text(notice.text)
            } icon: {
                Image(systemName: "info.circle")
            }
            .font(.hermesFootnote)
            .foregroundStyle(.hermesInkTertiary)
            .frame(maxWidth: .infinity, alignment: .leading)
        case .warning:
            InlineBanner(.warning, notice.text)
        case .error:
            InlineBanner(.error, notice.text)
        }
    }
}

// MARK: - Select text

/// A message in a text view, where any part of it can be selected and copied.
/// SwiftUI's `Text` only offers copying a whole block on iOS, hence the UIKit view.
struct ChatSelectTextSheet: View {
    let text: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ChatSelectableText(text: text)
                .padding(.horizontal, Layout.screenMargin - Spacing.xs)
                .hermesScreenBackground()
                .navigationTitle("Select text")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Copy all") {
                            UIPasteboard.general.string = text
                            dismiss()
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
    }
}

private struct ChatSelectableText: UIViewRepresentable {
    let text: String

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isSelectable = true
        view.backgroundColor = .clear
        view.font = .preferredFont(forTextStyle: .body)
        view.adjustsFontForContentSizeCategory = true
        view.textColor = UIColor(Color.hermesInk)
        view.alwaysBounceVertical = true
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        if view.text != text { view.text = text }
    }
}

#if DEBUG
#Preview("Chat messages") {
    ScrollView {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            ForEach(ChatTranscriptLayout.rows(for: ThreadsSamples.transcript)) { row in
                ChatRowView(row: row, expanded: [], actions: ChatRowActions(toggle: { _ in }, selectText: { _ in }))
            }
        }
        .padding(Layout.screenMargin)
    }
    .background(.hermesBackground)
}
#endif
