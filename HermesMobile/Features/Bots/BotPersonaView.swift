import HermesKit
import SwiftUI

/// A bot's persona: the document that tells it who it is and how to behave,
/// shown as formatted text, with an editor behind Edit.
struct BotPersonaView: View {
    let botName: String

    @Environment(AppModel.self) private var app
    @Environment(BotsStore.self) private var store
    @State private var editing: BotPersonaEditing?
    @State private var savedAt: Date?

    private var displayName: String {
        store.bot(named: botName).map { BotWording.name($0, agentName: app.agentName) } ?? botName
    }

    var body: some View {
        LoaderView(store.persona(for: botName), loadingLabel: "Loading persona…", retry: reload) { persona in
            if persona.exists, BotWording.clean(persona.content) != nil {
                ScrollView {
                    VStack(alignment: .leading, spacing: Spacing.lg) {
                        if savedAt != nil {
                            InlineBanner(
                                .success, "Persona saved",
                                message: "\(displayName) uses it from its next conversation.", actionTitle: "OK"
                            ) { savedAt = nil }
                        }
                        MarkdownText(persona.content)
                    }
                    .padding(.horizontal, Layout.screenMargin)
                    .padding(.vertical, Spacing.lg)
                    .frame(maxWidth: Layout.readableWidth, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
                .refreshable { await reload() }
            } else {
                EmptyStateView(
                    symbol: "text.quote", title: "No persona yet",
                    message: "Without one, \(displayName) uses Hermes’s built-in character. Write a persona to shape how it talks and what it cares about.",
                    actionTitle: "Write a persona"
                ) { editing = BotPersonaEditing(original: persona) }
            }
        }
        .hermesScreenBackground()
        .navigationTitle("Persona")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Edit") { editing = store.persona(for: botName).value.map(BotPersonaEditing.init) }
                    .disabled(store.persona(for: botName).value == nil)
            }
        }
        .sheet(item: $editing) { editing in
            BotPersonaEditor(botName: displayName, original: editing.original) { draft in
                try await store.savePersona(of: botName, content: draft, original: editing.original)
                savedAt = .now
            }
        }
        .task(id: app.changes(.platforms)) {
            await reload()
            await applyLaunchAction()
        }
    }

    private func reload() async {
        await store.reloadPersona(of: botName)
    }

    private func applyLaunchAction() async {
        guard BotsLaunch.isWaiting([.edit, .confirmSave, .confirmDiscard, .runSave], on: .persona), editing == nil,
              let persona = store.persona(for: botName).value
        else { return }
        // The editor takes the action itself once it is up.
        await BotsLaunch.settle()
        editing = BotPersonaEditing(original: persona)
    }
}

/// One opening of the editor, and the document it started from.
struct BotPersonaEditing: Identifiable {
    let id = UUID()
    let original: SoulDocument
}

/// A plain-text editor for a persona. Nothing is sent until Save is confirmed.
struct BotPersonaEditor: View {
    let botName: String
    let original: SoulDocument
    /// Saves the draft. Throws with a message for the owner when it could not.
    let save: (String) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var draft: String
    @State private var isSaving = false
    @State private var failure: String?
    @State private var saving: BotConfirmation?
    @State private var discarding: BotConfirmation?
    @FocusState private var isEditing: Bool

    init(botName: String, original: SoulDocument, save: @escaping (String) async throws -> Void) {
        self.botName = botName
        self.original = original
        self.save = save
        _draft = State(initialValue: original.content)
    }

    private var hasChanges: Bool { draft != original.content }

    /// What a text editor already pads its text by on each side.
    private static let editorInset: CGFloat = 5

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let failure {
                    InlineBanner(.error, "Couldn’t save the persona", message: failure)
                        .padding(.horizontal, Layout.screenMargin)
                        .padding(.vertical, Spacing.sm)
                }
                TextEditor(text: $draft)
                    .font(.hermesBody)
                    .foregroundStyle(.hermesInk)
                    .scrollContentBackground(.hidden)
                    .focused($isEditing)
                    .disabled(isSaving)
                    .padding(.horizontal, Layout.screenMargin - Self.editorInset)
                    .accessibilityLabel("Persona text")
            }
            .background(Color.hermesSurface.ignoresSafeArea())
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Text("Plain text; Markdown headings and lists work. A change takes effect from \(botName)’s next conversation.")
                    .font(.hermesFootnote)
                    .foregroundStyle(.hermesInkTertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Layout.screenMargin)
                    .padding(.vertical, Spacing.sm)
                    .background(.hermesSurface)
            }
            .navigationTitle("Edit persona")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { cancel() }
                        .disabled(isSaving)
                        .botConfirmation($discarding)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving {
                        ProgressView()
                            .accessibilityLabel("Saving")
                    } else {
                        Button("Save") { askToSave() }
                            .disabled(!hasChanges)
                            .botConfirmation($saving)
                    }
                }
            }
        }
        .interactiveDismissDisabled(hasChanges || isSaving)
        .task { await applyLaunchAction() }
    }

    private func cancel() {
        guard hasChanges else {
            dismiss()
            return
        }
        isEditing = false
        discarding = BotConfirmation(
            title: "Discard your changes?",
            message: "The persona on your Mac stays as it was.",
            confirmTitle: "Discard changes", isDestructive: true, cancelTitle: "Keep editing"
        ) { dismiss() }
    }

    private func askToSave() {
        isEditing = false
        saving = BotConfirmation(
            title: "Save \(botName)’s persona?",
            message: "This replaces the persona on your Mac. \(botName) behaves differently from its next conversation; ones already under way keep going as they are.",
            confirmTitle: "Save persona"
        ) {
            Task { await performSave() }
        }
    }

    private func performSave() async {
        isSaving = true
        defer { isSaving = false }
        do {
            try await save(draft)
            dismiss()
        } catch {
            failure = error.localizedDescription
        }
    }

    private func applyLaunchAction() async {
        guard let action = BotsLaunch.take([.edit, .confirmSave, .confirmDiscard, .runSave], on: .persona), action != .edit
        else { return }
        // Stand in for the owner having typed something, so there is a change to ask about.
        draft += "\n\nKeep replies short when the question is short."
        await BotsLaunch.settle()
        switch action {
        case .confirmSave: askToSave()
        case .confirmDiscard: cancel()
        // Handed out only with canned data: see `BotsLaunch.take`.
        case .runSave: await performSave()
        default: break
        }
    }
}

#if DEBUG
#Preview("Persona") {
    NavigationStack { BotPersonaView(botName: "default") }
        .environment(BotsSample.store(.several))
        .environment(AppModel.preview(status: .connected))
}

#Preview("No persona yet") {
    NavigationStack { BotPersonaView(botName: "family-helper") }
        .environment(BotsSample.store(.several))
        .environment(AppModel.preview(status: .connected))
}

#Preview("Persona editor") {
    BotPersonaEditor(botName: "Hermes", original: SoulDocument(content: BotsSample.persona, exists: true)) { _ in }
}
#endif
