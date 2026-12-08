import HermesKit
import SwiftUI

/// What the Bots tab's detail column shows before anything has been opened
/// (two-column layout only: the iPhone Duo's inner display). It is the root of
/// the detail column's stack, so it has a navigation bar of its own.
///
/// With one bot, which is the usual install, that is the bot's overview: its
/// state with Start / Stop / Restart, what it runs on, and the way to its
/// threads and jobs. The column is then useful the moment the tab opens, and
/// the list beside it is left to be the way around. With several bots there is
/// no obvious one to show, so it asks for a choice.
///
/// Nothing here is pushed, so closing the device shows the root list, which in
/// one stack carries an only bot's state and controls itself.
struct BotsDetailPlaceholder: View {
    @Environment(\.showsDetailColumn) private var showsDetailColumn

    var body: some View {
        Group {
            // In one stack this view is not on screen, and must not stand in
            // for the root list's own copy of the bot's controls.
            if showsDetailColumn, let store = BotsHandoff.shared.store, let bots = store.bots.value {
                if bots.count == 1 {
                    BotDetailView(botName: bots[0].name, isOverviewBesideList: true)
                        .environment(store)
                } else if bots.count > 1 {
                    ZStack {
                        PortalBackdropView()
                        EmptyStateView(
                            symbol: "cpu", title: "Choose an agent",
                            message: "Pick an agent to see its service, model, and persona, or a channel to see how it is configured.")
                    }
                }
            }
            // Otherwise the list beside this says what is going on: loading, no agents, or why not.
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .hermesScreenBackground()
    }
}
