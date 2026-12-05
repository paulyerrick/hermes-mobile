import HermesKit
import SwiftUI

/// Changing a bot: its title, what it is for, the model it runs on, and which
/// skills and tools it may use. The same fields Hermes Desktop's Edit Profile
/// writes (`profiles.configure`, and the title in Bot Mode's metadata with its
/// revision check). The persona has its own screen; channels theirs.
struct BotEditSheet: View {
    let botName: String
    /// What a launch route asked for once the form is up.
    var launch: BotsLaunch.Action?

    @Environment(AppModel.self) private var app
    @Environment(BotsStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var form: BotEditForm?
    @State private var path: [BotEditPage] = []
    @State private var isSaving = false
    @State private var failure: String?
    @State private var modelQuestion: BotConfirmation?
    @State private var launchHandled = false

    private var description: Loader<BotDescription> { store.description(for: botName) }

    private var displayName: String {
        store.bot(named: botName).map { BotWording.name($0, agentName: app.agentName) } ?? botName
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if let form {
                    formView(form)
                } else if let error = description.error {
                    ErrorStateView(error: error, title: "Couldn’t load this bot’s setup") { Task { await load() } }
                } else {
                    LoadingView("Loading \(displayName)’s setup…")
                }
            }
            .hermesScreenBackground()
            .navigationTitle("Edit \(displayName)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving {
                        ProgressView()
                    } else {
                        Button("Save") { Task { await save() } }
                            .disabled(!(form?.hasChanges ?? false))
                    }
                }
            }
            .navigationDestination(for: BotEditPage.self) { page in
                if let binding = Binding($form) {
                    switch page {
                    case .model: BotModelPicker(form: binding)
                    case .skills: BotSkillsPage(form: binding)
                    case .tools: BotToolsPage(form: binding)
                    }
                }
            }
        }
        .interactiveDismissDisabled(isSaving || (form?.hasChanges ?? false))
        .botConfirmation($modelQuestion)
        .task { await load() }
    }

    // MARK: The form

    private func formView(_ current: BotEditForm) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                if let failure {
                    InlineBanner(.error, "Not everything was saved", message: failure)
                }
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    SectionHeader("Title")
                    TextField(displayName, text: binding(\.title))
                        .font(.hermesBody)
                        .botField()
                        .accessibilityLabel("Title")
                    Text("Shown under its name, here and in Hermes Desktop. Its name on the Mac stays \(botName).")
                        .font(.hermesFootnote)
                        .foregroundStyle(.hermesInkTertiary)
                }
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    SectionHeader("What it is for")
                    TextField("Reviews pull requests and drafts release notes.", text: binding(\.description), axis: .vertical)
                        .lineLimit(3...8)
                        .font(.hermesBody)
                        .botField()
                        .accessibilityLabel("What it is for")
                    Text("Other bots read this to know when to hand it work.")
                        .font(.hermesFootnote)
                        .foregroundStyle(.hermesInkTertiary)
                }
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    SectionHeader("Setup")
                    VStack(spacing: 0) {
                        pageRow(.model, title: "Model", value: BotWording.modelLine(model: current.model, provider: current.provider) ?? "Not set")
                        Hairline()
                        pageRow(.skills, title: "Skills", value: BotWording.skills(on: current.skills.filter(\.enabled).count, installed: current.skills.count))
                        Hairline()
                        pageRow(.tools, title: "Tools", value: toolsLine(current))
                    }
                    .background(.hermesSurface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).strokeBorder(.hermesHairline))
                    Text("A new model applies from the bot’s next reply. Its persona is changed on its own screen.")
                        .font(.hermesFootnote)
                        .foregroundStyle(.hermesInkTertiary)
                }
            }
            .padding(.horizontal, Layout.screenMargin)
            .padding(.vertical, Spacing.lg)
            .frame(maxWidth: Layout.readableWidth)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func pageRow(_ page: BotEditPage, title: String, value: String) -> some View {
        Button {
            path.append(page)
        } label: {
            HStack(spacing: Spacing.md) {
                Text(title)
                    .font(.hermesBody)
                    .foregroundStyle(.hermesInk)
                Spacer(minLength: Spacing.sm)
                Text(value)
                    .font(.hermesSubheadline)
                    .foregroundStyle(.hermesInkSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(systemName: "chevron.right")
                    .font(.hermesFootnote.weight(.semibold))
                    .foregroundStyle(.hermesInkTertiary)
            }
            .padding(.horizontal, Spacing.md)
            .frame(minHeight: Layout.minTapTarget + Spacing.xs)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    private func toolsLine(_ form: BotEditForm) -> String {
        let on = form.toolsets.filter(\.enabled).count
        if form.toolsets.isEmpty { return "None to choose" }
        return on == form.toolsets.count ? "All \(on) on" : "\(on) of \(form.toolsets.count) on"
    }

    private func binding(_ keyPath: WritableKeyPath<BotEditForm, String>) -> Binding<String> {
        Binding(get: { form?[keyPath: keyPath] ?? "" }, set: { form?[keyPath: keyPath] = $0 })
    }

    // MARK: Loading and saving

    private func load() async {
        if description.value == nil || form == nil { await store.reloadDescription(of: botName) }
        guard form == nil, let described = description.value else { return }
        let title = store.rosterEntry(for: botName)?.botTitle ?? store.bot(named: botName)?.botTitle
        form = BotEditForm(described: described, title: title)
        await followLaunch()
    }

    private func save() async {
        guard let form, !isSaving else { return }
        isSaving = true
        failure = nil
        defer { isSaving = false }
        do {
            switch try await store.saveEdits(of: botName, title: form.titleChange, change: form.configuration) {
            case .saved:
                dismiss()
            case .partly(let failed):
                failure = "Hermes didn’t accept the \(BotWording.list(failed, limit: 5)). Everything else was saved."
                self.form = form.saved()
            case .confirmModel(let message, let change, let failed):
                if !failed.isEmpty {
                    failure = "Hermes didn’t accept the \(BotWording.list(failed, limit: 5)). Everything else was saved."
                }
                self.form = form.saved(exceptModel: true)
                let model = change.model?.model ?? form.model
                modelQuestion = BotConfirmation(
                    title: "Use \(model)?", message: message, confirmTitle: "Use \(model)"
                ) { Task { await confirmModel(change) } }
            }
        } catch {
            failure = HermesError.wrap(error).localizedDescription
        }
    }

    private func confirmModel(_ change: BotConfiguration) async {
        isSaving = true
        defer { isSaving = false }
        do {
            if try await store.confirmModel(of: botName, change) {
                dismiss()
            } else {
                failure = "Hermes didn’t switch the model. The rest was saved."
            }
        } catch {
            failure = HermesError.wrap(error).localizedDescription
        }
    }

    private func followLaunch() async {
        guard !launchHandled, let launch else { return }
        launchHandled = true
        await BotsLaunch.settle()
        switch launch {
        case .models: path = [.model]
        case .skills: path = [.skills]
        case .tools: path = [.tools]
        case .confirmModel:
            // Only ever with canned data: it saves.
            #if DEBUG
            guard store.backend?.isSample == true else { return }
            form?.provider = BotsSampleBackend.expensiveModel.provider
            form?.model = BotsSampleBackend.expensiveModel.model
            await save()
            #endif
        case .runSave:
            form?.title = "Release captain"
            form?.description = "Reviews pull requests, explains failing builds and drafts the release notes every Friday."
            await save()
        default:
            break
        }
    }
}

/// The pages of the edit form.
enum BotEditPage: Hashable {
    case model, skills, tools
}

/// The edit form's fields, and what they were when it opened.
struct BotEditForm: Equatable {
    var title: String
    var description: String
    var provider: String
    var model: String
    var skills: [BotSkillSwitch]
    var toolsets: [BotToolsetSwitch]
    private var original: Snapshot

    private struct Snapshot: Equatable {
        var title: String
        var description: String
        var provider: String
        var model: String
        var skills: [BotSkillSwitch]
        var toolsets: [BotToolsetSwitch]
    }

    init(described: BotDescription, title: String?) {
        self.title = title ?? ""
        description = described.description ?? ""
        provider = described.provider ?? ""
        model = described.model ?? ""
        skills = described.skills.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        toolsets = described.toolsets
        original = Snapshot(title: self.title, description: description, provider: provider, model: model, skills: skills, toolsets: toolsets)
    }

    private var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedDescription: String { description.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var modelChanged: Bool {
        let provider = provider.trimmingCharacters(in: .whitespaces), model = model.trimmingCharacters(in: .whitespaces)
        return !provider.isEmpty && !model.isEmpty && (provider != original.provider || model != original.model)
    }

    var hasChanges: Bool { titleChange != nil || !configuration.isEmpty }

    /// Nil when the title is unchanged; `.some(nil)` clears it.
    var titleChange: String?? {
        guard trimmedTitle != original.title.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        return .some(trimmedTitle.isEmpty ? nil : trimmedTitle)
    }

    var configuration: BotConfiguration {
        var change = BotConfiguration()
        if trimmedDescription != original.description.trimmingCharacters(in: .whitespacesAndNewlines) { change.description = trimmedDescription }
        if modelChanged {
            change.model = (provider.trimmingCharacters(in: .whitespaces), model.trimmingCharacters(in: .whitespaces))
        }
        if skills != original.skills { change.disabledSkills = skills.filter { !$0.enabled }.map(\.name) }
        if toolsets != original.toolsets { change.enabledToolsets = BotConfiguration.toolsetPin(toolsets) }
        return change
    }

    /// The form after a save: what it shows now counts as what is on the Mac.
    func saved(exceptModel: Bool = false) -> BotEditForm {
        var copy = self
        copy.original = Snapshot(
            title: title, description: description, provider: exceptModel ? original.provider : provider,
            model: exceptModel ? original.model : model, skills: skills, toolsets: toolsets)
        return copy
    }
}

// MARK: - Pages

/// The models this Mac can run, by provider, as Hermes Desktop's picker lists
/// them (`model.options`). Typing one in is there for when the list is missing.
struct BotModelPicker: View {
    @Binding var form: BotEditForm

    @Environment(BotsStore.self) private var store
    @State private var isTyping = false

    var body: some View {
        Group {
            if let catalog = store.models.value, !catalog.providers.isEmpty, !isTyping {
                list(catalog)
            } else if store.models.value == nil, store.models.error == nil, !isTyping {
                LoadingView("Loading models…")
            } else {
                typed
            }
        }
        .hermesScreenBackground()
        .navigationTitle("Model")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if store.models.value?.providers.isEmpty == false {
                ToolbarItem(placement: .primaryAction) {
                    Button(isTyping ? "List" : "Type one") { isTyping.toggle() }
                }
            }
        }
        .task { if store.models.value == nil { await store.reloadModels() } }
    }

    private func list(_ catalog: BotModelCatalog) -> some View {
        List {
            ForEach(catalog.usableFirst) { provider in
                Section {
                    if !provider.isSetUp {
                        Text(provider.warning.map { "Not set up on this Mac: \($0)." } ?? "Not set up on this Mac yet.")
                            .font(.hermesFootnote)
                            .foregroundStyle(.hermesInkTertiary)
                            .hermesListRow()
                    }
                    ForEach(provider.models, id: \.self) { model in
                        Button {
                            form.provider = provider.slug
                            form.model = model
                        } label: {
                            HStack(spacing: Spacing.md) {
                                Text(model)
                                    .font(.hermesBody)
                                    .foregroundStyle(provider.isSetUp ? .hermesInk : .hermesInkTertiary)
                                    .lineLimit(2)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                if form.provider == provider.slug, form.model == model {
                                    Image(systemName: "checkmark")
                                        .font(.hermesBody.weight(.semibold))
                                        .foregroundStyle(.hermesAccent)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!provider.isSetUp)
                        .accessibilityAddTraits(form.provider == provider.slug && form.model == model ? .isSelected : [])
                        .hermesListRow()
                    }
                } header: {
                    SectionHeader(provider.name)
                }
            }
        }
        .hermesListStyle()
    }

    private var typed: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                if let error = store.models.error {
                    InlineBanner(.warning, "Couldn’t list the models", message: error.localizedDescription, actionTitle: "Try again") {
                        Task { await store.reloadModels() }
                    }
                }
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    SectionHeader("Provider")
                    TextField("openrouter", text: $form.provider)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.hermesBody)
                        .botField()
                }
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    SectionHeader("Model")
                    TextField("anthropic/claude-sonnet-4.5", text: $form.model)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.hermesBody)
                        .botField()
                }
                Text("Both are needed. Hermes checks the model when it is saved.")
                    .font(.hermesFootnote)
                    .foregroundStyle(.hermesInkTertiary)
            }
            .padding(Layout.screenMargin)
            .frame(maxWidth: Layout.readableWidth)
            .frame(maxWidth: .infinity)
        }
    }
}

