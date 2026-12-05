import Foundation
#if DEBUG
import UIKit
#endif

/// What a debug launch route asked the Bots tab to show, so every screen and
/// dialog can be reached in the simulator without a tap.
///
/// Outside debug builds this is always empty and every `take` answers nil, so
/// the screens can ask without `#if` noise of their own.
///
///     -debugTab bots -debugRoute <parts separated by />
///
///     detail | persona | channels | channel/<id>      which screen to open
///     chat | newchat                                  the bot's Bot Chat, or a new side chat with it
///     then/<persona | channels | channel/<id> | chat | newchat>
///                                                     a second screen, opened from inside the first
///                                                     the way a tap there would (detail and channels only)
///     bot:<name>                                      which bot (default: the first)
///     to:<section>                                    start scrolled to a section of that screen
///     list:<section>                                  start the root list scrolled to a section, whatever
///                                                     is open beside it (for looking at two columns)
///     turn:<seconds>[,<seconds>…]                     turn between portrait and landscape at those times
///                                                     after launch. On an iPhone Pro Max simulator that
///                                                     switches the running tab between one stack and two
///                                                     columns, as opening or closing an iPhone Duo does
///     sample[/several|single|empty|failing|loading]   canned data instead of the Mac
///     sample/showcase                                 the canned data for pictures that are shown to other
///                                                     people (`BotsShowcase`): one healthy bot, answering on
///                                                     Telegram and Webhooks. `sample/showcase/detail` is its
///                                                     own screen; in two columns the overview is beside the
///                                                     list without it. Controls work, on the canned data.
///                                                     Any route with `showcase` in it turns this on, whichever
///                                                     tab it names, so every tab shows the same install
///     refuse                                          with sample: the canned Mac refuses changes
///     chat-fails                                      with sample: looking up a Bot Chat fails, so none is made
///     …one action for the last screen named, listed on `Action`
///
/// Examples: `detail/confirm-stop`, `persona/edit`, `channel/telegram/confirm-toggle`,
/// `sample/several`, `sample/several/bot:workshop/detail/run-stop`,
/// `channels/then/channel/discord`, `sample/several/detail/then/persona/edit`.
///
/// Bot Mode (all of these want `sample`; see `BotsSampleBackend`):
///
///     sample/several/chat                             the first bot's Bot Chat, with its history
///     sample/several/bot:family-helper/chat           a bot without one: it is made, then opened
///     sample/several/bot:workshop/chat/run-compact    `/new` typed into a Bot Chat: it compacts instead
///     sample/several/chat-fails/bot:family-helper/chat
///                                                     the lookup fails, so no chat is made
///     sample/several/bot:workshop/newchat             a new side chat with the bot
///     sample/several/bot:workshop/detail/to:routines  its routines (also `to:recent`, `to:chat`)
///     sample/several/bot:workshop/detail/edit         the edit form (`models`, `skills`, `tools`
///                                                     open its pages; `confirm-model` picks a model
///                                                     Hermes warns about and saves; `run-save` saves a
///                                                     new title and description)
///     sample/several/create                           the new-bot form; `run-create` fills it in and
///                                                     creates the bot, which opens its Bot Chat and
///                                                     introduces itself
///
/// The `confirm-…` actions stop at the question. The `run-…` actions go through
/// with it, and are ignored unless `sample` is part of the route.
///
/// With one bot and two columns the root list hands the bot's service controls
/// to the overview beside it, which then answers the root's service actions.
struct BotsLaunch {
    nonisolated enum Screen: Sendable {
        case root, detail, persona, channels, channel, chat, newChat
    }

