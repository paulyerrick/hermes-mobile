import HermesKit
import SwiftUI
import UIKit

/// Hermes's working steps between two messages, as one tidy group: a "Thinking"
/// line and one quiet line per tool call. Each line opens to show its detail,
/// and a long run folds its older steps away.
struct ChatActivityView: View {
    let activity: ChatActivity
    /// The expanded ids among this group's own id and its steps' ids.
    let expanded: Set<String>
    let toggle: (String) -> Void

    private var folds: Bool { activity.entries.count > ChatActivity.foldsAbove }
    private var isUnfolded: Bool { expanded.contains(activity.id) }

    var body: some View {
        let hiddenCount = folds && !isUnfolded ? activity.entries.count - ChatActivity.visibleWhenFolded : 0
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            if folds {
                ChatStep(
                    title: isUnfolded ? "Show fewer steps" : "\(hiddenCount) earlier steps",
                    spokenHint: isUnfolded ? "Hides the older steps" : "Shows every step", isExpanded: isUnfolded,
                    toggle: { toggle(activity.id) }
                ) {
                    Image(systemName: "ellipsis")
                } trailing: {
                    EmptyView()
                } detail: {
                    EmptyView()
                }
            }
            ForEach(activity.entries.dropFirst(hiddenCount)) { entry in
                switch entry.kind {
                case .reasoning(let block):
                    ChatThinkingStep(block: block, isExpanded: expanded.contains(entry.id)) { toggle(entry.id) }
                case .tool(let call):
                    ChatToolStep(call: call, isExpanded: expanded.contains(entry.id)) { toggle(entry.id) }
                case .user, .assistant, .notice:
                    EmptyView()
                }
            }
        }
        .padding(.horizontal, Spacing.sm + 2)
        .padding(.vertical, Spacing.xxs)
        .background(.hermesSurface.opacity(0.45), in: shape)
        .overlay(
            shape.strokeBorder(.hermesHairline, style: StrokeStyle(lineWidth: 1, dash: [2, 4]))
        )
    }
}

/// The shared shape of a step: a tappable line (icon, words, state, chevron)
/// that opens to show its detail underneath, aligned with the words.
private struct ChatStep<Icon: View, Trailing: View, Detail: View>: View {
    let title: String
    var hint: String?
    /// What VoiceOver says instead of the title, when the line's state is worth saying.
    var spokenLabel: String?
    var spokenHint: String?
    let isExpanded: Bool
    let toggle: () -> Void
    @ViewBuilder var icon: Icon
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var detail: Detail

    @ScaledMetric(relativeTo: .subheadline) private var iconColumn: CGFloat = 22
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggle) {
                HStack(spacing: Spacing.sm) {
                    icon
                        .font(.hermesFootnote)
                        .foregroundStyle(.hermesInkTertiary)
                        .frame(width: iconColumn)
                        .accessibilityHidden(true)
                    Text(title)
                        .font(.hermesSubheadline)
                        .foregroundStyle(.hermesInkSecondary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
                        .layoutPriority(1)
                    if let hint, !dynamicTypeSize.isAccessibilitySize {
                        Text(hint)
                            .font(.hermesFootnote)
                            .foregroundStyle(.hermesInkTertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: Spacing.xs)
                    trailing
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.hermesInkTertiary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: isExpanded)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: Layout.minTapTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(spokenLabel ?? title)
            .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
            .accessibilityHint(spokenHint ?? "")

            if isExpanded {
                detail
                    .padding(.leading, iconColumn + Spacing.sm)
                    .padding(.bottom, Spacing.md)
            }
        }
    }
}

// MARK: - Thinking

/// The model's reasoning: collapsed to one word until tapped.
private struct ChatThinkingStep: View {
    let block: ReasoningBlock
    let isExpanded: Bool
    let toggle: () -> Void

    var body: some View {
        ChatStep(
            title: block.isStreaming ? "Thinking…" : "Thinking", spokenHint: "Shows what Hermes was thinking",
            isExpanded: isExpanded, toggle: toggle
        ) {
            Image(systemName: "sparkle")
        } trailing: {
            if block.isStreaming { ProgressView().controlSize(.small) }
        } detail: {
            // Set as a quote: reasoning is Hermes talking to itself, a step quieter than a reply.
            MarkdownText(Self.quoted(block.text))
        }
    }

    private static func quoted(_ text: String) -> String {
        text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map { "> \($0)" }.joined(separator: "\n")
    }
}

// MARK: - Tool calls

/// One tool call on one quiet line; opens to its arguments and result.
private struct ChatToolStep: View {
    let call: ToolCall
    let isExpanded: Bool
    let toggle: () -> Void

