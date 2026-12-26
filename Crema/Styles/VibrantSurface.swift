import AppKit
import SwiftUI

extension View {
    /// Floating-surface material for the Card on systems before macOS 26, which
    /// have no Liquid Glass (on 26 and later it takes `cardSurface`; Classic takes
    /// `matteSurface`; the notch style is opaque black — it camouflages with the
    /// hardware cutout and takes neither a material nor the border below: an edge
    /// there would draw the very outline that skin exists to hide).
    ///
    /// The material is the classic vibrancy one forced active — public, stable and
    /// focus-independent in a never-key panel, where Liquid Glass draws flat (see
    /// the design note).
    ///
    /// The edge is the surface itself: the film (`SurfaceChrome.scrim`) keeps it
    /// dark over any desktop, so it stands out from a bright one on its own, and
    /// the one stroke is an inner specular, brightest at the top and gone within
    /// the upper third, the lit-from-above highlight the material doesn't draw.
    /// No dark rim: around the filled HUD's light sweep it reads as a drawn
    /// outline. The specular is a `strokeBorder`, which is why the shape must be
    /// `InsettableShape`: it insets by half the line width so the highlight stays
    /// inside the surface. Its numbers live in `SurfaceChrome`, which the Settings
    /// tiles read as well — the edge they depict must never become a second
    /// description of this one (docs/DECISIONS.md: surface-border-2026).
    ///
    /// The outline is antialiased once. The content and the film are composited
    /// before the clip, and the material, an AppKit view masked apart from the
    /// SwiftUI layer above it, sits `materialInset` inside the outline: clipped
    /// layer by layer, the dark beneath shows through the edge pixels of a light
    /// fill, a grey fringe round the filled HUD over a bright desktop (measured
    /// with scripts/probes/hud-surface-contrast.swift, mode `edge`).
    ///
    /// Content is clipped along with the material: mid-morph, the crossfading
    /// outgoing layout can exceed the shrinking surface, and the fixed window
    /// (larger than every state) never crops anything — unclipped, that
    /// overflow ghosts outside the outline.
    ///
    /// Callers pin `.environment(\.colorScheme, .dark)` ENCLOSING this modifier
    /// — that is what flips the AppKit-backed material along with the ink; the
    /// material's own NSAppearance pin below is belt-and-braces and does not
    /// cover the ink (docs/DECISIONS.md: hud-fixed-dark-palette).
    ///
    /// design note (macOS 26, verified 2026-07; macOS 27.0.1, re-measured
    /// 2026-10-15 with scripts/probes/hud-surface-contrast.swift): the vivid Liquid
    /// Glass look in a never-key panel is only reachable via the private
    /// `set_variant:` selector (excluded by project policy); `NSGlassEffectView`
    /// exposes no active-state override, unlike this material's `state = .active`.
    /// Never-key glass draws no specular edge and is as light as this material
    /// over a white page; with semantic ink it follows the system appearance, not
    /// the backdrop. The Card's glass answers both: it strokes the rim itself and
    /// keeps white ink, under one veil (`cardSurface`).
    func vibrantSurface(in shape: some InsettableShape) -> some View {
        filmedMaterial(SurfaceChrome.scrim, in: shape)
            .overlay(shape.strokeBorder(SurfaceChrome.specularGradient, lineWidth: SurfaceChrome.specularWidth))
    }

    /// Classic's surface: the pre-Tahoe bezel, a flat grey block with the desktop
    /// barely in it and no light on its edge. The same material as
    /// `vibrantSurface`, under a denser grey film (`SurfaceChrome.matteFilm`).
    func matteSurface(in shape: some InsettableShape) -> some View {
        filmedMaterial(SurfaceChrome.matteFilm, in: shape)
    }

    private func filmedMaterial(_ film: Color, in shape: some InsettableShape) -> some View {
        background { film }
            .compositingGroup()
            .clipShape(shape)
            .background {
                VibrancyMaterial()
                    .clipShape(shape.inset(by: SurfaceChrome.materialInset))
            }
    }
}

/// The floating surface's numbers, in one place, read by the Settings tiles that
/// draw the same edge in miniature so the picture and the thing cannot drift
/// apart. Three surfaces live here. The film path's (the Card before macOS 26)
/// has its rationale on `vibrantSurface`: the film carries the
/// boundary, the specular the light, and its values are starting points to tune
/// on hardware — what must survive a retune is the shape, a dark surface lit at
/// the top (docs/DECISIONS.md: surface-border-2026). The Card's glass numbers
/// are measurements, each beside its own reading, applied by `cardSurface`
/// (docs/DECISIONS.md: the-card-is-glass). Classic's is a film alone
/// (`matteSurface`).
enum SurfaceChrome {

