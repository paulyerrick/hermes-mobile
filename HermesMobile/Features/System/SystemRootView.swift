import HermesKit
import SwiftUI

/// The screens the System tab opens.
nonisolated enum SystemRoute: Hashable, Sendable {
    case usage
    /// Open on a particular log, or on the first one that has anything in it.
    case logs(LogFile?)
    case machine

    /// The row of the root that leads to a screen, whichever log it opens on.
    enum Entry: Hashable, Sendable {
        case usage, logs, machine
    }

    var entry: Entry {
        switch self {
        case .usage: .usage
        case .logs: .logs
        case .machine: .machine
        }
    }
}

/// The screen that is open: over the root when the tab is one stack, beside it
/// when the tab shows two columns.
nonisolated struct SystemOpenScreen: Hashable, Sendable {
    var route: SystemRoute
    /// Moves when a screen is asked for afresh while it may already be open (a
    /// verdict's "Open the errors log" while Logs is showing another log), so it
    /// starts over on what was asked for instead of staying as it was.
    var request = 0
}

/// Root of the System tab: is Hermes OK, and if not, what is wrong and what to do.
///
/// A verdict in words first, then one line per part of the install, the ways to
/// dig deeper (usage, logs, the Mac), and the facts that rarely change. It reloads
/// on pull to refresh, when the connection comes back, when Hermes says a channel
/// changed, and every 30 seconds while it is on screen.
///
/// What is open is one piece of state, `opened`, owned here. Every way in sets
/// it (a row, a verdict's button, a launch route) and the one
/// `navigationDestination(item:)` shows it: pushed when the tab is one stack,
/// in the detail column when it shows two. Because nothing else navigates, the
/// root always knows which row to mark, and closing or opening the device
/// carries the open screen across with its own state.
struct SystemRootView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.showsDetailColumn) private var showsDetailColumn

    @State private var snapshot: Loader<SystemSnapshot>
    @State private var opened: SystemOpenScreen?
    @State private var scrollPosition = ScrollPosition()

    init() {
        _snapshot = State(initialValue: Loader())
        #if DEBUG
        // A launch route is where the tab starts, so it is the state's first value,
        // not a change made as the root appears. Set from `.task` or `onAppear`, it
        // works in one stack but is lost in two columns: while the split view is
        // still putting its columns up, SwiftUI hands the detail column back to its
        // placeholder and clears the binding (sometimes leaving the screen's title
        // over the placeholder). A change made any later, as a tap is, holds.
        _opened = State(initialValue: SystemDebug.initialRoute.map { SystemOpenScreen(route: $0) })
        #endif
    }

    /// Starts with a snapshot already loaded, for previews.
    init(showing initial: SystemSnapshot) {
        _snapshot = State(initialValue: Loader(initial))
    }

    private static let refreshInterval: Duration = .seconds(30)

    /// Everything that should restart the refresh loop when it changes.
    private struct RefreshTrigger: Hashable {
        var isConnected: Bool
        var channelChanges: Int
        var isActive: Bool
    }

    private var macName: String { SystemNames.mac(app) }

    var body: some View {
        // One scroll view for every state, laid out by hand rather than with
        // `LoaderView`: the Macs section (switching, adding and removing Macs) has to stay
        // reachable when the Mac is not, and the failed-refresh banner sits in the
        // content, under the large title, instead of in a top inset.
        ScrollView {
            SystemScreenColumn(spacing: Spacing.xl, topPadding: Spacing.sm) {
                if let value = snapshot.value {
                    loaded(value)
                } else if let error = snapshot.error {
                    SystemUnreachableVerdict(error: error, macName: macName, isRetrying: snapshot.isLoading) {
                        Task { await retry() }
                    }
                } else {
                    SystemVerdictHeadline(mark: .progress, title: "Checking on \(SystemNames.agent(app))…") { EmptyView() }
                }
                connectionSummary
            }
        }
        .background(alignment: .top) {
            PortalHeroBanner(artwork: .veil, height: 112)
        }
        .scrollPosition($scrollPosition)
        .refreshable { await retry() }
        .hermesScreenBackground()
        .navigationTitle("System")
        .navigationDestination(item: $opened) { screen in
            // Its own identity, so opening another screen (or the same one afresh)
            // never inherits the state of the one it replaces in the detail column.
            destination(screen.route)
                .id(screen)
        }
        .task(id: RefreshTrigger(
            isConnected: app.isConnected, channelChanges: app.changes(.platforms), isActive: scenePhase == .active)
        ) {
            await keepFresh()
        }
        // The detail column's first view reads the same snapshot (two columns only).
        .onAppear { SystemColumns.shared.show(snapshot) }
        .onDisappear { SystemColumns.shared.forget(snapshot) }
        .systemDebugScroll($scrollPosition, isReady: snapshot.value != nil)
        #if DEBUG
        .onAppear { followDebugRoute() }
        #endif
    }

    /// The paired Macs: which is in use, and the ways to add, switch and remove
    /// one. The showcase set has a Mac of its own to describe.
    @ViewBuilder private var connectionSummary: some View {
        #if DEBUG
        if SystemDebug.isShowcase {
            SystemShowcaseConnection()
        } else {
            ConnectionSummaryView()
        }
        #else
        ConnectionSummaryView()
        #endif
    }

    // MARK: Loaded

    @ViewBuilder
    private func loaded(_ value: SystemSnapshot) -> some View {
        let health = SystemHealth(value)

        VStack(alignment: .leading, spacing: Spacing.lg) {
            if let error = snapshot.error {
                // The same notice `LoaderView` gives every other screen when a refresh fails.
                InlineBanner(
                    .warning, "Showing what was loaded earlier", message: error.localizedDescription,
                    actionTitle: "Try again"
                ) {
                    Task { await retry() }
                }
            }
            SystemVerdictView(
                health: health, macName: macName, checkedAt: snapshot.loadedAt, isStale: snapshot.error != nil
            ) { remedy in
                act(on: remedy)
            }
        }

        SystemSection(snapshot.error == nil ? "Status" : "Last known status", compactRows: true) {
            ForEach(health.lines) { line in
                SystemStatusRow(name: line.name, status: line.status, words: line.words)
            }
            if value.update?.updateAvailable == true {
                // Said here too, where it is seen at a glance; the Version section
                // further down has what to do about it.
                SystemStatusRow(name: "Updates", status: .idle, words: "Newer version available")
            }
        }

        SystemSection("Details", tappableRows: true) {
            // Beside the detail column the week's numbers are one glance away
            // (its first view opens on them), so the row only says what it leads to.
            entry(.usage, symbol: "chart.bar", title: "Usage", detail: Self.usageSummary(showsDetailColumn ? nil : value.week))
            entry(.logs(nil), symbol: "text.alignleft", title: "Logs", detail: "Recent activity, warnings and errors")
            entry(.machine, symbol: "desktopcomputer", title: "This machine", detail: Self.machineSummary(value.machine))
        }

        if let model = value.model, !model.model.isEmpty {
            SystemSection("Model") {
                KeyValueRow("Model", value: model.model)
                if !model.provider.isEmpty {
                    KeyValueRow("Provider", value: model.provider)
                }
                if let context = model.effectiveContextLength ?? model.autoContextLength, context > 0 {
                    KeyValueRow("Context size", value: SystemFormat.tokens(context))
                }
            }
        }

        versionSection(value)
    }

    @ViewBuilder
    private func versionSection(_ value: SystemSnapshot) -> some View {
        let version = value.status.version.isEmpty ? (value.update?.currentVersion ?? app.hermesVersion) : value.status.version
        if version != nil || value.update != nil {
            SystemSection("Version") {
                if let version {
                    KeyValueRow("Hermes", value: version)
                }
                if let update = value.update {
                    if update.updateAvailable {
                        SystemUpdateNotice(update: update)
                    } else {
                        KeyValueRow("Updates") { StatusDot(.ok, label: "Up to date") }
                    }
                }
            }
        }
    }

    /// A row that opens one of the tab's screens. Marked while that screen is the
    /// one beside it (two columns only; in one stack the root is covered by then).
    private func entry(_ route: SystemRoute, symbol: String, title: String, detail: String) -> some View {
        Button {
            open(route)
        } label: {
            SystemLinkLabel(symbol: symbol, title: title, detail: detail)
        }
        .buttonStyle(.plain)
        .hermesSelectedRow(opened?.route.entry == route.entry)
    }

    @ViewBuilder
    private func destination(_ route: SystemRoute) -> some View {
        switch route {
        case .usage: SystemUsageView()
        case .logs(let file): SystemLogsView(opening: file)
        case .machine: SystemMachineView(showing: snapshot.value?.machine)
        }
    }

    // MARK: Words for the links

    private static func usageSummary(_ week: UsageTotals?) -> String {
        guard let week else { return "Tokens and estimated cost" }
        let tokens = "\(SystemFormat.tokens(week.inputTokens + week.outputTokens)) in the last 7 days"
        guard week.estimatedCost > 0 else { return tokens }
        let cost = SystemFormat.cost(week.estimatedCost)
        // "about" stays with its amount when the line wraps.
        return week.estimatedCost < 0.01 ? "\(tokens), \(cost)" : "\(tokens), about\u{00A0}\(cost)"
    }

    private static func machineSummary(_ machine: SystemStats?) -> String {
        let uptime = machine?.uptimeSeconds.map { "up \(SystemFormat.uptime(seconds: $0, units: 1).lowercased())" }
        let parts = [machine?.hostname, uptime].compactMap(\.self)
        return parts.isEmpty ? "Memory, disk and uptime" : parts.joined(separator: ", ")
    }

    // MARK: Actions

    /// Opens a screen from its row. The row of the screen already open changes
    /// nothing, so what was set there (a period, a filter) stays as it is.
    private func open(_ route: SystemRoute) {
        guard opened?.route.entry != route.entry else { return }
        opened = SystemOpenScreen(route: route)
    }

    private func act(on remedy: SystemHealth.Issue.Remedy) {
        switch remedy {
        case .openBots:
            app.selectedTab = .bots
        case .openLog(let file):
            // Asked for by name, so it opens on that log even when Logs is already
            // showing a different one beside the root.
            opened = SystemOpenScreen(route: .logs(file), request: (opened?.request ?? 0) + 1)
        }
    }

    // MARK: Loading

    /// Loads now, then again every 30 seconds until the screen goes away or the trigger changes.
    private func keepFresh() async {
        guard scenePhase == .active else { return }
        await reload()
        while !Task.isCancelled {
            try? await Task.sleep(for: Self.refreshInterval)
            guard !Task.isCancelled else { return }
            await reload()
        }
    }

    private func retry() async {
        if !app.isConnected { app.retryConnection() }
        await reload(refreshEverything: true)
    }

    private func reload(refreshEverything: Bool = false) async {
        #if DEBUG
        if let sample = SystemDebug.rootSample {
            await loadSample(sample)
            return
        }
        #endif
        guard let client = app.client else { return }
        let previous = snapshot.value
        await snapshot.load {
            try await SystemSnapshot.load(from: client, previous: previous, refreshEverything: refreshEverything)
        }
    }

    #if DEBUG
    private static var didFollowDebugRoute = false

    /// `…/then/…`: a few seconds after launch, changes what is open the way a tap
    /// would (another row, a verdict's button, Back). Not tied to this view being
    /// on screen: in one stack the root is covered by then.
    private func followDebugRoute() {
        let next = SystemDebug.followUp
        guard next.isAsked, !Self.didFollowDebugRoute else { return }
        Self.didFollowDebugRoute = true
        Task {
            try? await Task.sleep(for: .seconds(3))
            guard let route = next.route else {
                opened = nil
                return
            }
            if case .logs(let file?) = route, opened?.route.entry == .logs {
                // A named log while Logs is open is what a verdict's button asks for.
                act(on: .openLog(file))
            } else {
                open(route)
            }
        }
    }

    private func loadSample(_ name: String) async {
        let failure = HermesError.unreachable("Could not connect to the server.")
        switch name {
        case "unreachable":
            await snapshot.load { throw failure }
        case "stale":
            if snapshot.value == nil { snapshot.set(SystemSamples.healthy) }
            await snapshot.load { throw failure }
        default:
            await snapshot.load { SystemSamples.snapshot(named: name) }
        }
    }
    #endif
}

