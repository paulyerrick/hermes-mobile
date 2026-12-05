import Foundation
import HermesKit
import Observation

/// Starts, stops or restarts one bot's service and follows it to the end.
///
/// One of these exists per bot (the store hands them out), so the root, the
/// bot's detail and a channel's detail all show the same progress.
///
/// Following an action is less simple than polling for an exit code, because a
/// restart can take down the very backend being polled:
/// - while the old process exits and the new one binds, polls are refused;
/// - the new process has forgotten the action, and answers "not running, no
///   exit code";
/// - on a Mac where Hermes is not installed as a system service, the command
///   that starts it never exits at all.
///
/// So unanswered polls are waited out, and whenever the action's own record is
/// no help the verdict comes from the bot's real state.
@Observable
final class BotServiceController {
    nonisolated enum Phase: Equatable, Sendable {
        case idle
        /// The request is on its way to the Mac.
        case sending(GatewayAction)
        /// The Mac refused to stop because work is in progress, and is waiting on the owner's choice.
        case needsInterruptChoice(BotStopRefusal)
        /// The Mac is doing it. `lines` is the tail of its output so far.
        case working(GatewayAction, lines: [String], note: String?)
        case finished(Outcome)
    }

    nonisolated struct Outcome: Equatable, Sendable {
        nonisolated enum Result: Equatable, Sendable {
            case succeeded
            /// The Mac reported no failure, but the bot's state does not show it yet.
            case unconfirmed(String)
            case failed(String)
        }

        var action: GatewayAction
        var result: Result
        /// The last lines of the action's output: shown when it failed.
        var lines: [String] = []
    }

    /// How long to keep following, and how often to ask.
    nonisolated struct Timing: Sendable {
        var pollEvery: Duration = .milliseconds(1200)
        var window: Duration = .seconds(60)
        var settleChecks = 6
        var settleEvery: Duration = .milliseconds(1500)
    }

    let botName: String
    private(set) var phase: Phase = .idle

    @ObservationIgnored var timing = Timing()
    @ObservationIgnored private let backend: () -> (any BotsBackend)?
    /// What to send as the bot: nil when it is the only one.
    @ObservationIgnored private let target: () -> String?
    /// Asks the Mac whether the bot's service is running now (nil when that could not be read).
    @ObservationIgnored private let refresh: () async -> Bool?
    /// Reloads everything shown about the bot once an action has ended.
    @ObservationIgnored private let reloadAfter: () async -> Void
    @ObservationIgnored private var task: Task<Void, Never>?

    init(
        botName: String, backend: @escaping () -> (any BotsBackend)?, target: @escaping () -> String?,
        refresh: @escaping () async -> Bool?, reloadAfter: @escaping () async -> Void = {}
    ) {
        self.botName = botName
        self.backend = backend
        self.target = target
        self.refresh = refresh
        self.reloadAfter = reloadAfter
    }

    /// True from the moment an action is sent until its outcome is known.
    var isBusy: Bool {
        switch phase {
        case .sending, .working: true
        case .idle, .needsInterruptChoice, .finished: false
        }
    }

    /// The action in flight, for wording.
    var currentAction: GatewayAction? {
        switch phase {
        case .sending(let action), .working(let action, _, _): action
        case .idle, .needsInterruptChoice, .finished: nil
        }
    }

    /// Sends `action` and follows it. Call only after the owner has confirmed.
    ///
    /// `interruptingTasks` is the second, explicit choice for a stop: without
    /// it the Mac refuses while work is in progress.
    func run(_ action: GatewayAction, interruptingTasks: Bool = false) {
        guard !isBusy else { return }
        phase = .sending(action)
        task = Task { await perform(action, interruptingTasks: interruptingTasks) }
    }

    /// Clears a finished outcome or an unanswered interrupt choice.
    func dismiss() {
        guard !isBusy else { return }
        phase = .idle
    }

    // MARK: Asking first

    // The question lives here, not in the view that asked it. The same controls
    // sit in the root list when the tab is one stack and in the overview beside
    // it when there are two columns, and the device can change shape while a
    // question is up: the copy that asked leaves the screen and another arrives.
    // Whichever copy is on screen then puts the question again, so it is not lost.

    /// The question waiting for an answer, and the action it is about.
    private var asked: (action: GatewayAction, question: BotConfirmation)?
    /// The copy of the controls whose button was tapped.
    private var asker: UUID?
    /// The copies of this bot's controls on screen, in the order they arrived.
    private var copiesOnScreen: [UUID] = []

    /// The one copy that shows a question: the one that asked while it is
    /// still on screen, else the newest to arrive.
    private var presenter: UUID? {
        if let asker, copiesOnScreen.contains(asker) { return asker }
        return copiesOnScreen.last
    }

    /// Puts `question` before the owner, pointing at `copy`'s button.
    func ask(_ question: BotConfirmation, about action: GatewayAction, from copy: UUID) {
        asker = copy
        asked = (action, question)
    }

