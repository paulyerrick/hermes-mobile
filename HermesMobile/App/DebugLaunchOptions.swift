#if DEBUG
import SwiftUI

/// Launch arguments that put a debug build straight into a given screen, for
/// screenshots and simulator checks (the simulator has no camera to scan with):
///
///     xcrun simctl launch booted com.example.hermesmobile -debugPairingSheet paste -debugPasteText "hermesmobile://…"
///
/// Compiled out of release builds.
nonisolated enum DebugLaunchOptions {
    /// `paste` or `scanner`: open that pairing sheet at launch.
    static var pairingSheet: String? {
        UserDefaults.standard.string(forKey: "debugPairingSheet")
    }

    /// Text to pre-fill the paste sheet with.
    static var pasteText: String? {
        UserDefaults.standard.string(forKey: "debugPasteText")
    }

    /// `-debugGallery YES`: show the design-system gallery instead of the app.
    static var showsGallery: Bool {
        UserDefaults.standard.bool(forKey: "debugGallery")
    }

    /// A gallery section title (e.g. `Buttons`) to start scrolled to.
    static var galleryAnchor: String? {
        UserDefaults.standard.string(forKey: "debugGalleryAnchor")
    }

    /// `-debugPairingLink hermesmobile://pair?…`: pair at launch without any taps
    /// (the link is still verified against the Mac first).
    static var pairingLink: String? {
        UserDefaults.standard.string(forKey: "debugPairingLink")
    }

    /// `-debugInstances sample` (or `sample-online`, `sample-twins`): two made-up
    /// Macs in place of the paired ones, on every tab. See `DebugInstances`.
    static var instances: String? {
        UserDefaults.standard.string(forKey: "debugInstances")
    }

    /// `-debugTab bots`: start on that tab (`threads`, `bots`, `automations`,
    /// `brain`, `system`).
    static var tab: AppTab? {
        UserDefaults.standard.string(forKey: "debugTab").flatMap(AppTab.init(rawValue:))
    }

    /// `-debugRoute <text>`: a free-form hint each feature may read to open one of
    /// its own screens at launch (for example `first` to push the first row's
    /// detail). Features decide what their routes mean.
    static var route: String? {
        UserDefaults.standard.string(forKey: "debugRoute")
    }

    /// `-debugSnapshot <name>`: write a picture of the app's own window, with
    /// layout measurements, to `Documents/snapshots/` (see `DebugSnapshot`).
    static var snapshotName: String? {
        UserDefaults.standard.string(forKey: "debugSnapshot")
    }

    /// `-debugSnapshotDelay 6`: seconds to wait before each snapshot (default 4).
    static var snapshotDelay: Double {
        let value = UserDefaults.standard.double(forKey: "debugSnapshotDelay")
        return value > 0 ? value : 4
    }

    /// `-debugSnapshotSeries 20`: after the first snapshot, take this many more
    /// (`<name>-f01`, `-f02`, …), for recording something that moves, such as a
    /// reply streaming in.
    static var snapshotSeries: Int {
        max(0, UserDefaults.standard.integer(forKey: "debugSnapshotSeries"))
    }

    /// `-debugSnapshotEvery 0.4`: seconds between the pictures of a series (default 0.5).
    static var snapshotEvery: Double {
        let value = UserDefaults.standard.double(forKey: "debugSnapshotEvery")
        return value > 0 ? value : 0.5
    }

    /// `-debugAppearance dark` or `light`: show the app that way whatever the
    /// device is set to, so a snapshot run need not change the phone's settings.
    static var appearance: ColorScheme? {
        switch UserDefaults.standard.string(forKey: "debugAppearance") {
        case "dark": .dark
        case "light": .light
        default: nil
        }
    }

    /// The parts of a `/`-separated route: `-debugRoute detail/logs` → ["detail", "logs"].
    static var routeParts: [String] {
        route?.split(separator: "/").map(String.init) ?? []
    }
}
#endif
