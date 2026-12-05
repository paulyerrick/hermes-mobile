import HermesKit
import SwiftUI

/// One thread in the list: where it started (the badge on the leading edge),
/// its title, a line of preview (or the text a search matched), and when it
/// was last active.
///
/// The row is two lines tall at any width. A title that fits on one line has
/// the preview under it; a longer one wraps onto the preview's line instead,
/// because in a narrow column (the list beside an open thread) the whole title
/// tells threads apart better than the start of the first message does.
struct ThreadRow: View {
    let thread: SessionSummary
    /// A reply is being written right now.
    var isWorking = false
    /// The owning bot's name, when there is more than one bot to tell apart.
    var botName: String?
    /// The Mac the thread is on, where several are paired and nothing else says so.
    var macName: String?
    /// The matching message text of a search hit; replaces the preview.
    var snippet: [ThreadSnippetPart]?
    /// False under the "Pinned" heading, where a pin on every row says nothing.
    var showsPin = true

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .headline) private var titleLineHeight: CGFloat = 22
    @ScaledMetric(relativeTo: .footnote) private var unreadDotSize: CGFloat = 8
    @ScaledMetric(relativeTo: .headline) private var originDiameter: CGFloat = 36

    private var isLargeType: Bool { dynamicTypeSize.isAccessibilitySize }

    var body: some View {
        Group {
            if isLargeType {
                // Large text: everything stacks, and the origin is spelled out.
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    title.lineLimit(3)
                    secondLine
                    recency
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: Spacing.sm) {
                            SourceBadge(thread.source)
                            tags
                        }
                        VStack(alignment: .leading, spacing: Spacing.xs) {
                            SourceBadge(thread.source)
                            tags
                        }
                    }
                }
            } else {
                HStack(alignment: .top, spacing: Spacing.md) {
                    originIcon
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        titleAndSecondLine
                        if botName != nil || macName != nil || thread.archived {
                            HStack(spacing: Spacing.md) { tags }
                                .padding(.top, Spacing.xxs)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .topLeading) {
            if thread.unread {
                // In the margin, like Mail, so titles keep one leading edge.
                Circle()
                    .fill(.hermesAccent)
                    .frame(width: unreadDotSize, height: unreadDotSize)
                    .offset(x: -(Layout.screenMargin + unreadDotSize) / 2, y: ((isLargeType ? titleLineHeight : originDiameter) - unreadDotSize) / 2)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
    }

    /// The title beside the time, and what goes under it.
    @ViewBuilder private var titleAndSecondLine: some View {
        if let snippet, !snippet.isEmpty {
            // A search hit: the matching text is the point, so it always shows.
            titleLine(lines: 2)
            secondLine
        } else if preview == nil {
            titleLine(lines: 2)
        } else {
            ViewThatFits(in: .horizontal) {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    titleLine(lines: 1)
                    // No width of its own, so only the title decides whether this layout fits.
                    secondLine.frame(idealWidth: 0, maxWidth: .infinity, alignment: .leading)
                }
                titleLine(lines: 2)
            }
        }
    }

    private func titleLine(lines: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
            title.lineLimit(lines)
            Spacer(minLength: 0)
            recency
        }
    }

    private var title: some View {
        Text(thread.displayTitle)
            .font(.hermesHeadline)
            .foregroundStyle(.hermesInk)
    }

    @ViewBuilder private var secondLine: some View {
        if let snippet, !snippet.isEmpty {
            Text(Self.highlighted(snippet))
                .font(.hermesSubheadline)
                .lineLimit(isLargeType ? 4 : 2)
        } else if let preview {
            Text(preview)
                .font(.hermesSubheadline)
                .foregroundStyle(.hermesInkSecondary)
                .lineLimit(isLargeType ? 2 : 1)
        }
    }

    /// The preview on one line. Left out when the thread has no title of its own,
    /// because then the title shown already is the preview.
    private var preview: String? {
        guard thread.title?.threadsTrimmed != nil || thread.displayName?.threadsTrimmed != nil,
              let text = thread.preview?.threadsTrimmed
        else { return nil }
        return text.split(whereSeparator: \.isNewline).joined(separator: " ")
    }

    /// The snippet with its matched words set in stronger ink.
    private static func highlighted(_ parts: [ThreadSnippetPart]) -> AttributedString {
        var line = AttributedString()
        for part in parts {
            var piece = AttributedString(part.text)
            piece.swiftUI.foregroundColor = part.isMatch ? Color.hermesInk : Color.hermesInkSecondary
            if part.isMatch { piece.inlinePresentationIntent = .stronglyEmphasized }
            line.append(piece)
        }
        return line
    }

    private var recency: some View {
        Group {
            if isWorking {
                StatusDot(.busy, label: "Working")
            } else {
                HStack(spacing: Spacing.xs) {
                    if thread.pinned, showsPin {
                        Image(systemName: "pin.fill")
                            .imageScale(.small)
                            .accessibilityHidden(true)
                    }
                    RelativeTimeText(thread.sortDate, placeholder: "")
                }
                .font(.hermesFootnote)
                .foregroundStyle(.hermesInkTertiary)
            }
        }
        // The time and status are never the part that gives way to a long title.
        .fixedSize()
    }

    /// Where the thread started, as a round badge that anchors the row like an avatar.
    private var originIcon: some View {
        let source = ThreadSource(thread.source)
        return SourceBadge(source, style: .iconOnly)
            .frame(width: originDiameter, height: originDiameter)
            .background(source.tint.opacity(0.12), in: Circle())
    }

    @ViewBuilder private var tags: some View {
        if let macName {
            Label(macName, systemImage: "desktopcomputer")
                .labelStyle(ThreadRowTagStyle())
        }
        if let botName {
            Label(botName, systemImage: "person.crop.circle")
                .labelStyle(ThreadRowTagStyle())
        }
        if thread.archived {
            Label("Archived", systemImage: "archivebox")
                .labelStyle(ThreadRowTagStyle())
        }
    }

    private var accessibilityText: String {
        var parts: [String] = []
        if thread.unread { parts.append("Unread") }
        parts.append(thread.displayTitle)
        if isWorking { parts.append("Hermes is working on a reply") }
        if thread.pinned { parts.append("Pinned") }
        if let snippet, !snippet.isEmpty {
            parts.append("Matches: " + snippet.map(\.text).joined())
        } else if let preview {
            parts.append(preview)
        }
        parts.append("Started from \(ThreadSource(thread.source).title)")
        if let macName { parts.append("On \(macName)") }
        if let botName { parts.append("Bot: \(botName)") }
        if thread.archived { parts.append("Archived") }
        if let date = thread.sortDate, !isWorking { parts.append("Last active " + RelativeTimeText.string(for: date, style: .long)) }
        return parts.joined(separator: ". ")
    }
}

/// A quiet icon-and-word tag beside the source badge.
private struct ThreadRowTagStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: Spacing.xs) {
            configuration.icon.imageScale(.small)
            configuration.title.lineLimit(1)
        }
        .font(.hermesCaption)
        .foregroundStyle(.hermesInkTertiary)
    }
}

#if DEBUG
#Preview("ThreadRow") {
    List {
        ForEach(ThreadsSamples.threads) { thread in
            ThreadRow(thread: thread, isWorking: thread.isActive, botName: thread.profile == "default" ? nil : thread.profile)
                .hermesListRow()
        }
        ThreadRow(
            thread: ThreadsSamples.threads[1],
            snippet: ThreadSearchText.parts(of: "...the gateway was >>>restarted<<< at 6:02 and the >>>restart<<< took four seconds..."))
            .hermesListRow()
    }
    .hermesListStyle()
}
#endif
