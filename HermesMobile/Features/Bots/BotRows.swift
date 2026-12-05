import HermesKit
import SwiftUI

// The rows the Bots screens are made of.

/// Who a bot is: its name, its title, what it is for and what it runs on.
/// Large at the top of a screen, compact in a list of several.
struct BotIdentityBlock: View {
    let bot: BotProfile
    var isLarge = false
    /// Leaves the name out where the navigation bar above already carries it.
    var showsName = true
    /// Leaves the model line out where the screen shows it as its own rows.
    var showsModel = true
    /// How many lines of what the bot is for to show: nil for all of it, 0 for
    /// none. A list row keeps it short; the bot's own screen has it in full.
    var descriptionLineLimit: Int?
    /// Shown beside the name (under it at large text sizes): the bot's state in a list.
    var status: BotServiceWords?

    @Environment(AppModel.self) private var app
    @Environment(BotsStore.self) private var store
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            if !showsName {
                // The bar above names the bot.
            } else if let status, !dynamicTypeSize.isAccessibilitySize {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.md) {
                    name
                    Spacer(minLength: Spacing.sm)
                    StatusDot(status.dot, label: status.word)
                        .fixedSize()
                }
            } else {
                name
                if let status { StatusDot(status.dot, label: status.word) }
            }
            if let role = BotWording.role(bot, amongSeveral: store.hasSeveralBots) {
                Text(role)
                    .font(.hermesSubheadline)
                    .foregroundStyle(.hermesTeal)
            }
            if descriptionLineLimit != 0, let description = BotWording.clean(bot.description) {
                Text(description)
                    .font(isLarge ? .hermesCallout : .hermesSubheadline)
                    .foregroundStyle(.hermesInkSecondary)
                    .lineLimit(descriptionLineLimit)
                    .padding(.top, Spacing.xxs)
            }
            if showsModel, let model = BotWording.modelLine(model: bot.model, provider: bot.provider) {
                // A list row keeps a long model name to one line (the bot's own
                // screen spells it out), except at text sizes where one line holds
                // too little. Cut in the middle, the start and the provider both stay.
                let oneLine = descriptionLineLimit != nil && !dynamicTypeSize.isAccessibilitySize
                Text(model)
                    .font(.hermesFootnote)
                    .foregroundStyle(.hermesInkTertiary)
                    .lineLimit(oneLine ? 1 : nil)
                    .truncationMode(oneLine ? .middle : .tail)
                    .padding(.top, Spacing.xxs)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Takes the height its lines need. Stacked with something else (the
        // root's hint line) at a large text size, it is otherwise offered a
        // share of the row and cuts a line short that should have wrapped.
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    /// Whether there is anything to say about `bot` besides its name and model:
    /// a title of its own, or what it is for.
    static func hasWords(about bot: BotProfile, amongSeveral: Bool) -> Bool {
        BotWording.role(bot, amongSeveral: amongSeveral) != nil || BotWording.clean(bot.description) != nil
    }

    private var name: some View {
        Text(BotWording.name(bot, agentName: app.agentName))
            .font(isLarge ? .hermesTitle : .hermesHeadline)
            .foregroundStyle(.hermesInk)
            .accessibilityAddTraits(isLarge ? .isHeader : [])
    }
}

/// One bot in the root list: its face, who it is, whether it is running, and
/// where its Bot Chat has got to (with whether it is busy or wants a look).
struct BotRow: View {
    let bot: BotProfile
    /// The only bot there is, in a list with its overview beside it: a name
    /// to lead the column and a state, since the overview has the rest.
    var isOnly = false

    @Environment(BotsStore.self) private var store

    private var words: BotServiceWords {
        if let action = store.service(for: bot.name).currentAction {
            return BotServiceWords(busyWith: action)
        }
        return BotServiceWords(isRunning: bot.gatewayRunning, status: store.serviceStatus(for: bot.name).value, channels: [])
    }

    var body: some View {
        let entry = store.rosterEntry(for: bot.name)
        HStack(alignment: .top, spacing: Spacing.md) {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                BotAvatar(bot: bot, size: isOnly ? 48 : 40, isWorking: entry?.activity(now: context.date).isWorking ?? false)
            }
            VStack(alignment: .leading, spacing: Spacing.xs) {
                BotIdentityBlock(
                    bot: bot, isLarge: isOnly, showsModel: !isOnly,
                    descriptionLineLimit: isOnly || entry?.canonicalChat != nil ? 0 : 2, status: words)
                // An only bot's Bot Chat has a row of its own under this one.
                if !isOnly { BotChatLine(botName: bot.name) }
            }
        }
    }
}

