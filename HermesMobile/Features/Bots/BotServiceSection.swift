import HermesKit
import SwiftUI

/// A bot's background service: whether it is running, in words, with Start,
/// Stop and Restart, and whatever the last action came to.
///
/// The same piece sits on the root (when there is one bot), on the bot's
/// detail, and, reduced to Restart, on a channel's detail. All three read one
/// `BotServiceController`, so progress started on one is visible on the others,
/// and a question asked on one is put again by another if the first leaves the
/// screen (the device opening or closing moves the controls between columns).
struct BotServiceSection: View {
    nonisolated enum Style: Sendable {
        /// Status, Start / Stop / Restart.
        case full
        /// Just the Restart action and its progress, for a screen about something else.
        case restartOnly
    }

    let bot: BotProfile
    /// Which screen this copy is on, so a launch route meant for another is left alone.
    let screen: BotsLaunch.Screen
    var style: Style = .full

    @Environment(AppModel.self) private var app
    @Environment(BotsStore.self) private var store
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// Names this copy of the controls to the controller, which keeps the
    /// question in front of the owner and decides which copy shows it.
    @State private var copy = UUID()

    /// The least room the state's words need beside the buttons before the
    /// two are stacked instead.
    private static let wordsMinWidth: CGFloat = 200

    private var controller: BotServiceController { store.service(for: bot.name) }
    private var status: BotServiceStatus? { store.serviceStatus(for: bot.name).value }
    private var name: String { BotWording.name(bot, agentName: app.agentName) }
    private var channelNames: [String] { BotWording.switchedOnNames(in: store.channels(for: bot.name).value) }
    private var isRunning: Bool { status?.isRunning ?? bot.gatewayRunning }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            if case .needsInterruptChoice(let refusal) = controller.phase {
                if style == .full { statusLine }
                interruptChoice(refusal)
            } else if showsState, !dynamicTypeSize.isAccessibilitySize {
                // Where the column is wide enough, the buttons sit beside the
                // state instead of under it, so they do not push the rest of
                // the screen down. The least width that takes is the buttons
                // plus `wordsMinWidth`; nothing here knows which screen it is on.
                ViewThatFits(in: .horizontal) {
                    VStack(alignment: .leading, spacing: Spacing.md) {
                        HStack(alignment: .center, spacing: Spacing.lg) {
                            statusLine
                                .frame(minWidth: Self.wordsMinWidth, idealWidth: Self.wordsMinWidth, maxWidth: .infinity, alignment: .leading)
                            buttons(fullWidth: false)
                                .fixedSize()
                        }
                        // Sized like the words, so a long message does not decide the layout.
                        outcome
                            .frame(idealWidth: Self.wordsMinWidth, maxWidth: .infinity, alignment: .leading)
                    }
                    stacked
                }
            } else {
                stacked
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // The row must grow with what an action adds to it, never squeeze the text.
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { controller.arrived(copy) }
        .onDisappear { controller.left(copy) }
        .task { await applyLaunchAction() }
    }

    /// The state is shown in words on a screen about the bot, and on any
    /// screen while an action is under way.
    private var showsState: Bool { style == .full || controller.isBusy }

