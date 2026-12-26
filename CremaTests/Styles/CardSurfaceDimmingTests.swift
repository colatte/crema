import SwiftUI
import Testing
@testable import Crema

/// The veil over the Card's glass: one for whatever the Card shows, and the
/// measured minimum under Increase Contrast (docs/DECISIONS.md: the-card-is-glass).
struct CardSurfaceDimmingTests {

    @Test func increaseContrastDarkensTheVeilToTheMeasuredMinimum() {
        #expect(SurfaceChrome.glassVeil(.standard) == SurfaceChrome.glassVeilOpacity)
        #expect(SurfaceChrome.glassVeil(.increased) == SurfaceChrome.glassDimOpacity)
        #expect(SurfaceChrome.glassVeilOpacity > 0)
        #expect(SurfaceChrome.glassVeilOpacity < SurfaceChrome.glassDimOpacity)
    }

    @Test func onTheGlassTheFilledRemainderIsTheGlassUntilIncreaseContrast() {
        // The remainder is the glass itself by default, so the fill sweeps over a
        // surface that follows the backdrop; under Increase Contrast the dimmed
        // glass gets the film path's remainder, which the glyph's contrast test
        // holds to the minimum.
        #expect(CardMetrics.hudFilledEmptyOpacity(.standard, onGlass: true) == 0)
        #expect(CardMetrics.hudFilledEmptyOpacity(.increased, onGlass: true)
            == CardMetrics.hudFilledEmptyOpacity(.increased, onGlass: false))
    }
}