/// Under a bot's name: what needs a look, what it is busy with, and the last
/// thing said in its Bot Chat, with when. Shows nothing when the roster has
/// nothing to say (the live link is down, or the bot is new).
struct BotChatLine: View {
    let botName: String
    /// How many lines of the last message to show.
    var previewLines = 2

    @Environment(BotsStore.self) private var store

    var body: some View {
        let entry = store.rosterEntry(for: botName)
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let activity = entry?.activity(now: context.date)
            VStack(alignment: .leading, spacing: Spacing.xs) {
                if let attention = store.attention(for: botName) {
                    Label(attention.title, systemImage: "exclamationmark.triangle.fill")
                        .font(.hermesFootnote)
                        .foregroundStyle(.hermesWarn)
                }
                if activity?.isWorking == true {
                    StatusDot(.busy, label: "Working on a task")
                } else if activity?.isActiveNow == true {
                    StatusDot(.ok, label: "Active now")
                }
                if let chat = entry?.canonicalChat, let preview = BotWording.clean(chat.preview) {
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                        Text(preview)
                            .font(.hermesSubheadline)
                            .foregroundStyle(.hermesInkSecondary)
                            .lineLimit(previewLines)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if let when = chat.lastActive {
                            Text(RelativeTimeText.string(for: when, relativeTo: context.date, style: .compact))
                                .font(.hermesFootnote)
                                .foregroundStyle(.hermesInkTertiary)
                                .fixedSize()
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Last in its Bot Chat: \(preview)")
                }
            }
        }
    }
}

/// The round button on a bot's row that goes straight to its Bot Chat.
struct BotChatButton: View {
    let botName: String
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            Image(systemName: "bubble.left.and.text.bubble.right.fill")
                .font(.hermesSubheadline.weight(.semibold))
                .foregroundStyle(.hermesAccent)
                .frame(width: 36, height: 36)
                .background(.hermesAccentSoft, in: Circle())
                .frame(minWidth: Layout.minTapTarget, minHeight: Layout.minTapTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Chat with \(botName)")
    }
}

/// A bot in the root list: the row opens the bot, the button beside it its Bot
/// Chat. Marked while either of the two is open beside the list.
struct BotRosterRow: View {
    let bot: BotProfile
    let displayName: String
    var isOpen: Bool
    let openBot: () -> Void
    let openChat: () -> Void

    @Environment(\.showsDetailColumn) private var showsDetailColumn

