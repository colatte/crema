import SwiftUI

/// The notch surface outline: a rounded rectangle whose bottom corners flare
/// more than its top (the signature "liquid dripping
/// from the hardware" look; the top meets the bezel, the base rounds off).
/// Radii are clamped so they never exceed the rect.
///
/// `depth` is how far down from the rect's top the outline reaches, in points and
/// never as a share of the rect: a surface coming back in another layout changes its
/// rect in the same pass, and a share would carry that travel too and cancel the
/// spring's bounce. A spring may take it past the rect, drawing below it. Nil is
/// the rect's own height.
struct NotchShape: Shape {
    var topRadius: CGFloat
    var bottomRadius: CGFloat
    var depth: CGFloat?

    /// Interpolate the radii when the surface morphs between compact and expanded,
    /// and the depth then and when it leaves the slit or goes back into it.
    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, CGFloat> {
        get { AnimatablePair(AnimatablePair(topRadius, bottomRadius), depth ?? 0) }
        set {
            topRadius = newValue.first.first
            bottomRadius = newValue.first.second
            if depth != nil { depth = newValue.second }
        }
    }

    func path(in full: CGRect) -> Path {
        var rect = full
        rect.size.height = max(0, depth ?? full.height)
        guard rect.height > 0 else { return Path() }
        let top = Self.radius(topRadius, in: rect.size)
        let bottom = Self.radius(bottomRadius, in: rect.size)

        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + top))
        path.addArc(
            center: CGPoint(x: rect.minX + top, y: rect.minY + top),
            radius: top, startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false
        )
        path.addLine(to: CGPoint(x: rect.maxX - top, y: rect.minY))
        path.addArc(
            center: CGPoint(x: rect.maxX - top, y: rect.minY + top),
            radius: top, startAngle: .degrees(270), endAngle: .degrees(0), clockwise: false
        )
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - bottom))
        path.addArc(
            center: CGPoint(x: rect.maxX - bottom, y: rect.maxY - bottom),
            radius: bottom, startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false
        )
        path.addLine(to: CGPoint(x: rect.minX + bottom, y: rect.maxY))
        path.addArc(
            center: CGPoint(x: rect.minX + bottom, y: rect.maxY - bottom),
            radius: bottom, startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false
        )
        path.closeSubpath()
        return path
    }

    /// How far down the outline's sides run before its bottom corners start.
    func straightDepth(in width: CGFloat) -> CGFloat? {
        depth.map { $0 - Self.radius(bottomRadius, in: CGSize(width: width, height: max(0, $0))) }
    }

    private static func radius(_ radius: CGFloat, in size: CGSize) -> CGFloat {
        min(max(0, radius), min(size.width, size.height) / 2)
    }
}

/// The square black band behind the notch's outline, over the slit's own height:
/// it covers the cutout's rounded corners, which the outline's do not reach. It ends
/// where the outline's own bottom corners begin, so on the way across the slit its
/// square corners never stick out beside them.
struct NotchSlitBand: Shape {
    var slitHeight: CGFloat
    var outline: NotchShape

    var animatableData: NotchShape.AnimatableData {
        get { outline.animatableData }
        set { outline.animatableData = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let height = min(slitHeight, outline.straightDepth(in: rect.width) ?? slitHeight)
        guard height > 0 else { return Path() }
        return Path(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: height))
    }
}