/// Every skill the bot has installed, each with its switch.
struct BotSkillsPage: View {
    @Binding var form: BotEditForm
    @State private var query = ""

    private var shown: [Int] {
        form.skills.indices.filter { query.isEmpty || form.skills[$0].name.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        List {
            if form.skills.isEmpty {
                Text("This bot has no skills installed.")
                    .font(.hermesSubheadline)
                    .foregroundStyle(.hermesInkSecondary)
                    .hermesListRow()
            }
            ForEach(shown, id: \.self) { index in
                Toggle(isOn: $form.skills[index].enabled) {
                    Text(form.skills[index].name)
                        .font(.hermesBody)
                        .foregroundStyle(.hermesInk)
                }
                .tint(.hermesAccentFill)
                .hermesListRow()
            }
        }
        .hermesListStyle()
        .searchable(text: $query, prompt: "Find a skill")
        .hermesScreenBackground()
        .navigationTitle("Skills")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Turn all on") { setAll(true) }
                    Button("Turn all off") { setAll(false) }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("All skills")
                .disabled(form.skills.isEmpty)
            }
        }
    }

    private func setAll(_ enabled: Bool) {
        for index in shown { form.skills[index].enabled = enabled }
    }
}

/// The tool sets the bot may use. With every one on (or none), the bot follows
/// Hermes's own default list.
struct BotToolsPage: View {
    @Binding var form: BotEditForm

