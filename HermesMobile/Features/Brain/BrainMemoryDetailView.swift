import HermesKit
import SwiftUI

/// One memory in full: its words, what kind it is, when it was learned, the
/// skills it relates to, and the two ways to correct it (edit, forget).
struct BrainMemoryDetailView: View {
    let model: BrainModel
    private let opening: BrainMemoryAction?

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var card: MemoryCard
    /// The whole text. The list's copy is cut at about 1,200 characters.
    @State private var fullText = Loader<String>()
    @State private var isEditing = false
    @State private var isConfirmingForget = false
    /// The related skill whose row was tapped, by name.
    @State private var openedSkill: String?
    @State private var didOpen = false

    init(model: BrainModel, card: MemoryCard, opening: BrainMemoryAction? = nil) {
        self.model = model
        self.opening = opening
        _card = State(initialValue: card)
    }

    /// The list's copy is complete unless it is as long as the Mac ever sends.
    private var listCopyIsWhole: Bool { card.body.unicodeScalars.count < 1200 }
    private var text: String { fullText.value ?? card.body }
    /// Editing a cut-off copy would throw the rest away, so wait for the whole text.
    private var canEdit: Bool { fullText.value != nil || listCopyIsWhole }
    private var kind: String { card.isAboutUser ? "About you" : "\(model.agentName(app))’s note" }