    /// The question `copy` should be showing for `action`, if any.
    func question(about action: GatewayAction, for copy: UUID) -> BotConfirmation? {
        guard let asked, asked.action == action, presenter == copy else { return nil }
        return asked.question
    }

    /// `copy`'s dialog for `action` closed. A copy that has left the screen
    /// loses its dialog without an answer, which must not clear the question.
    func closeQuestion(about action: GatewayAction, from copy: UUID) {
        guard asked?.action == action, presenter == copy else { return }
        asked = nil
        asker = nil
    }

    func arrived(_ copy: UUID) {
        if !copiesOnScreen.contains(copy) { copiesOnScreen.append(copy) }
    }

    func left(_ copy: UUID) {
        copiesOnScreen.removeAll { $0 == copy }
    }

    private func perform(_ action: GatewayAction, interruptingTasks: Bool) async {
        guard let backend = backend() else {
            await finish(action, .failed(HermesError.notConnected.localizedDescription))
            return
        }
        let receipt: ActionReceipt
        do {
            receipt = try await backend.runService(action, bot: target(), interruptingTasks: interruptingTasks)
        } catch {
            let wrapped = HermesError.wrap(error)
            if action == .stop, !interruptingTasks, case .conflict(let reason) = wrapped,
               let refusal = BotStopRefusal(conflictMessage: reason)
            {
                // Not a failure: the Mac is asking whether to cut that work off.
                phase = .needsInterruptChoice(refusal)
            } else {
                await finish(action, .failed(wrapped.localizedDescription))
            }
            return
        }
        phase = .working(action, lines: [], note: nil)
        await follow(action, name: receipt.name.isEmpty ? action.actionName : receipt.name, backend: backend)
    }

    private func follow(_ action: GatewayAction, name: String, backend: any BotsBackend) async {
        let clock = ContinuousClock()
        let deadline = clock.now + timing.window
        var lines: [String] = []
        var answered = false
        var polls = 0

        while clock.now < deadline {
            try? await Task.sleep(for: timing.pollEvery)
            if Task.isCancelled { return }

            let status: ActionStatus
            do {
                status = try await backend.actionStatus(name: name)
            } catch {
                // Expected while a restart takes the backend down with it.
                phase = .working(action, lines: lines, note: "Waiting for Hermes to answer again…")
                continue
            }
            answered = true
            let fresh = BotActionLog.currentRun(status.lines)
            if !fresh.isEmpty { lines = fresh }

            if status.running {
                phase = .working(action, lines: lines, note: nil)
                // Where Hermes is not a system service the start command never exits: once a
                // stopped bot reports running, it has worked.
                polls += 1
                if action == .start, polls.isMultiple(of: 4), await refresh() == true {
                    await finish(action, .succeeded, lines: lines)
                    return
                }
                continue
            }
            if let code = status.exitCode {
                if code == 0 {
                    await settle(action, lines: lines)
                } else {
                    await finish(action, .failed("The Mac reported exit code \(code)."), lines: lines)
                }
                return
            }
            // Not running and no exit code: Hermes restarted and forgot the action.
            if await refresh() == Self.leavesRunning(action) {
                await finish(action, .succeeded, lines: lines)
                return
            }
            phase = .working(action, lines: lines, note: "Waiting for the bot to come back…")
        }

        // The window closed with the command still going, or with no verdict.
        if await refresh() == Self.leavesRunning(action) {
            await finish(action, .succeeded, lines: lines)
        } else if answered {
            await finish(action, .unconfirmed("Hermes is still working on it. Pull down to refresh in a moment."), lines: lines)
        } else {
            await finish(action, .failed("Hermes stopped answering after the request was sent. Check the Mac, then pull down to refresh."), lines: lines)
        }
    }

    /// The command finished cleanly; give the bot's state a moment to agree.
    private func settle(_ action: GatewayAction, lines: [String]) async {
        for attempt in 0..<timing.settleChecks {
            if await refresh() == Self.leavesRunning(action) {
                await finish(action, .succeeded, lines: lines)
                return
            }
            if attempt < timing.settleChecks - 1 { try? await Task.sleep(for: timing.settleEvery) }
            if Task.isCancelled { return }
        }
        let expected = Self.leavesRunning(action) ? "running" : "stopped"
        await finish(action, .unconfirmed("The Mac says it finished, but the bot isn’t showing as \(expected) yet. Pull down to refresh in a moment."), lines: lines)
    }

    private func finish(_ action: GatewayAction, _ result: Outcome.Result, lines: [String] = []) async {
        phase = .finished(Outcome(action: action, result: result, lines: lines))
        await reloadAfter()
    }

    /// Whether the bot should be running once `action` has worked.
    private nonisolated static func leavesRunning(_ action: GatewayAction) -> Bool { action != .stop }
}

#if DEBUG
extension BotServiceController {
    /// Puts the controller in a given state without talking to anything, for
    /// previews and launch routes.
    func debugShow(_ phase: Phase) {
        task?.cancel()
        self.phase = phase
    }
}
#endif
