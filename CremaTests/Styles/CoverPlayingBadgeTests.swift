import SwiftUI
import Testing
@testable import Crema

/// The bars on Classic's cover: white ink that has to read on any cover, and a
/// compact stack that has to fit the block it grew into.
@MainActor
struct CoverPlayingBadgeTests {

    @Test func theBarsReadOnAWhiteCover() {
        for contrast in [ColorSchemeContrast.standard, .increased] {
            let backing = 1 - CoverPlayingBadge.backingOpacity(contrast)
            #expect(WCAGContrast.ratio(1, WCAGContrast.luminance(gray: backing)) >= WCAGContrast.minimumRatio)
        }
        #expect(CoverPlayingBadge.backingOpacity(.increased) > CoverPlayingBadge.backingOpacity(.standard))
    }

    @Test func theBadgeIsThereOnlyWhileTheMusicPlays() {
        #expect(CoverPlayingBadge.opacity(isPlaying: true) == 1)
        #expect(CoverPlayingBadge.opacity(isPlaying: false) == 0)
    }

    @Test func openingTheBlockNeverShrinksTheCover() {
        #expect(ClassicMetrics.expandedArtworkSide >= ClassicMetrics.compactArtworkSide)
    }

    @Test func theCompactStackKeepsTheBlocksPadding() {
        let stack = ClassicMetrics.compactArtworkSide + ClassicMetrics.compactGap + ClassicMetrics.textStackHeight
        #expect(stack <= ClassicMetrics.compact.height - ClassicMetrics.contentPadding * 2)
    }
}
