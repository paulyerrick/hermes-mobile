import HermesKit
import SwiftUI

/// The outside tools Hermes can reach (its MCP servers), each with a switch,
/// and below them where its memory is kept.
struct BrainConnectionsView: View {
    let model: BrainModel
    private let asking: String?

    @Environment(AppModel.self) private var app
    /// The switch the owner flipped and has not yet confirmed.
    @State private var pending: BrainConnectionChange?
    @State private var didAsk = false

    init(model: BrainModel, asking: String? = nil) {
        self.model = model
        self.asking = asking
    }

    var body: some View {
        LoaderView(model.connections, loadingLabel: "Loading connections…", retry: reload) { connections in
            List {
                Text("Tools outside \(model.agentName(app)) that it can call on, set up on your Mac as MCP servers.")
                    .font(.hermesCallout)
                    .foregroundStyle(.hermesInkSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .brainPlainRow(top: Spacing.sm, bottom: Spacing.sm)

                Section {
                    BrainListHeader("Outside tools", count: connections.servers.isEmpty ? nil : connections.servers.count)
                    if connections.servers.isEmpty {
                        Text("No outside tools yet. When you add an MCP server to \(model.agentName(app)) on your Mac, it appears here with a switch.")
                            .font(.hermesCallout)
                            .foregroundStyle(.hermesInkSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .brainPlainRow(top: Spacing.xs, bottom: Spacing.lg)
                    }
                    ForEach(connections.servers) { server in
                        BrainConnectionRow(model: model, server: server, agentName: model.agentName(app), pending: $pending)
                    }
                    .hermesListRow()
                }

                Section {
                    BrainListHeader("Where memory is kept")
                    if let memory = connections.memory {
                        Group {
                            KeyValueRow("Kept in", value: Self.providerName(memory))
                            KeyValueRow("About you", value: BrainConnectionRoute.fileSize(memory.userBytes))
                            KeyValueRow("\(model.agentName(app))’s notes", value: BrainConnectionRoute.fileSize(memory.memoryBytes))
                        }
                        .hermesListRow()
                        BrainFootnote(Self.storageNote(memory, agentName: model.agentName(app)))
                    } else {
                        Text("Couldn’t load where memory is kept. Pull down to try again.")
                            .font(.hermesCallout)
                            .foregroundStyle(.hermesInkSecondary)
                            .brainPlainRow(top: Spacing.xs, bottom: Spacing.lg)
                    }
                }
            }
            .hermesListStyle()
            .brainDetailColumn()
            .refreshable { await reload() }
        }
        .hermesScreenBackground()
        .brainNotice(model)
        .navigationTitle("Connections")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: app.changes(.skills)) {
            await reload()
            askIfAsked()
        }
    }

    private func reload() async {
        model.connect(app.client)
        await model.reloadConnections()
    }

    /// Presents the confirmation for the connection a route named.
    private func askIfAsked() {
        guard !didAsk, let asking, let server = model.connections.value?.servers.first(where: { $0.name == asking }) else { return }
        didAsk = true
        let change = BrainConnectionChange(name: server.name, enabled: !model.serverIsOn(server))
        #if DEBUG
        // Sample data only: carry the switch through, to watch it settle or roll back.
        if model.isSample, BrainLaunch.current.confirms {
            model.setServer(change.name, enabled: change.enabled)
            return
        }
        #endif
        pending = change
    }

    private static func providerName(_ memory: MemorySummary) -> String {
        let provider = memory.activeProvider.trimmingCharacters(in: .whitespaces)
        return provider.isEmpty ? "Built in" : BrainNaming.readable(provider)
    }

    private static func storageNote(_ memory: MemorySummary, agentName: String) -> String {
        memory.activeProvider.trimmingCharacters(in: .whitespaces).isEmpty
            ? "\(agentName) keeps what it knows in two text files on your Mac: one about you, one of its own notes."
            : "\(agentName) is using \(providerName(memory)) for memory. The two built-in files are still kept on your Mac."
    }
}

/// A switch flipped but not yet confirmed.
nonisolated struct BrainConnectionChange: Hashable, Sendable {
    var name: String
    var enabled: Bool
}

/// One outside tool: its name, how Hermes reaches it, whether it is on, and its switch.
private struct BrainConnectionRow: View {
    let model: BrainModel
    let server: MCPServer
    let agentName: String
    @Binding var pending: BrainConnectionChange?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var title: String { BrainNaming.readable(server.name) }
    private var isChanging: Bool { model.serverSwitches[server.name] != nil }