    /// One under the other: the state, what the last action came to, the buttons.
    @ViewBuilder private var stacked: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            if showsState { statusLine }
            outcome
            buttons(fullWidth: true)
        }
    }

    // MARK: Status

    private var words: BotServiceWords {
        switch controller.phase {
        case .sending(let action):
            BotServiceWords(busyWith: action)
        case .working(let action, _, let note):
            BotServiceWords(busyWith: action, note: note)
        case .idle, .needsInterruptChoice, .finished:
            BotServiceWords(isRunning: bot.gatewayRunning, status: status, channels: channelNames)
        }
    }

    private var statusLine: some View {
        let words = words
        return VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                StatusDot(words.dot)
                Text(words.word)
                    .font(.hermesHeadline)
                    .foregroundStyle(.hermesInk)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Service: \(words.word)")
            Text(words.sentence)
                .font(.hermesSubheadline)
                .foregroundStyle(.hermesInkSecondary)
            if case .working(_, let lines, _) = controller.phase, let latest = lines.last {
                Text(latest)
                    .font(.hermesMonoSmall)
                    .foregroundStyle(.hermesInkTertiary)
                    .accessibilityLabel("Latest output: \(latest)")
            } else if !controller.isBusy, isRunning, let tasks = status?.tasksInProgress, tasks > 0 {
                Text("\(BotWording.tasks(tasks)) in progress right now.")
                    .font(.hermesFootnote)
                    .foregroundStyle(.hermesInkTertiary)
            }
        }
    }

    // MARK: Outcome

    @ViewBuilder private var outcome: some View {
        if case .finished(let outcome) = controller.phase {
            switch outcome.result {
            case .succeeded:
                InlineBanner(.success, BotWording.done(outcome.action), message: successMessage(outcome.action), actionTitle: "OK") {
                    controller.dismiss()
                }
            case .unconfirmed(let reason):
                InlineBanner(.warning, "Not confirmed yet", message: reason, actionTitle: "OK") { controller.dismiss() }
            case .failed(let reason):
                InlineBanner(.error, BotWording.failed(outcome.action), message: reason, actionTitle: "OK") { controller.dismiss() }
                if !outcome.lines.isEmpty {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text("Last lines from the Mac")
                            .font(.hermesFootnote)
                            .foregroundStyle(.hermesInkSecondary)
                        // Not `wraps: true`: that form of MonoBlock collapses to nothing inside a list row.
                        MonoBlock(outcome.lines.joined(separator: "\n"))
                    }
                }
            }
        }
    }

    private func successMessage(_ action: GatewayAction) -> String {
        switch action {
        case .start: "\(name) is answering on its channels again."
        case .restart: "\(name) is back on its channels."
        case .stop: "\(name) is off its channels until you start it."
        }
    }

    // MARK: The second choice for a stop

    private func interruptChoice(_ refusal: BotStopRefusal) -> some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            InlineBanner(
                .warning, "\(BotWording.tasks(refusal.count)) still in progress",
                message: "\(name) wasn’t stopped. Stopping now cuts \(refusal.count == 1 ? "this" : "these") off before \(refusal.count == 1 ? "it finishes" : "they finish"):")
            if !refusal.tasks.isEmpty {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    ForEach(Array(refusal.tasks.enumerated()), id: \.offset) { _, task in
                        HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                            Text("•")
                                .foregroundStyle(.hermesInkTertiary)
                                .accessibilityHidden(true)
                            Text(task)
                                .foregroundStyle(.hermesInk)
                        }
                        .font(.hermesSubheadline)
                    }
                }
            }
            // Side by side where both fit on one line, to keep the choice short.
            let choices = Group {
                Button("Leave it running") { controller.dismiss() }
                Button("Stop and interrupt", role: .destructive) { controller.run(.stop, interruptingTasks: true) }
            }
            .buttonStyle(.hermesSecondary)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Spacing.sm) { choices }
                VStack(spacing: Spacing.sm) { choices }
            }
        }
    }

    // MARK: Buttons

    /// - Parameter fullWidth: false sizes each button to its title, for
    ///   sitting beside the state or in a screen about something else.
    @ViewBuilder private func buttons(fullWidth: Bool) -> some View {
        switch style {
        case .restartOnly:
            // One action on a screen about something else: sized to its title.
            Group {
                if isRunning || controller.currentAction == .restart {
                    Button("Restart \(name)") { ask(.restart) }
                        .botConfirmation(question(.restart))
                } else {
                    Button("Start \(name)") { ask(.start) }
                        .botConfirmation(question(.start))
                }
            }
            .buttonStyle(.hermesSecondary(fullWidth: false))
            .disabled(controller.isBusy)
        case .full:
            if isRunning || controller.currentAction == .stop || controller.currentAction == .restart {
                buttonLayout {
                    Button("Restart") { ask(.restart) }
                        .buttonStyle(.hermesSecondary(fullWidth: fullWidth))
                        .accessibilityLabel("Restart \(name)")
                        .botConfirmation(question(.restart))
                    Button("Stop", role: .destructive) { ask(.stop) }
                        .buttonStyle(.hermesSecondary(fullWidth: fullWidth))
                        .accessibilityLabel("Stop \(name)")
                        .botConfirmation(question(.stop))
                }
                .disabled(controller.isBusy)
            } else {
                Button("Start") { ask(.start) }
                    .buttonStyle(.hermesPrimary(fullWidth: fullWidth))
                    .accessibilityLabel("Start \(name)")
                    .botConfirmation(question(.start))
                    .disabled(controller.isBusy)
            }
        }
    }

    /// The question for `action`, when this copy is the one to show it. Each
    /// dialog is attached to its own button, so it points at what was tapped.
    private func question(_ action: GatewayAction) -> Binding<BotConfirmation?> {
        Binding(
            get: { controller.question(about: action, for: copy) },
            set: { question in
                if let question {
                    controller.ask(question, about: action, from: copy)
                } else {
                    controller.closeQuestion(about: action, from: copy)
                }
            })
    }

    /// Side by side, or stacked when the text is too large for that.
    private func buttonLayout<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: Spacing.sm))
            : AnyLayout(HStackLayout(spacing: Spacing.sm))
        return layout { content() }
    }

    // MARK: Asking first

    /// Puts the question for `action`: names the bot, says what will happen.
    private func ask(_ action: GatewayAction) {
        // The answer may be given on another copy of these controls after this
        // one has left the screen, so it holds the controller, not this view.
        let controller = controller
        let places = channelNames.isEmpty ? "its channels" : BotWording.list(channelNames)
        switch action {
        case .start:
            put(.start, BotConfirmation(
                title: "Start \(name)?",
                message: "\(name) comes back on \(places) and starts answering there again.",
                confirmTitle: "Start bot"
            ) { controller.run(.start) })
        case .stop:
            put(.stop, BotConfirmation(
                title: "Stop \(name)?",
                message: "\(name) goes off \(places) and won’t answer there until you start it again. You can start it from here.",
                confirmTitle: "Stop bot", isDestructive: true
            ) { controller.run(.stop) })
        case .restart:
            var message = "\(name) drops off \(places) for a few seconds, then comes back."
            if let tasks = status?.tasksInProgress, tasks > 0 {
                message += " \(BotWording.tasks(tasks)) in progress right now will be cut off."
            } else {
                message += " Any reply in progress is interrupted."
            }
            let others = othersOnSameService
            if !others.isEmpty {
                let several = others.count > 1
                message += " \(BotWording.list(others)) \(several ? "run" : "runs") on the same service and \(several ? "restart" : "restarts") with it."
            }
            put(.restart, BotConfirmation(title: "Restart \(name)?", message: message, confirmTitle: "Restart bot") {
                controller.run(.restart)
            })
        }
    }

    private func put(_ action: GatewayAction, _ question: BotConfirmation) {
        controller.ask(question, about: action, from: copy)
    }

    /// The other bots a restart also restarts, by the names shown for them.
    private var othersOnSameService: [String] {
        guard let shared = status?.sharedWith, shared.count > 1 else { return [] }
        return shared.filter { $0 != bot.name }.map { name in
            store.bot(named: name).map { BotWording.name($0, agentName: app.agentName) } ?? name
        }
    }

    // MARK: Launch routes

    private func applyLaunchAction() async {
        guard let action = BotsLaunch.take(BotsLaunch.Action.service, on: screen) else { return }
        await BotsLaunch.settle()
        switch action {
        case .confirmStart: ask(.start)
        case .confirmStop: ask(.stop)
        case .confirmRestart: ask(.restart)
        // Handed out only with canned data: see `BotsLaunch.take`.
        case .runRestart: controller.run(.restart)
        case .runStop: controller.run(.stop)
        default:
            #if DEBUG
            switch action {
            case .interrupt: controller.debugShow(BotsSample.interruptChoice)
            case .running: controller.debugShow(BotsSample.working)
            case .failed: controller.debugShow(BotsSample.failed)
            case .done: controller.debugShow(BotsSample.done)
            case .unconfirmed: controller.debugShow(BotsSample.unconfirmed)
            default: break
            }
            #endif
        }
    }
}

#if DEBUG
#Preview("Service: running") {
    BotServicePreview(scenario: .single, bot: "default")
}

#Preview("Service: stop refused") {
    BotServicePreview(scenario: .several, bot: "workshop", phase: BotsSample.interruptChoice)
}

#Preview("Service: failed") {
    BotServicePreview(scenario: .single, bot: "default", phase: BotsSample.failed)
}

private struct BotServicePreview: View {
    let scenario: BotsSampleBackend.Scenario
    let bot: String
    var phase: BotServiceController.Phase?
    @State private var store: BotsStore

    init(scenario: BotsSampleBackend.Scenario, bot: String, phase: BotServiceController.Phase? = nil) {
        self.scenario = scenario
        self.bot = bot
        self.phase = phase
        _store = State(initialValue: BotsSample.store(scenario))
    }

    var body: some View {
        List {
            if let profile = store.bot(named: bot) {
                BotServiceSection(bot: profile, screen: .detail)
                    .botListRow()
                    .task { if let phase { store.service(for: bot).debugShow(phase) } }
            }
        }
        .hermesListStyle()
        .environment(store)
        .environment(AppModel.preview(status: .connected))
    }
}
#endif
