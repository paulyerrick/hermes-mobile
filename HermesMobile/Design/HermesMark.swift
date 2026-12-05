import SwiftUI

/// The app's mark: a wing of three feathers, the same drawing as the app icon.
///
///     HermesMark().fill(.hermesAccent).frame(width: 64, height: 64)
struct HermesMark: Shape {
    nonisolated func path(in rect: CGRect) -> Path {
        // Geometry is authored on the icon's 1024 grid; the wing's bounding box
        // there is roughly x 221...827, y 268...787.
        let box = CGRect(x: 221, y: 268, width: 606, height: 519)
        let scale = min(rect.width / box.width, rect.height / box.height)
        let offset = CGPoint(
            x: rect.midX - box.midX * scale,
            y: rect.midY - box.midY * scale
        )
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: x * scale + offset.x, y: y * scale + offset.y)
        }

        // root, tip, leading-edge control, trailing-edge control
        let feathers: [(CGPoint, CGPoint, CGPoint, CGPoint)] = [
            (point(236, 548), point(812, 286), point(404, 262), point(600, 486)),
            (point(268, 668), point(720, 474), point(410, 446), point(560, 632)),
            (point(316, 772), point(612, 650), point(410, 610), point(500, 760)),
        ]

        var wing = Path()
        for (root, tip, leading, trailing) in feathers {
            var feather = Path()
            feather.move(to: root)
            feather.addQuadCurve(to: tip, control: leading)
            feather.addQuadCurve(to: root, control: trailing)
            feather.closeSubpath()
            // The icon strokes each feather's outline in the fill color to round
            // its root and soften its tip. Here that stroke is merged into the
            // feather so the mark stays one solid shape under any fill rule.
            let outline = feather.strokedPath(StrokeStyle(lineWidth: 30 * scale, lineCap: .round, lineJoin: .round))
            wing = wing.union(feather).union(outline)
        }
        return wing
    }
}

#Preview("HermesMark") {
    VStack(spacing: Spacing.xl) {
        HermesMark().fill(.hermesAccent).frame(width: 120, height: 120)
        HermesMark().fill(.hermesInk).frame(width: 44, height: 44)
        HermesMark().fill(.hermesOnAccent).frame(width: 64, height: 64)
            .padding(Spacing.lg)
            .background(.hermesAccentFill, in: RoundedRectangle(cornerRadius: Radius.lg))
    }
    .padding()
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(.hermesBackground)
}
