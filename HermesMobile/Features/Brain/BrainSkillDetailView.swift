import HermesKit
import SwiftUI

/// One skill: what it is, where it came from, how much it is used, and the
/// instructions Hermes follows when it uses it.
struct BrainSkillDetailView: View {
    let model: BrainModel
    let name: String

    @Environment(AppModel.self) private var app
    @State private var file = Loader<BrainSkillFile>()

    var body: some View {
        content
            .brainNotice(model)
            #if DEBUG
            .brainFrameMeter()
            #endif
            .navigationTitle("Skill")
            .navigationBarTitleDisplayMode(.inline)
            .task(id: app.changes(.skills)) { await reload() }
    }

    @ViewBuilder private var content: some View {
        #if DEBUG
        if BrainLaunch.current.wantsBottom {
            // `skill/<name>/bottom`: jump to the end of the file, to check a very long one renders all the way down.
            ScrollViewReader { proxy in
                list.task(id: file.value?.pieces.count) {
                    guard file.value != nil else { return }
                    try? await Task.sleep(for: .milliseconds(600))
                    proxy.scrollTo(Self.endID, anchor: .bottom)
                }
            }
        } else {
            list
        }
        #else
        list
        #endif
    }

    private var list: some View {
        let entry = model.skillEntry(named: name)
        let document = file.value?.document

        return List {
            header(entry: entry, document: document)
                .brainPlainRow(top: Spacing.lg, bottom: Spacing.lg)

            if let entry {
                Section {
                    BrainListHeader("About this skill")
                    Group {
                        KeyValueRow("Used", value: usedValue(entry.skill.usage))
                        KeyValueRow("State") { stateValue(entry) }
                        if let category = entry.skill.category {
                            KeyValueRow("Category", value: BrainNaming.categoryTitle(category))
                        }
                        switchRow(entry)
                    }
                    .hermesListRow()
                }
            }

            if let fields = document?.readableFields.filter({ $0.key != "Description" }), !fields.isEmpty {
                Section {
                    BrainListHeader("From the skill’s file")
                    ForEach(fields) { field in
                        KeyValueRow(field.key, value: field.value, monospaced: field.key == "Name")
                    }
                    .hermesListRow()
                }
            }

            Section {
                BrainListHeader("Instructions")
                instructions
            }

            // Room under the last line, clear of the tab bar.
            Color.clear
                .frame(height: 1)
                .brainPlainRow(top: 0, bottom: Spacing.lg)
                .id(Self.endID)
        }
        .hermesListStyle()
        .brainDetailColumn()
        .refreshable { await reload() }
    }

    private static let endID = "brain-skill-end"

    // MARK: Pieces

    private func header(entry: BrainSkillEntry?, document: BrainSkillDocument?) -> some View {
        let origin = entry?.origin
        let description = Self.oneParagraph(document?.value("description") ?? "").nonEmptyOr(entry?.summary ?? "")
        return VStack(alignment: .leading, spacing: Spacing.sm) {
            Text(BrainNaming.readable(name))
                .font(.hermesTitle)
                .foregroundStyle(.hermesInk)
            if let origin, origin.isLearned {
                BrainOriginMark(origin: origin)
            }
            if !description.isEmpty {
                Text(description)
                    .font(.hermesBody)
                    .foregroundStyle(.hermesInkSecondary)
                    .lineSpacing(Spacing.xxs)
                    .textSelection(.enabled)
            }
            if let origin {
                Text(origin.sentence(agentName: model.agentName(app)))
                    .font(.hermesFootnote)
                    .foregroundStyle(.hermesInkTertiary)
                    .padding(.top, Spacing.xs)
            }
        }
        .frame(maxWidth: Layout.readableWidth, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func usedValue(_ count: Int) -> String {
        switch count {
        case ..<1: "Never"
        case 1: "Once"
        case 2: "Twice"
        default: "\(count.formatted()) times"
        }
    }

    @ViewBuilder
    private func stateValue(_ entry: BrainSkillEntry) -> some View {
        if !entry.skill.enabled {
            StatusDot(.idle, label: "Switched off")
        } else if entry.isStale {
            StatusDot(.warn, label: "Not used lately")
        } else if entry.state == "active" {
            StatusDot(.ok, label: "Active")
        } else {
            StatusDot(.ok, label: "On")
        }
    }

    private func switchRow(_ entry: BrainSkillEntry) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(spacing: Spacing.md) {
                Text("Turned on")
                    .font(.hermesSubheadline)
                    .foregroundStyle(.hermesInkSecondary)
                    .accessibilityHidden(true)
                Spacer(minLength: Spacing.sm)
                BrainSkillSwitch(model: model, entry: entry)
            }
            if entry.skill.locked {
                Label("Locked on the Mac to keep it from changing. Unlock it there to switch it from here.", systemImage: "lock.fill")
                    .labelStyle(BrainTightLabelStyle())
                    .font(.hermesFootnote)
                    .foregroundStyle(.hermesInkTertiary)
            } else if !entry.skill.enabled {
                Text("\(model.agentName(app)) won’t use this skill until it is switched back on.")
                    .font(.hermesFootnote)
                    .foregroundStyle(.hermesInkTertiary)
            }
        }
    }

