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
    @State private var isChoosing = false

    private var targets: [ThreadsComposeTarget] { app.threadsComposeTargets }

    var body: some View {
        EmptyStateView(
            symbol: "bubble.left.and.bubble.right", title: "No thread open",
            message: "Pick a thread from the list to read it or carry it on, or start a new one with \(app.threadsAgentName).",
            actionTitle: "New thread"
        ) {
            if targets.count > 1 {
                // More than one bot or Mac: ask where the new thread starts.
                isChoosing = true
            } else {
                ThreadsCompose.shared.newThread(profile: nil, instanceID: targets.first?.instanceID)
            }
        }
        .confirmationDialog(app.threadsHasSeveralMacs ? "New thread on" : "New thread with", isPresented: $isChoosing, titleVisibility: .visible) {
            ForEach(targets) { target in
                Button(target.title(namingMac: app.threadsHasSeveralMacs)) {
                    ThreadsCompose.shared.newThread(profile: target.profile, instanceID: target.instanceID)
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .hermesScreenBackground()
    }
}