    /// The film between the material and the ink, which keeps the surface dark
    /// over any desktop (docs/DECISIONS.md: hud-fixed-dark-palette): set so a
    /// white page behind keeps the white ink at 4.5:1 or better, the material's
    /// worst case. The measurements live in
    /// scripts/probes/hud-surface-contrast.swift; a retune re-runs it over white.
    static let scrimOpacity: Double = 0.44
    static var scrim: Color { Color.black.opacity(scrimOpacity) }

    /// Classic's film: grey rather than black, and dense enough that the desktop's
    /// colour is a trace in it. Taste, against the old bezel's description.
    static let matteFilmWhite: Double = 0.15
    static let matteFilmOpacity: Double = 0.78
    static var matteFilm: Color { Color(white: matteFilmWhite).opacity(matteFilmOpacity) }

    /// The surface at its lightest, as the contract `scrimOpacity` is set by:
    /// white ink at the minimum over a white page. Ink held to the minimum on
    /// any desktop is held against this.
    static let whiteInkRatioOverWhitePage: Double = WCAGContrast.minimumRatio
    /// The surface at its darkest: white ink measured 19:1 over a black desktop
    /// with scripts/probes/hud-surface-contrast.swift (film 0.44, macOS 27.0.1,
    /// 2026-10-15). Invalidated by a retune of the film or the material; re-run
    /// the probe over black.
    static let whiteInkRatioOverBlackDesktop: Double = 19

    /// How far inside the outline the material stops: one device pixel on a
    /// Retina panel, the antialiased ring where the material would otherwise
    /// darken the edge of a light fill above it (`vibrantSurface`). The ring
    /// shows the film over the desktop instead, unblurred, which no eye resolves
    /// at that width.
    static let materialInset: CGFloat = 0.5

    /// The specular's opacity at the very top of the surface.
    static let specularTopOpacity: Double = 0.35

    /// The highlight ramp along the surface's height, as (fraction from the
    /// top, white opacity). It is spent within the upper third: a highlight
    /// still alive at the bottom edge stops reading as light from above and
    /// starts reading as a ring around the surface. The trailing stop is
    /// explicit — SwiftUI would extend the last color anyway, but the ramp's
    /// end is part of the contract, not an inherited default.
    static let specularStops: [(location: Double, opacity: Double)] = [
        (0, specularTopOpacity),
        (0.35, 0),
        (1, 0),
    ]
    static let specularWidth: CGFloat = 0.5

    /// The ramp's axis. Separate constants because the stop locations only mean
    /// "from the top" while these say so — swapping them lights the bottom edge
    /// with the same numbers.
    static let specularStart: UnitPoint = .top
    static let specularEnd: UnitPoint = .bottom

    /// What a Settings tile strokes: it draws ONE flat hairline where the real
    /// surface draws a ramp, so it takes the ramp's brightest point and may
    /// only go brighter — at thumbnail scale an edge that fades reads as no
    /// edge. Derived, never a literal: a forked number here paints a border the
    /// app doesn't have, in the one place the user compares the skins.
    static let tileStrokeTopOpacity: Double = specularTopOpacity

    /// The black layer over the Card's glass, one for everything it shows: enough
    /// that the indicator and the player read as one object over a pale page, light
    /// enough that the glass still takes the page's colour. Set by the player's weakest
    /// line, `glassTextInkRatioOverWhitePage`.
    static let glassVeilOpacity: Double = 0.5

    /// The same layer under Increase Contrast, which the HIG asks to deliver the
    /// minimum on its own. Measured with scripts/probes/hud-surface-contrast.swift,
    /// mode `tint`, on the shipped `.clear` glass (macOS 27.0.1, 2026-10-22):
    /// over a white page 0.5 leaves white ink at 4.28:1, 0.55 at 4.94:1 and 0.6
    /// at 5.75:1; over black, 0.55 at 19.6:1. A layer rather than the glass's
    /// tint, which darkens `.clear` (#66 at 0.6) but lightens `.regular`, so a
    /// change of glass would silently invert it. Invalidated by a run where 0.55
    /// falls under 4.5:1 over white.
    static let glassDimOpacity: Double = 0.55

    static func glassVeil(_ contrast: ColorSchemeContrast) -> Double {
        contrast == .increased ? glassDimOpacity : glassVeilOpacity
    }