    var body: some View {
        ChatStep(
            title: call.label, hint: hint, spokenLabel: "\(call.label), \(spokenStatus)",
            spokenHint: "Shows the arguments and the result", isExpanded: isExpanded, toggle: toggle
        ) {
            if let emoji = call.emoji {
                Text(verbatim: emoji)
            } else {
                Image(systemName: "wrench.and.screwdriver")
            }
        } trailing: {
            status
        } detail: {
            detail
        }
    }

    /// What the call is working on, unless the label already says it.
    private var hint: String? {
        if let message = call.progressMessage, !call.isFinished { return message }
        guard let preview = call.preview?.threadsTrimmed, !call.label.localizedCaseInsensitiveContains(preview) else { return nil }
        return preview.split(whereSeparator: \.isNewline).first.map(String.init)
    }

    @ViewBuilder private var status: some View {
        HStack(spacing: Spacing.xs) {
            switch call.status {
            case .generating, .running:
                if let progress = call.progress {
                    Text(progress, format: .percent.precision(.fractionLength(0)))
                        .font(.hermesCaption)
                        .monospacedDigit()
                        .foregroundStyle(.hermesInkTertiary)
                }
                ProgressView().controlSize(.small)
            case .succeeded:
                duration
                Image(systemName: "checkmark")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.hermesInkTertiary)
            case .failed:
                duration
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.hermesFootnote)
                    .foregroundStyle(.hermesError)
            case .cancelled:
                Image(systemName: "stop.circle")
                    .font(.hermesFootnote)
                    .foregroundStyle(.hermesInkTertiary)
            }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder private var duration: some View {
        if let seconds = call.durationSeconds {
            Text(ThreadsFormat.duration(seconds))
                .font(.hermesCaption)
                .monospacedDigit()
                .foregroundStyle(.hermesInkTertiary)
        }
    }

    private var spokenStatus: String {
        let took = call.durationSeconds.map { ", took \(ThreadsFormat.spokenDuration($0))" } ?? ""
        switch call.status {
        case .generating: return "preparing"
        case .running: return "running"
        case .succeeded: return "done" + took
        case .failed: return "failed" + took
        case .cancelled: return "stopped"
        }
    }

    @ViewBuilder private var detail: some View {
        let arguments = call.arguments?.threadsTrimmed
        let result = call.result?.threadsTrimmed
        VStack(alignment: .leading, spacing: Spacing.md) {
            if let summary = call.summary?.threadsTrimmed {
                Text(summary)
                    .font(.hermesFootnote)
                    .foregroundStyle(.hermesInkSecondary)
            }
            if let arguments {
                ChatStepOutput(title: "Arguments", text: arguments)
            }
            if let result {
                ChatStepOutput(title: call.status == .failed ? "Error" : "Result", text: result)
            }
            if arguments == nil, result == nil, call.summary?.threadsTrimmed == nil {
                Text(call.isFinished ? "Hermes kept no details for this step." : "Still running. The result will show here.")
                    .font(.hermesFootnote)
                    .foregroundStyle(.hermesInkTertiary)
            }
        }
    }
}

/// A labelled block of tool input or output. Very long output is cut short on
/// screen (the whole thing can still be copied) so one result cannot stall the list.
private struct ChatStepOutput: View {
    let title: String
    let text: String

    private static let shownCharacters = 6000
    private static let tallAfterLines = 10
    @ScaledMetric(relativeTo: .footnote) private var tallHeight: CGFloat = 220

    var body: some View {
        let isCut = text.count > Self.shownCharacters
        let shown = isCut ? String(text.prefix(Self.shownCharacters)) : text
        let isTall = shown.count(where: \.isNewline) >= Self.tallAfterLines
        VStack(alignment: .leading, spacing: Spacing.sm) {
            SectionHeader(title) {
                if isCut {
                    Button("Copy all") { UIPasteboard.general.string = text }
                        .buttonStyle(.borderless)
                }
            }
            MonoBlock(shown, maxHeight: isTall ? tallHeight : nil)
            if isCut {
                Text("Showing the first \(Self.shownCharacters.formatted()) of \(text.count.formatted()) characters.")
                    .font(.hermesCaption)
                    .foregroundStyle(.hermesInkTertiary)
            }
        }
    }
}

#if DEBUG
#Preview("Chat activity") {
    let rows = ChatTranscriptLayout.rows(for: ThreadsSamples.activityItems)
    return ScrollView {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            ForEach(rows) { row in
                if case .activity(let activity) = row {
                    ChatActivityView(activity: activity, expanded: ["tool-s2"], toggle: { _ in })
                }
            }
        }
        .padding(Layout.screenMargin)
    }
    .background(.hermesBackground)
}
#endif
