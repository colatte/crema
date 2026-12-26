import SwiftUI

extension View {
    /// The Card's floating surface. On macOS 26 and later it is Liquid Glass, the
    /// material the system's own volume and brightness OSD is drawn in, so the
    /// Card reads as the system's, with the system's rim drawn by hand because a
    /// never-key panel's glass draws none. The glass is `.clear` under one light
    /// veil (`SurfaceChrome.glassVeil`), the same for the indicator and the player,
    /// so the Card is one object whatever it shows; the text on it carries its own
    /// shade (`shadedOnGlass`). Systems before macOS 26 have no
    /// glass and keep `vibrantSurface`, dark under both (docs/DECISIONS.md:
    /// the-card-is-glass, where the measurements are).
    @ViewBuilder
    func cardSurface(in shape: some InsettableShape) -> some View {
        if #available(macOS 26, *) {
            modifier(GlassCardSurface(shape: shape))
        } else {
            vibrantSurface(in: shape)
        }
    }

    /// A soft dark halo hugging text and small glyphs where they sit on the Card's
    /// glass, and nothing anywhere else: the veil alone leaves white text faint
    /// over a pale page, and a veil dark enough for it would hide the glass.
    func shadedOnGlass() -> some View { modifier(GlassInkShade()) }
}

extension ShapeStyle where Self == AnyShapeStyle {
    /// The title's ink. `.primary` is not full white on a dark surface, and over a
    /// pale page the glass has no contrast to spare for it.
    static func titleInk(onGlass: Bool) -> AnyShapeStyle {
        onGlass ? AnyShapeStyle(.white) : AnyShapeStyle(.primary)
    }

    /// The weaker of a pair of labels. On the Card's glass it is held nearer white
    /// than `.secondary`: that style lets the body through, and over a pale page the
    /// body is a mid grey (`SurfaceChrome.glassSupportingInkOpacity`).
    static func supportingInk(onGlass: Bool) -> AnyShapeStyle {
        onGlass ? AnyShapeStyle(.white.opacity(SurfaceChrome.glassSupportingInkOpacity)) : AnyShapeStyle(.secondary)
    }
}

private struct GlassInkShade: ViewModifier {
    @Environment(\.surfaceIsGlass) private var onGlass

    func body(content: Content) -> some View {
        if onGlass {
            content
                .shadow(color: .black.opacity(0.45), radius: 2)
                .shadow(color: .black.opacity(0.35), radius: 6)
        } else {
            content
        }
    }
}

@available(macOS 26, *)
private struct GlassCardSurface<S: InsettableShape>: ViewModifier {
    let shape: S
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        // What draws on the glass reads it: a recess tuned for a dark surface
        // would cut a groove into a pale one (CapsuleTrack). The veil sits
        // under the content and over the glass, so the glass still blurs what
        // is behind it.
        content
            .environment(\.surfaceIsGlass, true)
            .background { Color.black.opacity(SurfaceChrome.glassVeil(contrast)) }
            // Composited and clipped once, as `vibrantSurface` does: the light
            // fill's edge pixels must not show the glass beneath them as a ring.
            // Clipped where the glass is, so the two share one edge.
            .compositingGroup()
            .clipShape(shape.inset(by: SurfaceChrome.glassEdgeCut))
            // The glass to the outline, its own darker outermost pixel cut away
            // (`SurfaceChrome.glassEdgeCut`). No shadow: the system's OSD casts
            // none.
            .background {
                Color.clear
                    .glassEffect(.clear, in: shape)
                    .clipShape(shape.inset(by: SurfaceChrome.glassEdgeCut))
            }
            .overlay {
                let rim = SurfaceChrome.glassRim
                ZStack {
                    ForEach(rim.indices, id: \.self) { index in
                        shape.strokeBorder(SurfaceChrome.glassRimGradient(rim[index]), lineWidth: rim[index].width)
                    }
                }
            }
    }
}

private struct SurfaceIsGlassKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Whether the surface underneath is the Card's Liquid Glass, which follows
    /// the page behind it instead of staying dark (`cardSurface`).
    var surfaceIsGlass: Bool {
        get { self[SurfaceIsGlassKey.self] }
        set { self[SurfaceIsGlassKey.self] = newValue }
    }
}
