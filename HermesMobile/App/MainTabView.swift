import SwiftUI

/// The paired app: five tabs, each a list beside the screen opened from it.
///
/// Every tab is a `NavigationSplitView`. Where the window is narrow (an iPhone,
/// the iPhone Duo's outer display) the split view collapses into one stack and
/// behaves exactly like a `NavigationStack`. Where it is wide (the Duo's inner
/// display) the tab's root list stays on the left and whatever it opens shows on
/// the right. Because it is the same view in both cases, opening or closing the
/// device keeps the open screen, the scroll position and any text being typed.
///
/// To build a feature, replace the body of its root view
/// (`Features/<Name>/<Name>RootView.swift`). The root sets its own
/// `.navigationTitle`, pushes with `NavigationLink(value:)` and
/// `.navigationDestination`, and adds toolbar items freely. The shell
/// contributes the connection indicator to every root's toolbar. What the
/// detail column shows before anything is opened is the feature's own
/// `<Name>DetailPlaceholder` view.
struct MainTabView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        TabView(selection: $app.selectedTab) {
            Tab("Threads", systemImage: "bubble.left.and.bubble.right", value: AppTab.threads) {
                TabColumns { ThreadsRootView() } placeholder: { ThreadsDetailPlaceholder() }
            }
            Tab("Bots", systemImage: "person.2", value: AppTab.bots) {
                TabColumns { BotsRootView() } placeholder: { BotsDetailPlaceholder() }
            }
            Tab("Automations", systemImage: "calendar.badge.clock", value: AppTab.automations) {
                TabColumns { AutomationsRootView() } placeholder: { AutomationsDetailPlaceholder() }
            }
            Tab("Brain", systemImage: "brain", value: AppTab.brain) {
                TabColumns { BrainRootView() } placeholder: { BrainDetailPlaceholder() }
            }
            Tab("System", systemImage: "server.rack", value: AppTab.system) {
                TabColumns { SystemRootView() } placeholder: { SystemDetailPlaceholder() }
            }
        }
    }
}

#Preview("Paired") {
    MainTabView()
        .environment(AppModel())
        .tint(.hermesAccent)
}
