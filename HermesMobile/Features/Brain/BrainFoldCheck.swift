#if DEBUG
import SwiftUI
import UIKit

/// `…/fold/<seconds>`: stands in for an iPhone Duo being opened or closed while
/// a Brain screen is on show.
///
/// A simulator cannot be folded. What folding does to the app is switch its
/// window between compact and regular width, which collapses the tab's two
/// columns into one stack or spreads the stack into two columns. This does the
/// same to the window from inside, after a delay, so a screenshot taken
/// afterwards shows whether the open screen, its scroll position and any text
/// being typed carried over.
///
/// Debug builds only, and only when the route asks. The app itself never
/// overrides a size class.
enum BrainFoldCheck {
    private static var didStart = false

    static func startIfAsked() {
        guard !didStart, let delay = BrainLaunch.current.foldDelay else { return }
        didStart = true
        Task {
            try? await Task.sleep(for: .seconds(delay))
            for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
                for window in scene.windows {
                    let isWide = window.traitCollection.horizontalSizeClass == .regular
                    window.traitOverrides.horizontalSizeClass = isWide ? .compact : .regular
                }
            }
        }
    }
}
#endif
