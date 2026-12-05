#if DEBUG
import SwiftUI

/// `-debugFrame <preset or WxH>`: lays the whole app out in a box the size of an
/// iPhone Duo display, so a simulator can stand in for the real thing.
///
/// Measured on a Duo (iOS 27.3): both displays reserve an 84 pt strip on the
/// trailing edge for the tab bar and toolbar buttons, have no top inset, and a
/// 34 pt bottom inset.
///
///     duo-inner   951 x 669 window, regular width: two columns sharing 867 pt, strip drawn beside them.
///                 Run on an iPad Pro 13-inch simulator (regular width, large enough).
///                 The box is 70 pt taller than the Duo's window because an iPad
///                 puts its tab bar across the top, which the Duo does not.
///     duo-outer   461 x 678 window, compact width: one stack, 377 pt of usable width.
///                 Run on an iPhone 17 Pro Max simulator. The box is the usable
///                 area, plus the height an iPhone's bottom tab bar takes.
///     <W>x<H>     any other size; add `-debugFrameTrailing <points>` for the strip.
///
/// The box cannot change the size class, which comes from the simulator's own
/// window: that is why the inner preset needs an iPad and the outer an iPhone.
struct DebugFrameModifier: ViewModifier {
    func body(content: Content) -> some View {
        if let box = DebugLaunchOptions.frame {
            ZStack(alignment: .topLeading) {
                Color(white: 0.4).ignoresSafeArea()
                HStack(spacing: 0) {
                    // The app gets the window less the strip, which is what it gets on the Duo.
                    // (Padding the safe area instead does not reach a split view's detail column.)
                    content
                        .frame(width: box.size.width - box.trailing, height: box.size.height)
                        .clipped()
                    // Where the Duo's control strip sits.
                    Color.black.opacity(0.55).frame(width: box.trailing, height: box.size.height)
                }
            }
        } else {
            content
        }
    }
}

extension DebugLaunchOptions {
    struct Frame {
        var size: CGSize
        var trailing: CGFloat
    }

    static var frame: Frame? {
        guard let text = UserDefaults.standard.string(forKey: "debugFrame") else { return nil }
        switch text {
        case "duo-inner": return Frame(size: CGSize(width: 951, height: 739), trailing: 84)
        case "duo-outer": return Frame(size: CGSize(width: 377, height: 727), trailing: 0)
        default:
            let parts = text.lowercased().split(separator: "x").compactMap { Double($0) }
            guard parts.count == 2 else { return nil }
            let trailing = UserDefaults.standard.double(forKey: "debugFrameTrailing")
            return Frame(size: CGSize(width: parts[0], height: parts[1]), trailing: trailing)
        }
    }
}
#endif
