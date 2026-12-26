import CoreGraphics
import Foundation
import Testing
@testable import Crema

/// Pins the couplings between the calibratable animation values and the fixed
/// window/click machinery — every value invites hardware retuning, and these
/// are the retunes that would silently break geometry the tests otherwise
/// never see.
struct SurfaceAnimationTests {

    @Test func overshootHeadroomContainsTheOpenSpringsPeak() {
        // A critically underdamped spring overshoots by exp(-ζπ/√(1-ζ²)) of the
        // travelled delta; the fixed window only has `overshootHeadroom` of
        // room past the expanded frame before the morph clips at its edge.
        let damping = SurfaceAnimation.openDamping
        let overshootFraction = exp(-damping * .pi / (1 - damping * damping).squareRoot())

        let deltas: [CGFloat] = [
            NotchMetrics.expandedDrop - NotchMetrics.compactDrop,
            CardMetrics.expanded.height - CardMetrics.compact.height,
            // Largest per-side width travels of the hugging surface (the
            // surface is center-anchored, so each side moves half the delta):
            // a track change morphing a floor-hugging compact to the ceiling,
            // and a short-title hover expand crossing floors.
            (CardMetrics.compactMaxWidth - CardMetrics.compactMinWidth) / 2,
            (CardMetrics.expandedMinWidth - CardMetrics.compactMinWidth) / 2,
        ]
        for delta in deltas {
            #expect(overshootFraction * delta <= SurfaceAnimation.overshootHeadroom)
        }
    }

    @Test func theNotchsBounceStaysInTheWindowAndInItsHoverBand() {
        let damping = SurfaceAnimation.emergeDamping
        let overshootFraction = exp(-damping * .pi / (1 - damping * damping).squareRoot())
        // The tallest slit in the fixtures is 32 pt; 40 leaves room for a deeper one.
        let travel = 40 + NotchMetrics.expandedDrop
        #expect(overshootFraction * travel <= SurfaceAnimation.overshootHeadroom)
        #expect(overshootFraction * travel <= NotchStyle().hoverExitMargins.bottom)
    }

    @Test func theNotchsOutlineSpringsAcrossTheEmptyBoundary() {
        typealias Motion = SurfaceAnimation
        #expect(Motion.notchOutline(fromEmpty: true, toEmpty: false, expanding: false, isHUD: false, reduceMotion: false) == Motion.emerge)
        #expect(Motion.notchOutline(fromEmpty: true, toEmpty: false, expanding: true, isHUD: false, reduceMotion: false) == Motion.emerge)
        // Back up on the spring that cannot bounce against the menu bar.
        #expect(Motion.notchOutline(fromEmpty: false, toEmpty: true, expanding: false, isHUD: false, reduceMotion: false) == Motion.close)
        // Between visible layouts it is the geometry every skin has, the HUD's included.
        #expect(Motion.notchOutline(fromEmpty: false, toEmpty: false, expanding: true, isHUD: false, reduceMotion: false) == Motion.open)
        #expect(Motion.notchOutline(fromEmpty: false, toEmpty: false, expanding: false, isHUD: true, reduceMotion: false) == Motion.close)
    }

    @Test func aHUDLeavesTheSlitQuickerThanThePlayer() {
        typealias Motion = SurfaceAnimation
        #expect(Motion.notchOutline(fromEmpty: true, toEmpty: false, expanding: false, isHUD: true, reduceMotion: false) == Motion.emergeHUD)
        #expect(Motion.emergeHUDResponse < Motion.openResponse)
    }

    @Test(arguments: [(true, false), (false, true), (false, false)])
    func theNotchsOutlineLandsDryUnderReduceMotion(fromEmpty: Bool, toEmpty: Bool) {
        #expect(SurfaceAnimation.notchOutline(fromEmpty: fromEmpty, toEmpty: toEmpty, expanding: true, isHUD: true, reduceMotion: true) == nil)
    }

    // MARK: - Geometry provenance (appear/disappear snaps, morph between visible)

    @Test func appearanceFromHiddenSnapsGeometry() {
        // Either side empty ⇒ nil: the frame/radius jump to the final layout and
        // only the opacity fades. Covers empty→hud and empty→compact.
        #expect(SurfaceAnimation.geometryAnimation(fromEmpty: true, toEmpty: false, expanding: false, reduceMotion: false) == nil)
        #expect(SurfaceAnimation.geometryAnimation(fromEmpty: true, toEmpty: false, expanding: true, reduceMotion: false) == nil)
    }

    @Test func disappearanceToHiddenSnapsGeometry() {
        // hud→empty and compact→empty: the reverse path must not ghost-morph.
        #expect(SurfaceAnimation.geometryAnimation(fromEmpty: false, toEmpty: true, expanding: false, reduceMotion: false) == nil)
        #expect(SurfaceAnimation.geometryAnimation(fromEmpty: false, toEmpty: true, expanding: true, reduceMotion: false) == nil)
    }