    var body: some View {
        let isOn = model.serverIsOn(server)
        let route = BrainConnectionRoute(server)
        // At the largest text sizes the switch drops under the words instead of squeezing them.
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.md))
            : AnyLayout(HStackLayout(alignment: .center, spacing: Spacing.md))

        layout {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(title)
                    .font(.hermesHeadline)
                    .foregroundStyle(isOn ? .hermesInk : .hermesInkSecondary)
                if let target = route.target {
                    Text(target)
                        .font(.hermesMonoSmall)
                        .foregroundStyle(.hermesInkSecondary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
                        .truncationMode(.middle)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Spacing.sm) { status(isOn: isOn, route: route) }
                    VStack(alignment: .leading, spacing: Spacing.xxs) { status(isOn: isOn, route: route) }
                }
                if let plugin = server.plugin {
                    Text("Added by the \(BrainNaming.readable(plugin)) plugin")
                        .font(.hermesFootnote)
                        .foregroundStyle(.hermesInkTertiary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)

            Toggle(
                "Turn \(title) on or off",
                isOn: Binding(
                    get: { isOn },
                    // The switch only asks; it moves once the owner confirms.
                    set: { pending = BrainConnectionChange(name: server.name, enabled: $0) }
                )
            )
            .labelsHidden()
            .tint(.hermesAccentFill)
            .disabled(isChanging)
            .accessibilityLabel(title)
            .accessibilityValue(isOn ? "On" : "Off")
            .confirmationDialog(
                pending?.enabled == true ? "Turn on \(title)?" : "Turn off \(title)?",
                isPresented: Binding(get: { pending?.name == server.name }, set: { if !$0 { pending = nil } }),
                titleVisibility: .visible,
                presenting: pending
            ) { change in
                if change.enabled {
                    Button("Turn on") { model.setServer(change.name, enabled: true) }
                } else {
                    Button("Turn off", role: .destructive) { model.setServer(change.name, enabled: false) }
                }
                Button("Cancel", role: .cancel) {}
            } message: { change in
                Text(change.enabled
                    ? "\(agentName) will be able to use \(title)’s tools in new threads, and its bots will pick it up the next time they start."
                    : "\(agentName) will stop using \(title)’s tools in new threads, and its bots will drop it the next time they start.")
            }
        }
    }

    @ViewBuilder
    private func status(isOn: Bool, route: BrainConnectionRoute) -> some View {
        StatusDot(isOn ? .ok : .idle, label: isChanging ? (isOn ? "Turning on…" : "Turning off…") : (isOn ? "On" : "Off"))
        Text(([route.kind] + [BrainConnectionRoute.signIn(server.auth)].compactMap { $0 }).joined(separator: " · "))
            .font(.hermesFootnote)
            .foregroundStyle(.hermesInkTertiary)
    }
}

#if DEBUG
#Preview("Connections") {
    let model = BrainModel(source: .sample(.full))
    return NavigationStack { BrainConnectionsView(model: model) }
        .environment(AppModel.preview(status: .connected))
        .tint(.hermesAccent)
}

#Preview("Connections, none") {
    let model = BrainModel(source: .sample(.empty))
    return NavigationStack { BrainConnectionsView(model: model) }
        .environment(AppModel.preview(status: .connected))
        .tint(.hermesAccent)
}
#endif