    var body: some View {
        let related = model.relatedSkills(for: card)

        List {
            BrainMemoryWords(text: text, title: card.title)
                .brainPlainRow(top: Spacing.lg, bottom: Spacing.lg)

            if !listCopyIsWhole, fullText.value == nil {
                partialNotice
                    .brainPlainRow(top: 0, bottom: Spacing.lg)
            }

            Section {
                BrainListHeader("Details")
                Group {
                    KeyValueRow("Kind", value: card.isAboutUser ? "Something about you" : "A working note \(model.agentName(app)) keeps")
                    KeyValueRow("Learned", value: BrainMemoryWhen.learned(card.timestamp))
                }
                .hermesListRow()
                BrainFootnote("\(model.agentName(app)) records when its memory last changed, not the day it learned each thing.")
            }

            if !related.isEmpty {
                Section {
                    BrainListHeader("Related skills", count: related.count)
                    ForEach(related) { entry in
                        Button {
                            openedSkill = entry.skill.name
                        } label: {
                            HStack(alignment: .center, spacing: Spacing.sm) {
                                BrainRelatedSkillRow(entry: entry)
                                BrainRowChevron()
                            }
                            .contentShape(Rectangle())
                        }
                        .accessibilityHint("Opens the skill")
                    }
                    .hermesListRow()
                    BrainFootnote("Skills that mention the same things as this memory.")
                }
            }

            forgetButton
                .brainPlainRow(top: Spacing.xl, bottom: Spacing.xl)
        }
        .hermesListStyle()
        .brainDetailColumn()
        .brainNotice(model)
        #if DEBUG
        .brainFrameMeter()
        #endif
        .navigationTitle(kind)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Edit") { isEditing = true }
                    .disabled(!canEdit)
            }
        }
        // Pushed from here, so it stays in the detail column when the tab shows two.
        .navigationDestination(item: $openedSkill) { BrainSkillDetailView(model: model, name: $0) }
        .sheet(isPresented: $isEditing) {
            editor
                // In a wide window, a sheet the width of a column of text and not of the window.
                .presentationSizing(.form)
        }
        .task(id: card.id) {
            await loadFullText()
            openIfAsked()
        }
    }

    // MARK: Pieces

    private var editor: some View {
        var editor = BrainMemoryEditorView(
            kind: card.isAboutUser ? .fact : .note, agentName: model.agentName(app), original: text
        ) { newText in
            card = try await model.rewrite(card, as: newText)
            fullText.set(newText.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        #if DEBUG
        // Sample data only: type the route's words, and with `/confirm` save them.
        if model.isSample, opening == .edit {
            editor.debugDraft = BrainLaunch.current.draft
            editor.debugSaves = BrainLaunch.current.confirms
        }
        #endif
        return editor
    }

    private var partialNotice: some View {
        Group {
            if let error = fullText.error {
                InlineBanner(
                    .warning, "This is only the first part", message: error.localizedDescription, actionTitle: "Try again"
                ) { Task { await loadFullText() } }
            } else {
                HStack(spacing: Spacing.sm) {
                    ProgressView()
                    Text("Loading the rest…")
                        .font(.hermesFootnote)
                        .foregroundStyle(.hermesInkSecondary)
                }
            }
        }
    }

    private var forgetButton: some View {
        Button("Forget this", role: .destructive) { isConfirmingForget = true }
            .buttonStyle(.hermesSecondary)
            .confirmationDialog(
                "Forget “\(BrainMemoryText.name(of: card))”?", isPresented: $isConfirmingForget, titleVisibility: .visible
            ) {
                Button("Forget", role: .destructive) { forget() }
                Button("Keep it", role: .cancel) {}
            } message: {
                Text(card.isAboutUser
                    ? "\(model.agentName(app)) will no longer know this about you. This can’t be undone."
                    : "\(model.agentName(app)) will no longer have this note to work from. This can’t be undone.")
            }
    }

    // MARK: Actions

    private func loadFullText() async {
        await fullText.load { try await model.fullText(of: card) }
    }

    /// The list drops the memory at once; if the Mac refuses, it comes back there with the reason.
    private func forget() {
        model.forget(card)
        dismiss()
    }

    private func openIfAsked() {
        guard !didOpen, let opening else { return }
        didOpen = true
        switch opening {
        case .edit:
            isEditing = canEdit
        case .forget:
            #if DEBUG
            // Sample data only: carry the action through, to watch the list update and roll back.
            if model.isSample, BrainLaunch.current.confirms {
                forget()
                return
            }
            #endif
            isConfirmingForget = true
        case .relatedSkill:
            openedSkill = model.relatedSkills(for: card).first?.skill.name
        }
    }
}

/// The memory's own words, selectable, with its opening label or sentence set in a heavier weight.
private struct BrainMemoryWords: View {
    let text: String
    let title: String

    private var words: AttributedString {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let shape = BrainMemoryText(title: title, body: trimmed)
        var attributed = AttributedString(trimmed)
        if shape.leadLength > 0, shape.leadLength < trimmed.count {
            let end = attributed.index(attributed.startIndex, offsetByCharacters: shape.leadLength)
            attributed[attributed.startIndex..<end].font = .hermesBody.weight(.semibold)
        }
        return attributed
    }

    var body: some View {
        Text(words)
            .font(.hermesBody)
            .foregroundStyle(.hermesInk)
            .lineSpacing(Spacing.xs)
            .textSelection(.enabled)
            .frame(maxWidth: Layout.readableWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct BrainRelatedSkillRow: View {
    let entry: BrainSkillEntry

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text(entry.title)
                .font(.hermesHeadline)
                .foregroundStyle(.hermesInk)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Spacing.sm) { meta }
                VStack(alignment: .leading, spacing: Spacing.xxs) { meta }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var meta: some View {
        Text(BrainNaming.usage(entry.skill.usage))
            .font(.hermesFootnote)
            .foregroundStyle(.hermesInkSecondary)
        BrainOriginMark(origin: entry.origin)
    }
}

#if DEBUG
#Preview("A fact") {
    let graph = BrainSampleData.graph()
    let model = BrainModel(source: .sample(.full))
    return NavigationStack {
        BrainMemoryDetailView(model: model, card: graph.userFacts[1])
            .task { await model.reloadAll() }
    }
    .environment(AppModel.preview(status: .connected))
    .tint(.hermesAccent)
}

#Preview("A long note") {
    let graph = BrainSampleData.graph()
    let model = BrainModel(source: .sample(.full))
    return NavigationStack {
        BrainMemoryDetailView(model: model, card: graph.notes[3])
            .task { await model.reloadAll() }
    }
    .environment(AppModel.preview(status: .connected))
    .tint(.hermesAccent)
}
#endif