    @Test func hiddenToHiddenSnaps() {
        #expect(SurfaceAnimation.geometryAnimation(fromEmpty: true, toEmpty: true, expanding: false, reduceMotion: false) == nil)
    }

    @Test func visibleToVisibleMorphsUnderTheDirectionalSpring() {
        // compact→expanded opens; expanded→compact and now-playing↔hud close.
        #expect(SurfaceAnimation.geometryAnimation(fromEmpty: false, toEmpty: false, expanding: true, reduceMotion: false) == SurfaceAnimation.open)
        #expect(SurfaceAnimation.geometryAnimation(fromEmpty: false, toEmpty: false, expanding: false, reduceMotion: false) == SurfaceAnimation.close)
    }

    // MARK: - Content crossfade provenance (the material/clip bounds shield)

    @Test func appearanceSnapsTheContentBounds() {
        // fromEmpty ⇒ nil: the crossfade scope also sizes the material/clip/stroke,
        // so an appearance must snap them to the destination instead of springing
        // past the snapped outer frame (the ghost behind the HUD). Direction is
        // irrelevant when appearing.
        #expect(SurfaceAnimation.contentAnimation(fromEmpty: true, expanding: false, reduceMotion: false) == nil)
        #expect(SurfaceAnimation.contentAnimation(fromEmpty: true, expanding: true, reduceMotion: false) == nil)
    }

    @Test func disappearanceKeepsTheFadeSpring() {
        // toEmpty (not fromEmpty) ⇒ the outgoing glyph fades with the surface
        // rather than popping; the frozen empty geometry means the spring has no
        // size delta to drag.
        #expect(SurfaceAnimation.contentAnimation(fromEmpty: false, expanding: false, reduceMotion: false) == SurfaceAnimation.close)
        #expect(SurfaceAnimation.contentAnimation(fromEmpty: false, expanding: true, reduceMotion: false) == SurfaceAnimation.open)
    }

    // MARK: - Reduce Motion (MG5: every morph lands dry; fades survive elsewhere)

    @Test func reduceMotionSuppressesTheGeometryMorph() {
        // The visible→visible frame/flare morph resolves to nil under the
        // preference; the opacity fade (animated separately in each view) is not
        // routed through here and so stays.
        #expect(SurfaceAnimation.geometryAnimation(fromEmpty: false, toEmpty: false, expanding: true, reduceMotion: true) == nil)
        #expect(SurfaceAnimation.geometryAnimation(fromEmpty: false, toEmpty: false, expanding: false, reduceMotion: true) == nil)
    }

    @Test func reduceMotionSuppressesTheContentMorph() {
        // The disappearance/visible crossfade spring resolves to nil under the
        // preference (an appearance was already nil by provenance).
        #expect(SurfaceAnimation.contentAnimation(fromEmpty: false, expanding: true, reduceMotion: true) == nil)
        #expect(SurfaceAnimation.contentAnimation(fromEmpty: false, expanding: false, reduceMotion: true) == nil)
    }

    @Test func reduceMotionSuppressesThePlainMorph() {
        // The view-only resize / width-hug morph: dry under the preference, the
        // open spring otherwise.
        #expect(SurfaceAnimation.morph(reduceMotion: true) == nil)
        #expect(SurfaceAnimation.morph(reduceMotion: false) == SurfaceAnimation.open)
    }

    @Test func theTwoSpringsAreActuallyDifferentAnimations() {
        // The property the whole directional rule rests on: only a critically
        // damped spring cannot overshoot, so a surface that closes on `open`
        // bounces. Every
        // caller that picks a spring by direction depends on these two staying
        // different animations with that difference in the damping.
        #expect(SurfaceAnimation.open != SurfaceAnimation.close)
        #expect(SurfaceAnimation.closeDamping >= 1.0)
        #expect(SurfaceAnimation.openDamping < 1.0)
    }

    @Test func valueAnimationsLandDryUnderReduceMotion() {
        #expect(SurfaceAnimation.respecting(reduceMotion: true, .default) == nil)
        #expect(SurfaceAnimation.respecting(reduceMotion: false, .default) == .default)
    }

    @Test func aPerpetualAnimationRunsOnlyWithNeitherVeto() {
        #expect(SurfaceAnimation.allowsPerpetualMotion(reduceMotion: false, lowPower: false))
        #expect(!SurfaceAnimation.allowsPerpetualMotion(reduceMotion: true, lowPower: false))
        #expect(!SurfaceAnimation.allowsPerpetualMotion(reduceMotion: false, lowPower: true))
        #expect(!SurfaceAnimation.allowsPerpetualMotion(reduceMotion: true, lowPower: true))
    }
}