    /// White ink over the dimmed glass at its lightest and darkest, measured with
    /// `glassDimOpacity` above. Both sit inside the band `whiteInkRatioOverWhitePage`
    /// and `whiteInkRatioOverBlackDesktop` bound, so ink held against that band
    /// holds on the glass under Increase Contrast.
    static let glassDimmedInkRatioOverWhitePage: Double = 4.94
    static let glassDimmedInkRatioOverBlackDesktop: Double = 19.6
    /// White ink over the veiled glass, over a white page, with no shade beside it:
    /// `glassVeilOpacity` in the same mode `tint`, read again on macOS 27.3.1,
    /// 2026-12-26. Under the 4.5:1 of text and above the 3:1 of a graphic, which is
    /// what the indicator's glyph and bar are; text never sits on it unshaded
    /// (docs/DECISIONS.md: the-card-is-glass).
    static let glassVeiledInkRatioOverWhitePage: Double = 4.28
    /// The player's weakest line there, the times: `glassSupportingInkOpacity` with
    /// its shade (`shadedOnGlass`), against the ground between its letters. Measured
    /// with scripts/probes/hud-surface-contrast.swift, mode `text` (macOS 27.3.1,
    /// 2026-12-26): title 5.24:1, artist 4.78:1, times 4.64:1. Under a veil of 0.4
    /// the title reads 4.05:1. Invalidated by a run where any of the three falls
    /// under 4.5:1.
    static let glassTextInkRatioOverWhitePage: Double = 4.64
    /// The artist's and the times' white on the glass, nearly the title's: at 0.9
    /// they read 4.45:1 and 4.32:1 on that run, so size and weight carry the
    /// hierarchy there.
    static let glassSupportingInkOpacity: Double = 0.95

    /// How far inside the outline the Card's glass, and what is drawn on it, are
    /// cut: the glass draws its own outermost pixel far darker than its body over
    /// a pale page (#8a against a #cf body down the sides, where the system's
    /// edge darkens only to #ba), the one pixel that read as a black, broken
    /// outline. Cut by more, the band left showed the page: a gap round the body
    /// over a pale page, a frame round a full filled bar over a dark one.
    /// Measured with scripts/probes/native-osd-edge.swift (macOS 27.0.1,
    /// 2026-10-23); a capture whose side edge reads differently invalidates it.
    static let glassEdgeCut: CGFloat = 0.5

    /// The rim the glass does not draw in a never-key panel: three strokes, each
    /// a vertical ramp (top, held from 35% to 75% of the height, bottom), laid so
    /// the Card's edge reads as the system OSD's, pixel by pixel from the outline
    /// in. Light alone: the glass reaches the outline but for its cut
    /// (`glassEdgeCut`), so no stroke carries the body. Measured with
    /// scripts/probes/native-osd-edge.swift on captures of both over a black page,
    /// read across the middle of each edge (macOS 27.0.1, 2026-10-23):
    ///   top, outline in      system #83 #58 #33 #2e, Card #80 #54 #2e #2d
    ///   bottom, outline in   system #63 #5d #34 #2e, Card #61 #59 #2b #2a
    ///   sides, midway        system no rim, Card no rim
    /// The system's edge is brighter at its specular spots and dimmer toward its
    /// ends (#40 #4d at the top there); the Card holds the run between. Over a
    /// coloured page the system's edge stays a thin line, which a wider, even
    /// ring does not: that ring read as a drawn outline. A capture whose edge
    /// reads differently invalidates the stops.
    static let glassRim: [RimStroke] = [
        RimStroke(width: 2, top: 0.10, middle: 0, bottom: 0.09),
        RimStroke(width: 1, top: 0.19, middle: 0, bottom: 0.23),
        RimStroke(width: 0.5, top: 0.33, middle: 0, bottom: 0.13),
    ]

    /// One stroke of the glass rim: its width and its white opacity along the
    /// top, held through the middle and along the bottom.
    struct RimStroke {
        let width: CGFloat
        let top: Double
        let middle: Double
        let bottom: Double
    }

    static let glassRimHeld: (from: Double, to: Double) = (0.35, 0.75)

    static func glassRimGradient(_ stroke: RimStroke) -> LinearGradient {
        LinearGradient(
            stops: [
                Gradient.Stop(color: Color.white.opacity(stroke.top), location: 0),
                Gradient.Stop(color: Color.white.opacity(stroke.middle), location: glassRimHeld.from),
                Gradient.Stop(color: Color.white.opacity(stroke.middle), location: glassRimHeld.to),
                Gradient.Stop(color: Color.white.opacity(stroke.bottom), location: 1),
            ],
            startPoint: specularStart,
            endPoint: specularEnd
        )
    }

    static var specularGradient: LinearGradient {
        LinearGradient(
            stops: specularStops.map {
                Gradient.Stop(color: Color.white.opacity($0.opacity), location: CGFloat($0.location))
            },
            startPoint: specularStart,
            endPoint: specularEnd
        )
    }
}

/// `NSVisualEffectView` forced to the active state so the material stays
/// vibrant even though the panel is never the key window. `.hudWindow` +
/// `.behindWindow` is the system's own HUD/overlay recipe; the panel is already
/// clear + non-opaque, which behind-window blending requires.
private struct VibrancyMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        // Pinned dark by contract, belt-and-braces with the colorScheme the
        // views force above the surface: the material must not follow a system
        // appearance the ink does not follow (docs/DECISIONS.md:
        // hud-fixed-dark-palette).
        view.appearance = NSAppearance(named: .darkAqua)
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = .hudWindow
        view.state = .active
    }
}