    nonisolated enum Action: String, Sendable, CaseIterable {
        // Service (root with one bot, bot detail, channel detail)
        case confirmStart = "confirm-start"
        case confirmStop = "confirm-stop"
        case confirmRestart = "confirm-restart"
        /// A canned "work is in progress, stop anyway?" choice.
        case interrupt
        /// Canned action states: in progress, failed with output, finished, finished but unconfirmed.
        case running, failed, done, unconfirmed
        // Persona
        case edit
        case confirmSave = "confirm-save"
        case confirmDiscard = "confirm-discard"
        // Channel detail
        case confirmToggle = "confirm-toggle"
        /// A canned "saved, restart to apply" notice.
        case saved
        // Root
        case confirmApprove = "confirm-approve"
        case confirmDismiss = "confirm-dismiss"
        case confirmPause = "confirm-pause"
        // Carry an action out for real, as if its question had been confirmed.
        // Only ever handed out with `sample` data: never against the Mac.
        case runRestart = "run-restart"
        case runStop = "run-stop"
        case runApprove = "run-approve"
        case runDismiss = "run-dismiss"
        case runPause = "run-pause"
        case runToggle = "run-toggle"
        case runSave = "run-save"
        // Bot Mode
        /// Root: the new-bot form.
        case create
        /// Root: fill the new-bot form in and create the bot.
        case runCreate = "run-create"
        /// Bot Chat: type `/new` and send it.
        case runCompact = "run-compact"
        /// Bot detail: the edit form with one of its pages open.
        case models, skills, tools
        /// Bot detail: pick a model Hermes warns about, save, and stop at its question.
        case confirmModel = "confirm-model"

        static let service: Set<Action> = [
            .confirmStart, .confirmStop, .confirmRestart, .interrupt, .running, .failed, .done, .unconfirmed, .runRestart, .runStop,
        ]

        /// True for the actions that change something rather than show something.
        var changesData: Bool { rawValue.hasPrefix("run-") }
    }

    var screen: Screen = .root
    /// A screen to open from inside `screen` once it is up (`then/…`).
    var next: Screen?
    /// The bot to open; nil means the first one.
    var bot: String?
    var channelID: String?
    var nextChannelID: String?
    var action: Action?
    /// A section to start scrolled to (`to:helpers`), for looking below the fold.
    var anchor: String?
    /// A section to start the root list scrolled to (`list:helpers`).
    var listAnchor: String?
    /// When to turn the simulator, in seconds after launch (`turn:4,9`).
    var turns: [Double] = []
    /// Non-nil when canned data should stand in for the Mac.
    var sample: String?
    /// With `sample`: the canned Mac refuses every change, to show how a failure reads.
    var refusesChanges = false
    /// With `sample`: looking up a Bot Chat fails.
    var failsChatLookup = false

    /// The route this launch was given. Read once; actions are handed out once.
    static let current: BotsLaunch = {
        #if DEBUG
        parse(DebugLaunchOptions.routeParts)
        #else
        BotsLaunch()
        #endif
    }()

    private static var actionTaken = false
    private static var nextTaken = false

    /// The screen the route ends on: where its action and its `to:` section apply.
    var lastScreen: Screen { next ?? screen }

    /// The section `screen` should start scrolled to, if the route named one.
    func anchor(on screen: Screen) -> String? {
        if screen == .root, let listAnchor { return listAnchor }
        return lastScreen == screen ? anchor : nil
    }

    /// Whether a launch action in `wanted` is still to be taken on `screen`.
    static func isWaiting(_ wanted: Set<Action>, on screen: Screen) -> Bool {
        guard !actionTaken, current.lastScreen == screen, let action = current.action else { return false }
        return wanted.contains(action) && (!action.changesData || current.sample != nil)
    }

    /// The launch action, if it is one of `wanted` and meant for `screen`.
    /// Answers at most once per launch, so a screen shown twice does not repeat it.
    static func take(_ wanted: Set<Action>, on screen: Screen) -> Action? {
        guard !actionTaken, current.lastScreen == screen, let action = current.action, wanted.contains(action) else { return nil }
        // The owner's Hermes is never changed from a launch route: those actions need canned data.
        guard !action.changesData || current.sample != nil else { return nil }
        actionTaken = true
        return action
    }

