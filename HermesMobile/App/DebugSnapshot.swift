#if DEBUG
import SwiftUI
import UIKit

/// `-debugSnapshot <name>`: a debug build photographs its own window and writes
/// the picture, with layout measurements, into `Documents/snapshots/`.
///
/// This is how layout gets checked on a real iPhone Duo, whose screens the Mac
/// cannot see:
///
///     xcrun devicectl device process launch --device <id> --terminate-existing \
///         com.example.hermesmobile -debugTab threads -debugSnapshot threads
///     xcrun devicectl device copy from --device <id> --domain-type appDataContainer \
///         --domain-identifier com.example.hermesmobile \
///         --source Documents/snapshots --destination ./shots
///
/// A new snapshot is written whenever the window changes size, so opening or
/// closing the device records both displays in one launch. File names carry the
/// window size: `threads-626x890.png` and `threads-626x890.json`.
enum DebugSnapshot {
    /// What the Duo-only APIs last reported. Empty on other devices and SDKs.
    static var duo: [String: String] = [:]
    /// Part of the file name when the hinge is known, e.g. `fullyOpen180`, so
    /// each pose keeps its own picture.
    static var pose: String?

    /// `frame` is nil for the ordinary picture and 1, 2, … for the pictures of a
    /// series, which are named `<name>-f01` and so on.
    static func capture(name: String, frame: Int? = nil) {
        _ = clearedIfAsked
        let name = frame.map { name + String(format: "-f%02d", $0) } ?? name
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first,
              let window = scene.windows.first(where: \.isKeyWindow) ?? scene.windows.first
        else { return }

        let bounds = window.bounds
        let image = UIGraphicsImageRenderer(bounds: bounds).image { _ in
            window.drawHierarchy(in: bounds, afterScreenUpdates: true)
        }

        let traits = window.traitCollection
        let insets = window.safeAreaInsets
        let margins = window.directionalLayoutMargins
        var metrics: [String: Any] = [
            "name": name,
            "window": ["width": bounds.width, "height": bounds.height],
            "screen": [
                "width": scene.screen.bounds.width, "height": scene.screen.bounds.height,
                "nativeWidth": scene.screen.nativeBounds.width, "nativeHeight": scene.screen.nativeBounds.height,
                "scale": scene.screen.scale,
            ],
            "horizontalSizeClass": describe(traits.horizontalSizeClass),
            "verticalSizeClass": describe(traits.verticalSizeClass),
            "idiom": traits.userInterfaceIdiom == .phone ? "phone" : "other(\(traits.userInterfaceIdiom.rawValue))",
            "orientation": describe(scene.effectiveGeometry.interfaceOrientation),
            "safeArea": ["top": insets.top, "leading": insets.left, "bottom": insets.bottom, "trailing": insets.right],
            "layoutMargins": [
                "top": margins.top, "leading": margins.leading, "bottom": margins.bottom, "trailing": margins.trailing,
            ],
            "contentSizeCategory": traits.preferredContentSizeCategory.rawValue,
            "os": ProcessInfo.processInfo.operatingSystemVersionString,
            "builtWithDuoSDK": builtWithDuoSDK,
        ]
        if !duo.isEmpty { metrics["duo"] = duo }

        let directory = URL.documentsDirectory.appending(path: "snapshots", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let stem = "\(name)-\(Int(bounds.width))x\(Int(bounds.height))" + (pose.map { "-" + $0 } ?? "")
        let json = try? JSONSerialization.data(withJSONObject: metrics, options: [.prettyPrinted, .sortedKeys])
        // Encoding a full-size PNG takes long enough to stall whatever is moving
        // on screen, so a series does it off the main thread.
        let write = { @Sendable in
            try? image.pngData()?.write(to: directory.appending(path: stem + ".png"))
            if frame == nil { try? json?.write(to: directory.appending(path: stem + ".json")) }
        }
        if frame == nil { write() } else { Task.detached(priority: .utility) { write() } }
    }

    /// `-debugSnapshotReset YES`: empty the snapshots folder before this launch's
    /// first picture, so a long run does not keep copying old pictures back.
    private static let clearedIfAsked: Bool = {
        guard UserDefaults.standard.bool(forKey: "debugSnapshotReset") else { return false }
        try? FileManager.default.removeItem(at: URL.documentsDirectory.appending(path: "snapshots", directoryHint: .isDirectory))
        return true
    }()

    private static var builtWithDuoSDK: Bool {
        #if compiler(>=6.4)
        true
        #else
        false
        #endif
    }

    private static func describe(_ sizeClass: UIUserInterfaceSizeClass) -> String {
        switch sizeClass {
        case .compact: "compact"
        case .regular: "regular"
        default: "unspecified"
        }
    }

    private static func describe(_ orientation: UIInterfaceOrientation) -> String {
        switch orientation {
        case .portrait: "portrait"
        case .portraitUpsideDown: "portraitUpsideDown"
        case .landscapeLeft: "landscapeLeft"
        case .landscapeRight: "landscapeRight"
        default: "unknown"
        }
    }
}

/// Bumped by the Duo probe when the pose changes, to trigger a new snapshot.
@Observable
final class DebugSnapshotTrigger {
    static let shared = DebugSnapshotTrigger()
    var revision = 0
}

private struct SnapshotMoment: Equatable {
    var size: CGSize
    var revision: Int
}

/// Takes a snapshot a few seconds after launch, and again after every change of
/// window size or (on an iPhone Duo) pose.
struct DebugSnapshotModifier: ViewModifier {
    let name: String
    let delay: Double
    /// How many more pictures to take after the first, and how far apart.
    var seriesCount = 0
    var seriesInterval = 0.5