    var body: some View {
        List {
            if form.toolsets.isEmpty {
                Text("Hermes offered no tool sets to choose from.")
                    .font(.hermesSubheadline)
                    .foregroundStyle(.hermesInkSecondary)
                    .hermesListRow()
            }
            ForEach(form.toolsets.indices, id: \.self) { index in
                let toolset = form.toolsets[index]
                Toggle(isOn: $form.toolsets[index].enabled) {
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(toolset.label ?? toolset.name)
                            .font(.hermesBody)
                            .foregroundStyle(.hermesInk)
                        if let description = BotWording.clean(toolset.description) {
                            Text(description)
                                .font(.hermesFootnote)
                                .foregroundStyle(.hermesInkSecondary)
                        }
                        if toolset.toolCount > 0 {
                            Text(toolset.toolCount == 1 ? "1 tool" : "\(toolset.toolCount) tools")
                                .font(.hermesFootnote)
                                .foregroundStyle(.hermesInkTertiary)
                        }
                    }
                }
                .tint(.hermesAccentFill)
                .hermesListRow()
            }
            if !form.toolsets.isEmpty {
                Text("With all of them on, the bot uses Hermes’s default tools, including ones added later.")
                    .font(.hermesFootnote)
                    .foregroundStyle(.hermesInkTertiary)
                    .hermesListRow()
                    .listRowSeparator(.hidden)
            }
        }
        .hermesListStyle()
        .hermesScreenBackground()
        .navigationTitle("Tools")
        .navigationBarTitleDisplayMode(.inline)
    }
}

extension View {
    /// A text field in the Bots tab's forms: on a sunken, rounded ground.
    func botField() -> some View {
        foregroundStyle(.hermesInk)
            .padding(Spacing.md)
            .background(.hermesSurfaceSunken, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    }
}

#if DEBUG
#Preview("Edit bot") {
    BotEditSheet(botName: "workshop")
        .environment(BotsSample.store(.several))
        .environment(AppModel.preview(status: .connected))
}
#endif