    @ViewBuilder private var instructions: some View {
        if let loaded = file.value {
            if loaded.pieces.isEmpty {
                Text("This skill’s file has no instructions in it.")
                    .font(.hermesCallout)
                    .foregroundStyle(.hermesInkSecondary)
                    .brainPlainRow(top: Spacing.xs, bottom: Spacing.md)
            }
            // One row per piece: a long file is laid out as it scrolls into view.
            ForEach(Array(loaded.pieces.enumerated()), id: \.offset) { _, piece in
                MarkdownText(piece)
                    .frame(maxWidth: Layout.readableWidth, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .brainPlainRow(top: Spacing.sm, bottom: Spacing.sm)
            }
        } else if let error = file.error {
            InlineBanner(
                .warning, "Couldn’t show the instructions", message: Self.fileProblem(error), actionTitle: "Try again"
            ) { Task { await loadFile() } }
            .brainPlainRow(top: Spacing.xs, bottom: Spacing.md)
        } else {
            HStack(spacing: Spacing.sm) {
                ProgressView()
                Text("Loading instructions…")
                    .font(.hermesFootnote)
                    .foregroundStyle(.hermesInkSecondary)
            }
            .brainPlainRow(top: Spacing.xs, bottom: Spacing.md)
        }
    }

    // MARK: Loading

    private func reload() async {
        model.connect(app.client)
        async let lists: Void = loadListsIfMissing()
        async let file: Void = loadFile()
        _ = await (lists, file)
    }

    /// The root keeps the lists fresh; this covers arriving here before it has loaded them.
    private func loadListsIfMissing() async {
        if model.skills.value == nil { await model.reloadSkills() }
        if model.graph.value == nil { await model.reloadGraph() }
    }

    private func loadFile() async {
        await file.load {
            let content = try await model.skillFile(named: name)
            return await BrainSkillFile.read(content)
        }
    }

    /// A skill that is only a link into another folder is listed, but Hermes answers 404 for its file.
    private static func fileProblem(_ error: HermesError) -> String {
        if case .http(404, _) = error {
            return "Hermes lists this skill but couldn’t open its file. That happens when a skill is linked in from another folder on your Mac."
        }
        return error.localizedDescription
    }

    private static func oneParagraph(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

/// A skill's file, parsed and cut into pieces off the main thread.
nonisolated struct BrainSkillFile: Sendable {
    var document: BrainSkillDocument
    var pieces: [String]

    @concurrent
    static func read(_ content: String) async -> BrainSkillFile {
        let document = BrainSkillDocument(content)
        return BrainSkillFile(document: document, pieces: BrainSkillDocument.pieces(of: document.body))
    }
}

private extension String {
    func nonEmptyOr(_ fallback: String) -> String {
        isEmpty ? fallback : self
    }
}

#if DEBUG
#Preview("A self-taught skill") {
    let model = BrainModel(source: .sample(.full))
    return NavigationStack { BrainSkillDetailView(model: model, name: "morning-briefing") }
        .environment(AppModel.preview(status: .connected))
        .tint(.hermesAccent)
}

#Preview("A locked skill") {
    let model = BrainModel(source: .sample(.full))
    return NavigationStack { BrainSkillDetailView(model: model, name: "hermes-agent") }
        .environment(AppModel.preview(status: .connected))
        .tint(.hermesAccent)
}

#Preview("A very long skill") {
    let model = BrainModel(source: .sample(.full))
    return NavigationStack { BrainSkillDetailView(model: model, name: "research-notes") }
        .environment(AppModel.preview(status: .connected))
        .tint(.hermesAccent)
}
#endif
