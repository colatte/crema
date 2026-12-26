import SwiftUI

/// Classic's sign that music is playing: the bars on the cover's corner, there only
/// while it plays. Under the text they were a third centred line belonging to
/// neither the cover nor the names, and took their height from the cover
/// (docs/DECISIONS.md: classic-bars-sit-on-the-cover).
struct CoverPlayingBadge: View {
    let isPlaying: Bool

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        WaveformGlyph(animating: isPlaying, config: Self.bars, ink: .white)
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .background(.black.opacity(Self.backingOpacity(contrast)), in: Capsule())
            // The capsule's edge on a cover as black as itself.
            .overlay { Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 0.5) }
            .padding(5)
            .opacity(Self.opacity(isPlaying: isPlaying))
            // A fade, so it stays under Reduce Motion.
            .animation(.easeOut(duration: 0.25), value: isPlaying)
    }

    /// The family's bars, smaller to sit in a corner: at their peak under half the
    /// capsule's height, so four risen together do not fill it.
    static let bars: WaveformGlyph.Configuration = {
        var bars = WaveformGlyph.Configuration.standard
        bars.barSpacing = 2
        bars.restHeight = 3
        bars.peakHeight = 8
        return bars
    }()

    /// Gone when paused, rather than bars at rest: the cover is what is left.
    static func opacity(isPlaying: Bool) -> Double { isPlaying ? 1 : 0 }

    /// Set by the worst cover, a white one, where the white bars still read at the
    /// minimum.
    static func backingOpacity(_ contrast: ColorSchemeContrast) -> Double {
        contrast == .increased ? 0.75 : 0.55
    }
}
