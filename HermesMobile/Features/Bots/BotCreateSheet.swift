import HermesKit
import SwiftUI

/// Making a new bot: a name, a title, what it is for, and which bot to copy the
/// setup of. It is made the way Hermes Desktop makes one (`profiles.create`,
/// then its title in Bot Mode's metadata), and its Bot Chat opens afterwards,
/// with the bot introducing itself when it has a model to answer with.
struct BotCreateSheet: View {
    /// DEBUG routes set this to create the bot as soon as the sheet is up.
    var submitsAtOnce = false
    /// Called once the bot exists, to open its Bot Chat.
    let onCreated: (BotCreation) -> Void

    @Environment(AppModel.self) private var app
    @Environment(BotsStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var draft: BotDraft
    @State private var isSaving = false
    @State private var failure: String?
    /// Made, with something to say first (a missing model, a warning).
    @State private var created: BotCreation?
    @State private var startedAtOnce = false
    @FocusState private var focus: Field?

    private enum Field: Hashable { case name, title, purpose }

    init(draft: BotDraft = BotDraft(), submitsAtOnce: Bool = false, onCreated: @escaping (BotCreation) -> Void) {
        _draft = State(initialValue: draft)
        self.submitsAtOnce = submitsAtOnce
        self.onCreated = onCreated
    }

    private var bots: [BotProfile] { store.bots.value ?? [] }
    private var slug: String { draft.slug }
    private var isTaken: Bool { bots.contains { $0.name == slug } }
    private var canCreate: Bool { BotProfileName.isValid(slug) && !isTaken && !isSaving && created == nil }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.xl) {
                    if let created {
                        createdBanner(created)
                    } else if let failure {
                        InlineBanner(.error, "Couldn’t create the bot", message: failure)
                    }
                    nameSection
                    titleSection
                    purposeSection
                    startSection
                }
                .padding(.horizontal, Layout.screenMargin)
                .padding(.vertical, Spacing.lg)
                .frame(maxWidth: Layout.readableWidth)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .hermesScreenBackground()
            .safeAreaInset(edge: .bottom, spacing: 0) { createBar }
            .navigationTitle("New bot")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(created == nil ? "Cancel" : "Close") { dismiss() }
                        .disabled(isSaving)
                }
            }
        }
        .interactiveDismissDisabled(isSaving)
        .task {
            guard submitsAtOnce, !startedAtOnce else { return }
            startedAtOnce = true
            try? await Task.sleep(for: .milliseconds(900))
            await create()
        }
    }

    // MARK: Sections

    private var nameSection: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            SectionHeader("Name")
            TextField("Researcher", text: $draft.name)
                .font(.hermesBody)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .focused($focus, equals: .name)
                .submitLabel(.next)
                .onSubmit { focus = .title }
                .botField()
                .accessibilityLabel("Name")
            Group {
                if draft.name.trimmingCharacters(in: .whitespaces).isEmpty {
                    Text("What you call it. You can @mention it by this name in other chats.")
                } else if !BotProfileName.isValid(slug) {
                    Text("Use at least one letter or number.")
                        .foregroundStyle(.hermesError)
                } else if isTaken {
                    Text("There is already a bot called \(slug) on your Mac.")
                        .foregroundStyle(.hermesError)
                } else {
                    Text("Its name on your Mac: \(slug)")
                }
            }
            .font(.hermesFootnote)
            .foregroundStyle(.hermesInkTertiary)
        }
    }

    private var titleSection: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            SectionHeader("Title (optional)")
            TextField("Market scout", text: $draft.title)
                .font(.hermesBody)
                .focused($focus, equals: .title)
                .submitLabel(.next)
                .onSubmit { focus = .purpose }
                .botField()
                .accessibilityLabel("Title")
        }
    }

    private var purposeSection: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            SectionHeader("What it is for (optional)")
            TextField("Keeps an eye on competitors and sums up what changed each week.", text: $draft.description, axis: .vertical)
                .lineLimit(3...8)
                .font(.hermesBody)
                .focused($focus, equals: .purpose)
                .botField()
                .accessibilityLabel("What it is for")
            Text("It starts with a persona built from this, which you can rewrite later.")
                .font(.hermesFootnote)
                .foregroundStyle(.hermesInkTertiary)
        }
    }

    private var startSection: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            SectionHeader("Start from")
            Menu {
                Picker("Start from", selection: $draft.cloneFrom) {
                    ForEach(bots) { bot in
                        Text("A copy of \(BotWording.name(bot, agentName: app.agentName))").tag(Optional(bot.name))
                    }
                    Text("A fresh setup").tag(String?.none)
                }
            } label: {
                HStack(spacing: Spacing.md) {
                    Text(startLabel)
                        .font(.hermesBody)
                        .foregroundStyle(.hermesInk)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.hermesFootnote.weight(.semibold))
                        .foregroundStyle(.hermesInkTertiary)
                }
                .botField()
            }
            Text(draft.cloneFrom == nil
                ? "Hermes’s default model and the bundled skills. It shares your sign-ins with the main bot."
                : "Its model, keys and skills are copied; its channels, chats and memories are not.")
                .font(.hermesFootnote)
                .foregroundStyle(.hermesInkTertiary)
        }
    }

    private var startLabel: String {
        guard let source = draft.cloneFrom else { return "A fresh setup" }
        return "A copy of \(store.bot(named: source).map { BotWording.name($0, agentName: app.agentName) } ?? source)"
    }

    private func createdBanner(_ creation: BotCreation) -> some View {
        let name = BotProfileName.displayName(name: creation.name, title: draft.effectiveTitle)
        var notes: [String] = []
        if creation.needsModel {
            notes.append("It has no model it can run yet\(creation.needsModelDetail.map { " (\($0))" } ?? ""), so it hasn’t introduced itself. Pick one with Edit.")
        }
        if !creation.titleSaved { notes.append("Its title couldn’t be saved; set it again with Edit.") }
        notes += creation.warnings
        return InlineBanner(.warning, "\(name) was created", message: notes.joined(separator: "\n"))
    }

    // MARK: Create

    private var createBar: some View {
        VStack(spacing: Spacing.sm) {
            Hairline()
            Button {
                if let created {
                    dismiss()
                    onCreated(created)
                } else {
                    Task { await create() }
                }
            } label: {
                if isSaving {
                    HStack(spacing: Spacing.sm) {
                        ProgressView().tint(.hermesOnAccent)
                        Text("Creating…")
                    }
                } else {
                    Text(created == nil ? "Create bot" : "Open its Bot Chat")
                }
            }
            .buttonStyle(.hermesPrimary(fullWidth: true))
            .disabled(created == nil && !canCreate)
            .padding(.horizontal, Layout.screenMargin)
            .padding(.bottom, Spacing.sm)
            .frame(maxWidth: Layout.readableWidth)
            .frame(maxWidth: .infinity)
        }
        .background(.hermesBackground)
    }

    private func create() async {
        guard canCreate else { return }
        focus = nil
        isSaving = true
        failure = nil
        defer { isSaving = false }
        do {
            let creation = try await store.create(draft)
            if creation.needsModel || !creation.warnings.isEmpty || !creation.titleSaved {
                created = creation
            } else {
                dismiss()
                onCreated(creation)
            }
        } catch {
            failure = HermesError.wrap(error).localizedDescription
        }
    }
}

#if DEBUG
#Preview("New bot") {
    BotCreateSheet(draft: BotsSample.newBotDraft) { _ in }
        .environment(BotsSample.store(.several))
        .environment(AppModel.preview(status: .connected))
}
#endif