    var body: some View {
        HStack(alignment: .center, spacing: Spacing.xs) {
            Button(action: openBot) {
                BotRow(bot: bot)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            BotChatButton(botName: displayName, open: openChat)
            if !showsDetailColumn {
                Button(action: openBot) {
                    Image(systemName: "chevron.right")
                        .font(.hermesFootnote.weight(.semibold))
                        .foregroundStyle(.hermesInkTertiary)
                        .frame(minHeight: Layout.minTapTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHidden(true)
            }
        }
        .hermesSelectedRow(isOpen)
    }
}

/// A row's title with a quiet note on the trailing edge. At accessibility text
/// sizes the note drops under the title instead of squeezing it.
struct BotTitleNoteLabel: View {
    let title: String
    var note: String?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.xs))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Spacing.md))
        layout {
            Text(title)
                .font(.hermesBody)
                .foregroundStyle(.hermesInk)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let note {
                Text(note)
                    .font(.hermesFootnote)
                    .foregroundStyle(.hermesInkTertiary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A list row that opens a screen when tapped.
///
/// A row of the tab's root list fills the column beside it when there are two
/// columns: it is marked while its screen is open there, and has no chevron
/// because nothing is pushed over the list. Everywhere else a row pushes, and
/// says so with a chevron.
struct BotOpenRow<Label: View>: View {
    /// For a row of the root list: whether its screen is the one open now.
    /// Nil for a row inside an opened screen, which always pushes.
    var isOpen: Bool?
    let open: () -> Void
    @ViewBuilder let label: Label

    @Environment(\.showsDetailColumn) private var showsDetailColumn

    var body: some View {
        Button(action: open) {
            HStack(spacing: Spacing.md) {
                label
                    .frame(maxWidth: .infinity, alignment: .leading)
                if isOpen == nil || !showsDetailColumn {
                    Image(systemName: "chevron.right")
                        .font(.hermesFootnote.weight(.semibold))
                        .foregroundStyle(.hermesInkTertiary)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hermesSelectedRow(isOpen ?? false)
    }
}

/// One channel: its name, its state in words, and where it delivers.
struct BotChannelRow: View {
    let channel: MessagingPlatform
    /// The catalog's one-line description, for channels that are off and need introducing.
    var showsDescription = false

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let words = BotChannelWords(channel)
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    name
                    StatusDot(words.dot, label: words.word)
                    details(words)
                }
            } else {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.md) {
                        name
                        Spacer(minLength: Spacing.sm)
                        StatusDot(words.dot, label: words.word)
                            .fixedSize()
                    }
                    details(words)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var name: some View {
        Text(channel.name)
            .font(.hermesBody)
            .foregroundStyle(.hermesInk)
    }

    @ViewBuilder private func details(_ words: BotChannelWords) -> some View {
        if let explanation = words.explanation {
            Text(explanation)
                .font(.hermesFootnote)
                .foregroundStyle(.hermesInkSecondary)
        }
        if let home = BotWording.homeChat(of: channel) {
            Text("Home chat: \(home)")
                .font(.hermesFootnote)
                .foregroundStyle(.hermesInkTertiary)
        }
        if showsDescription, let description = BotWording.clean(channel.description) {
            Text(description)
                .font(.hermesFootnote)
                .foregroundStyle(.hermesInkTertiary)
        }
    }
}

/// Someone waiting to be let in: who, on which channel, how long ago, and the two answers.
/// Each answer asks first, in a dialog that points at its own button.
struct BotAccessRequestRow: View {
    let request: BotAccessRequest
    /// The channel they wrote on, by the name the Channels list uses.
    let channelName: String
    /// The bot they asked, named only when there are several.
    var botName: String?
    let isBusy: Bool
    /// The question to put before each answer. Its `confirm` does the work.
    let approveQuestion: () -> BotConfirmation
    let dismissQuestion: () -> BotConfirmation

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var approving: BotConfirmation?
    @State private var dismissing: BotConfirmation?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(request.who)
                    .font(.hermesHeadline)
                    .foregroundStyle(.hermesInk)
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    Text("\(origin) · asked \(RelativeTimeText.string(for: request.requestedAt, relativeTo: context.date, style: .long))")
                }
                .font(.hermesFootnote)
                .foregroundStyle(.hermesInkSecondary)
                if request.request.userName != nil, !request.request.userID.isEmpty {
                    Text(request.request.userID)
                        .font(.hermesMonoSmall)
                        .foregroundStyle(.hermesInkTertiary)
                }
                if !request.canApproveHere {
                    Text("This request came from an older Hermes. Approve it on your Mac with the code they were sent.")
                        .font(.hermesFootnote)
                        .foregroundStyle(.hermesInkSecondary)
                        .padding(.top, Spacing.xxs)
                }
            }
            .accessibilityElement(children: .combine)

            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.sm))
                : AnyLayout(HStackLayout(spacing: Spacing.sm))
            layout {
                if request.canApproveHere {
                    Button("Approve") { approving = approveQuestion() }
                        .buttonStyle(.hermesPrimary(fullWidth: false))
                        .accessibilityLabel("Approve \(request.who)")
                        .botConfirmation($approving)
                }
                Button("Dismiss", role: .destructive) { dismissing = dismissQuestion() }
                    .buttonStyle(.hermesSecondary(fullWidth: false))
                    .accessibilityLabel("Dismiss \(request.who)")
                    .botConfirmation($dismissing)
            }
            .disabled(isBusy)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task { await applyLaunchAction() }
    }

    /// "Telegram", or "Telegram, to Workshop" when the bot needs naming.
    private var origin: String {
        botName.map { "\(channelName), to \($0)" } ?? channelName
    }

    private func applyLaunchAction() async {
        var wanted: Set<BotsLaunch.Action> = [.confirmDismiss, .runDismiss]
        if request.canApproveHere { wanted.formUnion([.confirmApprove, .runApprove]) }
        guard let action = BotsLaunch.take(wanted, on: .root) else { return }
        await BotsLaunch.settle()
        switch action {
        case .confirmApprove: approving = approveQuestion()
        case .confirmDismiss: dismissing = dismissQuestion()
        // Handed out only with canned data: see `BotsLaunch.take`.
        case .runApprove: approveQuestion().confirm()
        case .runDismiss: dismissQuestion().confirm()
        default: break
        }
    }
}

