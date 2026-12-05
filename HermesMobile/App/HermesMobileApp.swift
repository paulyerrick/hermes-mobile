import SwiftUI

@main
struct HermesMobileApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            content
                .environment(model)
                .tint(.hermesAccent)
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active: model.sceneDidBecomeActive()
            case .background: model.sceneDidEnterBackground()
            default: break
            }
        }
    }

    @ViewBuilder private var content: some View {
        #if DEBUG
        Group {
            if DebugLaunchOptions.showsGallery {
                DesignGallery()
            } else {
                RootView()
            }
        }
        .modifier(DebugFrameModifier())
        .modifier(
            DebugSnapshotModifier(
                name: DebugLaunchOptions.snapshotName ?? "", delay: DebugLaunchOptions.snapshotDelay,
                seriesCount: DebugLaunchOptions.snapshotSeries, seriesInterval: DebugLaunchOptions.snapshotEvery)
        )
        .preferredColorScheme(DebugLaunchOptions.appearance)
        #else
        RootView()
        #endif
    }
}
