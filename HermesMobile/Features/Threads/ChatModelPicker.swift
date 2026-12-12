import HermesKit
import SwiftUI

/// The models this thread can switch to, by provider, as Hermes Desktop's model
/// menu lists them. Picking one switches this thread only; the bot's default
/// stays as it is (that is changed from the Bots tab).
struct ChatModelPicker: View {
    let chat: ChatSession
    /// The model the thread runs on now, as far as the phone knows.
    let current: String?
    /// Called once a switch has gone through (or been queued behind a running turn).
    let finished: (ModelSwitchOutcome) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var catalog: BotModelCatalog?
    @State private var loadError: HermesError?
    @State private var switchError: HermesError?
    @State private var query = ""
    @State private var switching: ModelChoice?
    @State private var confirmation: PendingConfirmation?

    var body: some View {
        NavigationStack {
            content
                .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find a model")
                .hermesScreenBackground()
                .navigationTitle("Model")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") { dismiss() }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            Task { await load(refresh: true) }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .accessibilityLabel("Refresh models")
                        .disabled(catalog == nil && loadError == nil)
                    }
                }
        }
        .task { await load(refresh: false) }
        .alert(
            "Switch model?", isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }),
            presenting: confirmation
        ) { pending in
            Button("Cancel", role: .cancel) {}
            Button("Switch anyway") { pick(pending.choice, confirmed: true) }
        } message: { pending in
            Text(pending.message)
        }
    }

    @ViewBuilder private var content: some View {
        if let catalog {
            list(catalog)
        } else if let loadError {
            ErrorStateView(error: loadError, title: "Couldn’t list the models") { Task { await load(refresh: false) } }
        } else {
            LoadingView("Loading models…")
        }
    }

    private func list(_ catalog: BotModelCatalog) -> some View {
        let providers = filtered(catalog)
        return List {
            if let switchError {
                InlineBanner(.error, "Couldn’t switch models", message: switchError.localizedDescription)
                    .hermesListRow()
            }
            if providers.isEmpty {
                Text(query.isEmpty ? "This Mac has no models set up yet." : "No models match “\(query)”.")
                    .font(.hermesFootnote)
                    .foregroundStyle(.hermesInkTertiary)
                    .hermesListRow()
            }
            ForEach(providers) { provider in
                Section {
                    ForEach(provider.models, id: \.self) { model in
                        row(ModelChoice(provider: provider.slug, model: model), isSetUp: provider.isSetUp, catalog: catalog)
                    }
                } header: {
                    SectionHeader(provider.name)
                }
            }
        }
        .hermesListStyle()
        .disabled(switching != nil)
    }

    private func row(_ choice: ModelChoice, isSetUp: Bool, catalog: BotModelCatalog) -> some View {
        let isCurrent = Self.matches(choice, current: current ?? catalog.currentModel, provider: catalog.currentProvider)
        return Button {
            if !isCurrent { pick(choice, confirmed: false) }
        } label: {
            HStack(spacing: Spacing.md) {
                Text(choice.model)
                    .font(.hermesBody)
                    .foregroundStyle(isSetUp ? .hermesInk : .hermesInkTertiary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if switching == choice {
                    ProgressView()
                } else if isCurrent {
                    Image(systemName: "checkmark")
                        .font(.hermesBody.weight(.semibold))
                        .foregroundStyle(.hermesAccent)
                }
            }
            .frame(minHeight: Layout.minTapTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isSetUp)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
        .hermesListRow()
    }

    private func filtered(_ catalog: BotModelCatalog) -> [BotModelProvider] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return catalog.usableFirst.compactMap { provider in
            var provider = provider
            if !needle.isEmpty, !provider.name.lowercased().contains(needle) {
                provider.models = provider.models.filter { $0.lowercased().contains(needle) }
            }
            return provider.models.isEmpty ? nil : provider
        }
    }

    /// A thread's model is reported bare or as `vendor/model`; either way it is this row.
    static func matches(_ choice: ModelChoice, current: String?, provider: String?) -> Bool {
        guard let current = current?.lowercased(), !current.isEmpty else { return false }
        let model = choice.model.lowercased()
        if model == current { return provider == nil || provider == choice.provider }
        return model.split(separator: "/").last.map(String.init) == current.split(separator: "/").last.map(String.init)
            && provider == choice.provider
    }

    private func load(refresh: Bool) async {
        if refresh { catalog = nil }
        loadError = nil
        do {
            catalog = try await chat.modelCatalog(refresh: refresh)
        } catch {
            loadError = HermesError.wrap(error)
        }
    }

    private func pick(_ choice: ModelChoice, confirmed: Bool) {
        switching = choice
        switchError = nil
        Task {
            defer { switching = nil }
            do {
                let outcome = try await chat.switchModel(to: choice, confirmed: confirmed)
                if case .needsConfirmation(let message) = outcome {
                    confirmation = PendingConfirmation(choice: choice, message: message)
                    return
                }
                finished(outcome)
                dismiss()
            } catch {
                switchError = HermesError.wrap(error)
            }
        }
    }

    private struct PendingConfirmation: Hashable {
        var choice: ModelChoice
        var message: String
    }
}

extension String {
    /// `anthropic/claude-sonnet-4.5` → `claude-sonnet-4.5`, for tight spaces.
    var shortModelName: String {
        split(separator: "/").last.map(String.init) ?? self
    }
}
