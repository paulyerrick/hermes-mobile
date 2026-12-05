#if DEBUG
import QuartzCore
import SwiftUI

/// Counts frames that arrived late while a screen is on show.
///
/// The simulator cannot be watched for smoothness by eye from a screenshot, so
/// the `…/frames` debug route puts this count on screen, where a UI test can
/// read it before and after scrolling a long document. A frame is "late" when
/// the gap since the previous one is more than one and a half refresh
/// intervals, which is what a stall on the main thread looks like.
@Observable
final class BrainFrameMeter: NSObject {
    private(set) var summary = "frames 0 late 0 worst 0ms"

    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var previous: CFTimeInterval = 0
    @ObservationIgnored private var frames = 0
    @ObservationIgnored private var late = 0
    @ObservationIgnored private var worst: CFTimeInterval = 0

    func start() {
        guard link == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stop() {
        link?.invalidate()
        link = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        defer { previous = link.timestamp }
        guard previous > 0 else { return }
        let gap = link.timestamp - previous
        frames += 1
        if gap > link.duration * 1.5 { late += 1 }
        worst = max(worst, gap)
        if frames % 20 == 0 {
            summary = "frames \(frames) late \(late) worst \(Int((worst * 1000).rounded()))ms"
        }
    }
}

private struct BrainFrameMeterModifier: ViewModifier {
    @State private var meter = BrainFrameMeter()

    func body(content: Content) -> some View {
        if BrainLaunch.current.parts.contains("frames") {
            content
                .overlay(alignment: .topTrailing) {
                    Text(meter.summary)
                        .font(.hermesMonoSmall)
                        .foregroundStyle(.hermesInk)
                        .padding(Spacing.xs)
                        .background(.hermesSurfaceSunken, in: RoundedRectangle(cornerRadius: Radius.sm))
                        .padding(Spacing.sm)
                        .accessibilityIdentifier("brain-frames")
                        .allowsHitTesting(false)
                }
                .onAppear { meter.start() }
                .onDisappear { meter.stop() }
        } else {
            content
        }
    }
}

extension View {
    /// `…/frames`: shows a running count of late frames on this screen.
    func brainFrameMeter() -> some View {
        modifier(BrainFrameMeterModifier())
    }
}
#endif