/// How many helpers are at work, and the switch that pauses new ones.
/// Pausing asks first; resuming just happens.
struct BotHelpersRow: View {
    let helpers: BotHelpersStatus
    let isBusy: Bool
    /// The question to put before pausing. Its `confirm` does the work.
    let pauseQuestion: () -> BotConfirmation
    let resume: () -> Void

    @State private var pausing: BotConfirmation?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Toggle(isOn: Binding(get: { helpers.isPaused }, set: { $0 ? (pausing = pauseQuestion()) : resume() })) {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text("Pause new helpers")
                        .font(.hermesBody)
                        .foregroundStyle(.hermesInk)
                    StatusDot(helpers.workingCount > 0 ? .busy : .idle, label: working)
                }
            }
            .tint(.hermesAccentFill)
            .disabled(isBusy)
            .botSwitchConfirmation($pausing)
            Text("While this is on, Hermes won’t start new sub-agents. Ones already working carry on until they finish.")
                .font(.hermesFootnote)
                .foregroundStyle(.hermesInkTertiary)
        }
        .task {
            guard let action = BotsLaunch.take([.confirmPause, .runPause], on: .root) else { return }
            await BotsLaunch.settle()
            // `run-pause` is handed out only with canned data: see `BotsLaunch.take`.
            if action == .runPause { pauseQuestion().confirm() } else { pausing = pauseQuestion() }
        }
    }

    private var working: String {
        switch (helpers.workingCount, helpers.isPaused) {
        case (0, true): "None working. New ones are paused"
        case (0, false): "None working right now"
        case (1, true): "1 working. New ones are paused"
        case (1, false): "1 working right now"
        case (let count, true): "\(count) working. New ones are paused"
        case (let count, false): "\(count) working right now"
        }
    }
}

/// One of a bot's scheduled jobs: what it is called, when it runs, and when it
/// runs next (or that it is paused). Read-only; the Automations tab changes them.
struct BotRoutineRow: View {
    let job: CronJob

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let outcome = job.outcome
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.md) {
                    Text(BotRoutines.title(of: job))
                        .font(.hermesBody)
                        .foregroundStyle(job.isPaused ? .hermesInkSecondary : .hermesInk)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if job.isPaused {
                        StatusDot(.idle, label: "Paused")
                            .fixedSize()
                    } else if outcome.needsAttention {
                        StatusDot(outcome.status, label: outcome.kind == .failed ? "Failed" : "Not delivered")
                            .fixedSize()
                    }
                }
                Text(job.schedulePhrase())
                    .font(.hermesFootnote)
                    .foregroundStyle(.hermesInkSecondary)
                if !job.isPaused, let next = job.nextRunAt {
                    Text("Next \(RelativeTimeText.string(for: next, relativeTo: context.date, style: .long))")
                        .font(.hermesFootnote)
                        .foregroundStyle(.hermesInkTertiary)
                        .monospacedDigit()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
    }
}

/// One of a bot's other conversations: its title, the last thing said, and when.
struct BotRecentChatRow: View {
    let session: SessionSummary

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.md) {
                    Text(session.displayTitle)
                        .font(.hermesBody)
                        .foregroundStyle(.hermesInk)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let when = session.sortDate {
                        Text(RelativeTimeText.string(for: when, relativeTo: context.date, style: .compact))
                            .font(.hermesFootnote)
                            .foregroundStyle(.hermesInkTertiary)
                            .fixedSize()
                    }
                }
                if let preview = BotWording.clean(session.preview) {
                    Text(preview)
                        .font(.hermesFootnote)
                        .foregroundStyle(.hermesInkSecondary)
                        .lineLimit(2)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }
}
