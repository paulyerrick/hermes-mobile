import HermesKit
import SwiftUI

/// The facts about a thread: where it started, which bot and model run it, how
/// big it is, and when it was active.
struct ChatDetailsSheet: View {
    let chat: ChatSession
    let summary: SessionSummary?
    /// The owning bot's display name, when known.
    let botName: String?

    @Environment(\.dismiss) private var dismiss

    private var model: String? { chat.model ?? chat.usage?.model ?? summary?.model }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if let summary {
                        KeyValueRow("Started from") { SourceBadge(summary.source) }
                            .hermesListRow()
                    }
                    if let botName {
                        KeyValueRow("Bot", value: botName)
                            .hermesListRow()
                    }
                    if let model {
                        KeyValueRow("Model", value: model)
                            .hermesListRow()
                    }
                    if let summary, summary.pinned || summary.archived {
                        KeyValueRow("Status", value: [summary.pinned ? "Pinned" : nil, summary.archived ? "Archived" : nil].compactMap { $0 }.joined(separator: ", "))
                            .hermesListRow()
                    }
                    if summary == nil, model == nil, botName == nil {
                        Text("This thread starts on your Mac when you send its first message.")
                            .font(.hermesSubheadline)
                            .foregroundStyle(.hermesInkSecondary)
                            .hermesListRow()
                    }
                } header: {
                    SectionHeader("Thread")
                }

                if hasSize {
                    Section {
                        if let summary, summary.messageCount > 0 {
                            KeyValueRow("Messages", value: summary.messageCount.formatted())
                                .hermesListRow()
                        }
                        if let summary, summary.toolCallCount > 0 {
                            KeyValueRow("Tool calls", value: summary.toolCallCount.formatted())
                                .hermesListRow()
                        }
                        if let tokens {
                            KeyValueRow("Tokens", value: tokens)
                                .hermesListRow()
                        }
                        if let usage = chat.usage, let percent = usage.contextPercent {
                            contextRow(usage, percent: percent)
                                .hermesListRow()
                        }
                        if let cost = chat.usage?.costUSD ?? summary?.estimatedCostUSD, cost > 0 {
                            KeyValueRow("Estimated cost", value: cost.formatted(.currency(code: "USD").precision(.fractionLength(2...4))))
                                .hermesListRow()
                        }
                    } header: {
                        SectionHeader("Size")
                    }
                }

                if let summary {
                    Section {
                        if let started = summary.startedAt {
                            KeyValueRow("Started", value: ThreadsFormat.dateTime(started))
                                .hermesListRow()
                        }
                        if let active = summary.lastActive ?? summary.endedAt {
                            KeyValueRow("Last active", value: ThreadsFormat.dateTime(active))
                                .hermesListRow()
                        }
                        if let folder = summary.workingDirectory {
                            KeyValueRow("Folder", value: folder, monospaced: true)
                                .hermesListRow()
                        }
                        KeyValueRow("Thread ID", value: summary.id, monospaced: true)
                            .hermesListRow()
                    } header: {
                        SectionHeader("Activity")
                    }
                }
            }
            .hermesListStyle()
            .navigationTitle("Thread details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var hasSize: Bool {
        tokens != nil || chat.usage?.contextPercent != nil || (summary?.messageCount ?? 0) > 0
    }

    /// "48.2K in, 3.1K out": this session's live numbers when it has run a turn here, else the stored totals.
    private var tokens: String? {
        let input = chat.usage.map(\.inputTokens) ?? summary?.inputTokens ?? 0
        let output = chat.usage.map(\.outputTokens) ?? summary?.outputTokens ?? 0
        guard input > 0 || output > 0 else { return nil }
        return "\(ThreadsFormat.tokens(input)) in, \(ThreadsFormat.tokens(output)) out"
    }

    private func contextRow(_ usage: TurnUsage, percent: Int) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            KeyValueRow("Context used", value: contextText(usage, percent: percent))
            ProgressView(value: Double(min(max(percent, 0), 100)), total: 100)
                .tint(percent >= 85 ? Color.hermesWarn : Color.hermesAccent)
                .accessibilityHidden(true)
        }
    }

    private func contextText(_ usage: TurnUsage, percent: Int) -> String {
        guard let used = usage.contextUsed, let limit = usage.contextMax, limit > 0 else { return "\(percent)%" }
        return "\(percent)% (\(ThreadsFormat.tokens(used)) of \(ThreadsFormat.tokens(limit)))"
    }
}