/// Shown in place of "Up to date": a newer Hermes exists, and the command that installs it.
/// The phone never installs updates itself.
private struct SystemUpdateNotice: View {
    let update: UpdateCheck

    private var message: String {
        let behind = update.behind > 0
            ? "This Mac is \(SystemFormat.counted(update.behind, "change", "changes")) behind the latest version. " : ""
        return behind + (update.updateCommand == nil ? "Update Hermes on the Mac to get it." : "To update, run this on the Mac:")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            InlineBanner(.info, "A newer Hermes is available", message: message)
            if let command = update.updateCommand {
                MonoBlock(command)
            }
        }
    }
}

#if DEBUG
#Preview("System, healthy") {
    NavigationStack { SystemRootView(showing: SystemSamples.healthy) }
        .environment(AppModel.preview(status: .connected))
        .tint(.hermesAccent)
}

#Preview("System, degraded with an update") {
    NavigationStack { SystemRootView(showing: SystemSamples.degraded) }
        .environment(AppModel.preview(status: .connected))
        .tint(.hermesAccent)
}

#Preview("System, service stopped") {
    NavigationStack { SystemRootView(showing: SystemSamples.stopped) }
        .environment(AppModel.preview(status: .connected))
        .tint(.hermesAccent)
}

#Preview("System, first load") {
    NavigationStack { SystemRootView() }
        .environment(AppModel.preview(status: .offline(reason: nil)))
        .tint(.hermesAccent)
}
#endif