    func body(content: Content) -> some View {
        if name.isEmpty {
            content
        } else {
            content
                .background {
                    GeometryReader { proxy in
                        Color.clear
                            .task(id: SnapshotMoment(size: proxy.size, revision: DebugSnapshotTrigger.shared.revision)) {
                                try? await Task.sleep(for: .seconds(delay))
                                guard !Task.isCancelled else { return }
                                DebugSnapshot.capture(name: name)
                                for frame in 0..<seriesCount {
                                    try? await Task.sleep(for: .seconds(seriesInterval))
                                    guard !Task.isCancelled else { return }
                                    DebugSnapshot.capture(name: name, frame: frame + 1)
                                }
                            }
                    }
                    .ignoresSafeArea()
                }
                .background { duoProbe }
                // Keep the screen on while a snapshot run is in progress.
                .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        }
    }

    @ViewBuilder private var duoProbe: some View {
        #if compiler(>=6.4)
        if #available(iOS 27.1, *) {
            DuoProbe()
        }
        #endif
    }
}

#if compiler(>=6.4)
/// Records what the iPhone Duo APIs report: the hinge, the regions the system
/// reserves (the fold, the camera), and which side a vertical toolbar is on.
@available(iOS 27.1, *)
private struct DuoProbe: View {
    @Environment(\.toolbarVerticalEdge) private var toolbarVerticalEdge

    var body: some View {
        GeometryReader { proxy in
            Color.clear
                .onChange(of: regions(proxy), initial: true) { _, new in
                    for (key, value) in new { DebugSnapshot.duo[key] = value }
                    DebugSnapshotTrigger.shared.revision += 1
                }
        }
        .ignoresSafeArea()
        .onChange(of: toolbarVerticalEdge, initial: true) { _, edge in
            DebugSnapshot.duo["toolbarVerticalEdge"] = edge.map { $0 == .leading ? "leading" : "trailing" } ?? "none"
        }
        .onHingeChange { _, context in
            guard let hinge = context.hinge else {
                DebugSnapshot.duo["hinge"] = "unavailable"
                return
            }
            let status =
                switch hinge.status {
                case .closed: "closed"
                case .partiallyOpen: "partiallyOpen"
                case .fullyOpen: "fullyOpen"
                default: "unknown"
                }
            let degrees = Int(hinge.angle.degrees.rounded())
            DebugSnapshot.duo["hinge"] = "\(status), \(degrees)°"
            // A new picture for each pose, and for each 30° step while partly open.
            let pose = status + String(degrees / 30 * 30)
            if DebugSnapshot.pose != pose {
                DebugSnapshot.pose = pose
                DebugSnapshotTrigger.shared.revision += 1
            }
        }
    }

    private func regions(_ proxy: GeometryProxy) -> [String: String] {
        var result: [String: String] = [:]
        for (label, kind) in [("division", ReservedRegion.Kind.division), ("occlusion", .occlusion)] {
            let found = proxy.reservedRegions(kind: kind, options: [.includeInactive])
            result[label] = found.isEmpty
                ? "none"
                : found.map { region in
                    let f = region.frame
                    return "\(region.isActive ? "active" : "inactive") x\(Int(f.minX)) y\(Int(f.minY)) w\(Int(f.width)) h\(Int(f.height))"
                }.joined(separator: "; ")
        }
        return result
    }
}
#endif
#endif
