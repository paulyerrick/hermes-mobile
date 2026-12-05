import HermesKit
import SwiftUI

/// What the Threads tab's detail column shows before anything has been opened
/// (two-column layout only: the iPhone Duo's inner display). It is the root of
/// the detail column's stack, so it has a navigation bar of its own.
///
/// It never opens a thread by itself: opening one can mark it read, and a
/// screen pushed here would be what shows when the device is closed.
struct ThreadsDetailPlaceholder: View {
    @Environment(AppModel.self) private var app
    @State private var isChoosingBot = false

    var body: some View {
        EmptyStateView(
            symbol: "bubble.left.and.bubble.right", title: "No thread open",
            message: "Pick a thread from the list to read it or carry it on, or start a new one with \(app.threadsAgentName).",
            actionTitle: "New thread"
        ) {
            if app.threadsHasSeveralBots {
                // More than one bot: ask which one the new thread is with.
                isChoosingBot = true
            } else {
                ThreadsCompose.shared.newThread(profile: nil)
            }
        }
        .confirmationDialog("New thread with", isPresented: $isChoosingBot, titleVisibility: .visible) {
            ForEach(app.profiles) { bot in
                Button(bot.title) { ThreadsCompose.shared.newThread(profile: bot.name) }
            }
            Button("Cancel", role: .cancel) {}
        }
        .hermesScreenBackground()
    }
}