    private static var turningStarted = false

    /// Starts the `turn:` part of the route, once. Not tied to the screen that
    /// calls it: in one stack the root list's own tasks stop when it is covered.
    static func startTurning() {
        #if DEBUG
        guard !turningStarted, !current.turns.isEmpty else { return }
        turningStarted = true
        Task {
            var isLandscape = false
            var waited = 0.0
            for time in current.turns {
                try? await Task.sleep(for: .seconds(max(time - waited, 0)))
                waited = time
                isLandscape.toggle()
                let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                scenes.first?.requestGeometryUpdate(.iOS(interfaceOrientations: isLandscape ? .landscapeRight : .portrait))
            }
        }
        #endif
    }

    /// Gives a pushed screen time to finish arriving before something is presented over it.
    static func settle() async {
        try? await Task.sleep(for: .milliseconds(900))
    }

    /// Where the root should go at launch, given the bots it loaded.
    func route(bots: [String]) -> BotsRoute? {
        guard let name = bot.flatMap({ wanted in bots.first { $0 == wanted } }) ?? bots.first else { return nil }
        return Self.route(to: screen, bot: name, channelID: channelID)
    }

    /// The second screen of the route, for the first one (`screen`, showing
    /// `bot`) to open from inside itself. Answers once per launch.
    static func takeNext(from screen: Screen, bot: String) -> BotsRoute? {
        guard !nextTaken, current.screen == screen, let next = current.next else { return nil }
        nextTaken = true
        return route(to: next, bot: bot, channelID: current.nextChannelID)
    }

    private static func route(to screen: Screen, bot: String, channelID: String?) -> BotsRoute? {
        switch screen {
        case .root: nil
        case .detail: .bot(bot)
        case .persona: .persona(bot: bot)
        case .channels: .allChannels(bot: bot)
        case .channel: channelID.map { .channel(bot: bot, id: $0) }
        case .chat: .botChat(bot)
        case .newChat: .newChat(bot: bot, id: UUID())
        }
    }

    #if DEBUG
    static func parse(_ parts: [String]) -> BotsLaunch {
        var launch = BotsLaunch()
        var index = 0
        // True once `then` has been read: screens named after it are the second one.
        var isSecond = false
        func open(_ screen: Screen) {
            if isSecond { launch.next = screen } else { launch.screen = screen }
        }
        while index < parts.count {
            let part = parts[index]
            index += 1
            switch part {
            case "sample":
                launch.sample = "several"
                if index < parts.count, BotsSampleBackend.Scenario(rawValue: parts[index]) != nil {
                    launch.sample = parts[index]
                    index += 1
                }
            case "refuse": launch.refusesChanges = true
            case "chat-fails": launch.failsChatLookup = true
            case "chat": open(.chat)
            case "newchat": open(.newChat)
            case "then": isSecond = true
            case "detail": open(.detail)
            case "persona": open(.persona)
            case "channels": open(.channels)
            case "channel":
                open(.channel)
                if index < parts.count {
                    if isSecond { launch.nextChannelID = parts[index] } else { launch.channelID = parts[index] }
                    index += 1
                }
            default:
                if part.hasPrefix("bot:") {
                    launch.bot = String(part.dropFirst(4))
                } else if part.hasPrefix("to:") {
                    launch.anchor = String(part.dropFirst(3))
                } else if part.hasPrefix("list:") {
                    launch.listAnchor = String(part.dropFirst(5))
                } else if part.hasPrefix("turn:") {
                    launch.turns = part.dropFirst(5).split(separator: ",").compactMap { Double($0) }.sorted()
                } else if let action = Action(rawValue: part) {
                    launch.action = action
                }
            }
        }
        // A route for another tab that asks for the showcase data asks it of this tab too.
        if parts.contains(where: { $0.contains("showcase") }) {
            launch.sample = BotsSampleBackend.Scenario.showcase.rawValue
        }
        return launch
    }
    #endif
}
