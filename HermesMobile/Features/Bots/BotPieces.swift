import HermesKit
import SwiftUI

// Small pieces more than one Bots screen needs: the confirmation every action
// goes through, a section that loads on its own, and the notice an action leaves.

/// A question put to the owner before something is done on their behalf.
struct BotConfirmation: Identifiable {
    let id = UUID()
    /// Names the thing: "Stop Hermes?"
    var title: String
    /// Says what will happen.
    var message: String
    /// Says what the button does: "Stop bot".
    var confirmTitle: String
    var isDestructive = false
    var cancelTitle = "Cancel"
    var confirm: () -> Void
}

extension View {
    /// Presents `confirmation` as the standard dialog: a title that names the
    /// thing, a message that says what will happen, the action and a way out.
    ///
    /// The question outlives a change of layout. When the device opens or
    /// closes, a screen moves between the one stack and the detail column, and
    /// the system closes a dialog whose screen moves (or, worse, leaves it
    /// marked as showing when it no longer is). So while the layout changes
    /// every dialog is taken down on purpose, and put back once the screens
    /// have settled; and a dialog the system closed first is put back too.
    func botConfirmation(_ confirmation: Binding<BotConfirmation?>) -> some View {
        modifier(BotConfirmationDialog(confirmation: confirmation))
    }
}

private struct BotConfirmationDialog: ViewModifier {
    @Binding var confirmation: BotConfirmation?

    @Environment(\.showsDetailColumn) private var showsDetailColumn
    /// The question the owner said yes to, so its closing is not taken for the system's.
    @State private var answered: UUID?

    func body(content: Content) -> some View {
        let layout = BotsLayoutChange.shared
        // The question stays asked while the layout settles; it is only not shown.
        let shown = layout.isSettling ? nil : confirmation
        content
            .confirmationDialog(
                shown?.title ?? "",
                isPresented: Binding(get: { shown != nil }, set: { if !$0 { closed() } }),
                titleVisibility: .visible,
                presenting: shown
            ) { asked in
                Button(asked.confirmTitle, role: asked.isDestructive ? .destructive : nil) {
                    answered = asked.id
                    asked.confirm()
                }
                // The owner's own "no" is an answer too: it must never be put back.
                Button(asked.cancelTitle, role: .cancel) { answered = asked.id }
            } message: { asked in
                Text(asked.message)
            }
            .onChange(of: showsDetailColumn) { layout.note() }
    }

    private func closed() {
        let layout = BotsLayoutChange.shared
        // Taken down for a change of layout: the question is still to be answered.
        guard !layout.isSettling, let question = confirmation else { return }
        confirmation = nil
        guard answered != question.id else { return }
        // Closed with neither button: by the owner tapping elsewhere, or by the
        // system because the layout began changing under the dialog, which it
        // does a moment before this view hears of the change. Only the second
        // is undone. This view may itself be gone by then, so the check holds
        // on to the binding rather than to anything of this view's.
        let binding = $confirmation
        let closedAt = Date.now
        Task {
            try? await Task.sleep(for: BotsLayoutChange.settleTime)
            guard layout.changed(since: closedAt), binding.wrappedValue == nil else { return }
            binding.wrappedValue = question
        }
    }
}

/// Knows when the tab goes between one stack and two columns, so dialogs can
/// step aside while the screens move and come back when they have settled.
@Observable
final class BotsLayoutChange {
    static let shared = BotsLayoutChange()

    /// How long a change of layout takes to settle before a dialog can be shown again.
    static let settleTime: Duration = .milliseconds(800)

    /// True from a change of layout until the screens have settled.
    private(set) var isSettling = false
    @ObservationIgnored private var changedAt: Date?
    @ObservationIgnored private var settling: Task<Void, Never>?

    /// Called by any view that sees the layout change. Several may see the same one.
    func note() {
        changedAt = .now
        if !isSettling { isSettling = true }
        settling?.cancel()
        settling = Task {
            try? await Task.sleep(for: Self.settleTime)
            guard !Task.isCancelled else { return }
            isSettling = false
        }
    }

    /// Whether the layout changed at `moment` or after it. A change that was
    /// already over by then does not count: a dialog closed after the screens
    /// have settled was closed by the owner.
    func changed(since moment: Date) -> Bool {
        guard let changedAt else { return false }
        return changedAt.timeIntervalSince(moment) > -0.1
    }
}

extension View {
    /// `botConfirmation` for a switch that fills its row: the dialog points at
    /// the switch itself. Attached to the whole row it would point at the row's
    /// middle or its leading edge, which in a wide column is a long way from
    /// what was tapped and can land over the list beside it.
    func botSwitchConfirmation(_ confirmation: Binding<BotConfirmation?>) -> some View {
        overlay(alignment: .trailing) {
            Color.clear
                .frame(width: BotSwitch.width, height: BotSwitch.height)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .botConfirmation(confirmation)
        }
    }
}

/// Roughly the size of a switch, for pointing a dialog at one.
private nonisolated enum BotSwitch {
    static let width: CGFloat = 51
    static let height: CGFloat = 31
}

/// Shows a secondary `Loader` inside a list section: its content when loaded,
/// a quiet line while loading, and what went wrong with a way to try again.
/// A failed refresh keeps the old content and says so underneath.
struct BotSectionLoad<Value, Content: View>: View {
    let loader: Loader<Value>
    /// "Checking channels…"
    let loadingLabel: String
    /// "Couldn’t load channels"
    let failureTitle: String
    let retry: () async -> Void
    @ViewBuilder let content: (Value) -> Content

