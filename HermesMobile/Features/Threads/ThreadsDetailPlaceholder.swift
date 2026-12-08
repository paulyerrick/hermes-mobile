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
        ZStack {
            PortalBackdropView()

            VStack(spacing: Spacing.lg) {
                PortalWordmarkHeader(subtitle: "// NOUS RESEARCH", alignment: .center)

                VStack(spacing: Spacing.sm) {
                    Text("Pick a chat from the sidebar or start a new conversation with \(app.threadsAgentName).")
                        .font(.hermesCallout)
                        .foregroundStyle(.hermesInkSecondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 340)
                }

                Button("New chat") {
                    if targets.count > 1 {
                        isChoosing = true
                    } else {
                        ThreadsCompose.shared.newThread(profile: nil, instanceID: targets.first?.instanceID)
                    }
                }
                .buttonStyle(.hermesPrimary)
                .frame(maxWidth: 220)
            }
            .padding(Spacing.xl)
        }
        .confirmationDialog(app.threadsHasSeveralMacs ? "New chat on" : "New chat with", isPresented: $isChoosing, titleVisibility: .visible) {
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
