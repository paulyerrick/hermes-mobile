import HermesKit
import SwiftUI

/// The sheet for correcting a memory: a plain text editor over its whole text.
///
/// Nothing is sent until Save. While saving, the editor is locked; if Hermes
/// refuses the new text (it keeps a size limit on memory), the reason is shown
/// and the words stay on screen to be fixed.
struct BrainMemoryEditorView: View {
    enum Kind {
        case fact, note
    }

    let kind: Kind
    let agentName: String
    let original: String
    let save: (String) async throws -> Void

    #if DEBUG
    /// Words a debug route types once the editor is open, and whether it then saves them.
    var debugDraft: String?
    var debugSaves = false
    #endif

    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var isSaving = false
    @State private var failure: String?
    @State private var isConfirmingDiscard = false
    @FocusState private var isFocused: Bool

    init(kind: Kind, agentName: String, original: String, save: @escaping (String) async throws -> Void) {
        self.kind = kind
        self.agentName = agentName
        self.original = original
        self.save = save
        _text = State(initialValue: original)
    }

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var hasChanges: Bool { trimmed != original.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSave: Bool { hasChanges && !trimmed.isEmpty && !isSaving }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                if let failure {
                    InlineBanner(.error, "Couldn’t save this", message: failure)
                        .padding(.horizontal, Layout.screenMargin)
                        .padding(.top, Spacing.sm)
                }
                TextEditor(text: $text)
                    .font(.hermesBody)
                    .foregroundStyle(.hermesInk)
                    .lineSpacing(Spacing.xs)
                    .scrollContentBackground(.hidden)
                    .focused($isFocused)
                    .disabled(isSaving)
                    // The editor insets its text by 5 points; this lines it up with the margin.
                    .padding(.horizontal, Layout.screenMargin - 5)
                    .padding(.top, Spacing.sm)
                    .accessibilityLabel(kind == .fact ? "What \(agentName) knows" : "\(agentName)’s note")
                Hairline()
                Text(footnote)
                    .font(.hermesFootnote)
                    .foregroundStyle(.hermesInkTertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Layout.screenMargin)
                    // Kept tight: with the keyboard up on a short display every line of the text counts.
                    .padding(.vertical, Spacing.sm)
            }
            .background(Color.hermesBackground.ignoresSafeArea())
            .navigationTitle(kind == .fact ? "Edit what it knows" : "Edit note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if hasChanges { isConfirmingDiscard = true } else { dismiss() }
                    }
                    .disabled(isSaving)
                    .confirmationDialog("Discard your changes?", isPresented: $isConfirmingDiscard, titleVisibility: .visible) {
                        Button("Discard changes", role: .destructive) { dismiss() }
                        Button("Keep editing", role: .cancel) {}
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving {
                        ProgressView()
                            .accessibilityLabel("Saving")
                    } else {
                        Button("Save") { Task { await commit() } }
                            .disabled(!canSave)
                    }
                }
            }
        }
        .tint(.hermesAccent)
        .interactiveDismissDisabled(hasChanges || isSaving)
        .onAppear { isFocused = true }
        #if DEBUG
        .task { await typeDebugDraft() }
        #endif
    }

    #if DEBUG
    private func typeDebugDraft() async {
        guard let debugDraft, !hasChanges else { return }
        try? await Task.sleep(for: .seconds(1))
        text += " " + debugDraft
        guard debugSaves else { return }
        try? await Task.sleep(for: .seconds(1))
        await commit()
    }
    #endif

    private var footnote: String {
        if trimmed.isEmpty {
            return "A memory can’t be empty. To remove it, cancel and choose Forget this."
        }
        return switch kind {
        case .fact: "\(agentName) will remember this exactly as written here."
        case .note: "\(agentName) will keep this note exactly as written here."
        }
    }

    private func commit() async {
        isSaving = true
        failure = nil
        do {
            try await save(trimmed)
            dismiss()
        } catch {
            failure = HermesError.wrap(error).localizedDescription
        }
        isSaving = false
    }
}

#if DEBUG
#Preview("Editor") {
    Color.hermesBackground
        .sheet(isPresented: .constant(true)) {
            BrainMemoryEditorView(
                kind: .fact, agentName: "Hermes",
                original: "Prefers short answers. Lead with the conclusion, then at most three supporting points."
            ) { _ in }
        }
}
#endif