    var body: some View {
        if let value = loader.value {
            content(value)
            if let error = loader.error {
                InlineBanner(
                    .warning, "Showing what was loaded earlier", message: error.localizedDescription,
                    actionTitle: "Try again"
                ) { Task { await retry() } }
                    .botListRow()
                    .listRowSeparator(.hidden)
            }
        } else if let error = loader.error {
            InlineBanner(.error, failureTitle, message: error.localizedDescription, actionTitle: "Try again") {
                Task { await retry() }
            }
            .botListRow()
            .listRowSeparator(.hidden)
        } else {
            HStack(spacing: Spacing.md) {
                ProgressView()
                Text(loadingLabel)
                    .font(.hermesSubheadline)
                    .foregroundStyle(.hermesInkSecondary)
            }
            .accessibilityElement(children: .combine)
            .botListRow()
            .listRowSeparator(.hidden)
        }
    }
}

/// What an action left behind, as a banner the owner can clear.
struct BotNoticeBanner: View {
    let notice: BotNotice
    let dismiss: () -> Void

    var body: some View {
        InlineBanner(kind, notice.title, message: notice.message, actionTitle: "OK", action: dismiss)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var kind: InlineBanner.Kind {
        switch notice.tone {
        case .success: .success
        case .info: .info
        case .warning: .warning
        case .error: .error
        }
    }
}

/// The screen a `BotsRoute` leads to. Opened screens take their environment
/// from the navigation stack, not from the screen that opened them, so each
/// one is handed the store again.
struct BotsDestination: View {
    let route: BotsRoute
    let store: BotsStore

    var body: some View {
        Group {
            switch route {
            case .bot(let name): BotDetailView(botName: name)
            case .persona(let bot): BotPersonaView(botName: bot)
            case .allChannels(let bot): BotAllChannelsView(botName: bot)
            case .channel(let bot, let id): BotChannelDetailView(botName: bot, channelID: id)
            case .botChat(let bot): BotChatScreen(botName: bot)
            case .newChat(let bot, let id): BotSideChatScreen(botName: bot, id: id)
            case .thread(let bot, let session): BotThreadScreen(botName: bot, session: session)
            }
        }
        // A different bot or channel is a different screen, not the last one with new contents.
        .id(route)
        .environment(store)
    }
}

extension View {
    /// The Bots tab's list row: the design system's row, with the separator
    /// always starting at the screen margin. (By default a list starts it at
    /// the row's first text, which leaves a stub under rows that begin with a
    /// button, a switch or a banner.)
    func botListRow() -> some View {
        hermesListRow()
            .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
    }
}

/// A group of rows under a label.
///
/// The label is an ordinary row rather than the list's own section header: in
/// a plain list those stick to the top with no background, so rows slide
/// visibly underneath them while scrolling.
struct BotSection<Content: View>: View {
    let title: String
    var count: Int?
    /// What a launch route can scroll to.
    var id: String?
    /// False leaves the label out and keeps the rows.
    var isShown = true
    @ViewBuilder let content: Content

    init(_ title: String, count: Int? = nil, id: String? = nil, isShown: Bool = true, @ViewBuilder content: () -> Content) {
        self.title = title
        self.count = count
        self.id = id
        self.isShown = isShown
        self.content = content()
    }

    var body: some View {
        Section {
            if isShown {
                SectionHeader(title, count: count)
                    .listRowBackground(Color.hermesBackground)
                    .listRowInsets(EdgeInsets(top: Spacing.xl, leading: Layout.screenMargin, bottom: Spacing.sm, trailing: Layout.screenMargin))
                    .listRowSeparator(.hidden)
                    .id(id ?? title)
            }
            content
        }
    }
}

/// A quiet explanatory line that closes a group of rows. A row rather than a
/// section footer, so it sits on the screen background like everything else.
struct BotFootnoteRow: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.hermesFootnote)
            .foregroundStyle(.hermesInkTertiary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .botListRow()
            .listRowSeparator(.hidden)
    }
}

/// Lets a launch route start a long screen scrolled to one of its sections, so
/// the parts below the fold can be looked at in the simulator. Does nothing
/// outside debug builds, where no route names an anchor.
struct BotsLaunchScroll<Content: View>: View {
    let screen: BotsLaunch.Screen
    @ViewBuilder let content: Content

    var body: some View {
        ScrollViewReader { proxy in
            content.task {
                guard let anchor = BotsLaunch.current.anchor(on: screen) else { return }
                try? await Task.sleep(for: .milliseconds(1200))
                proxy.scrollTo(anchor, anchor: .top)
            }
        }
    }
}

/// A list row that goes somewhere else in the app or opens a link: a title, an
/// optional detail, and a quiet symbol on the trailing edge.
struct BotShortcutRow: View {
    let title: String
    var detail: String?
    let symbol: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.md) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(title)
                    .font(.hermesBody)
                    .foregroundStyle(.hermesAccent)
                if let detail {
                    Text(detail)
                        .font(.hermesFootnote)
                        .foregroundStyle(.hermesInkSecondary)
                }
            }
            Spacer(minLength: Spacing.sm)
            Image(systemName: symbol)
                .font(.hermesFootnote.weight(.semibold))
                .foregroundStyle(.hermesInkTertiary)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}
