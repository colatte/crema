import SwiftUI

/// Shared transport block of the reference layout: previous | play/pause |
/// next, one grouped cluster used identically by every skin's expanded state.
/// Every button disables (not hides) when its command path degrades — hiding
/// would shift the block and make the layout flinch with availability; a
/// grayed control reads as "exists, currently unavailable", like every other
/// degraded control in the app.
struct TransportControls: View {
    let isPlaying: Bool
    let enabled: Bool
    /// Skip availability is independent of play/pause: a source can accept
    /// one and reject the other (Coordinator.skipControlsEnabled).
    let skipEnabled: Bool
    var buttonSide: CGFloat = Self.buttonSide
    /// Breathing room between the three hit targets. The notch band passes a
    /// tighter value (NotchMetrics.controlsSpacing): its width shrinks with
    /// the display's scale mode and the default overflows the narrowest one.
    var spacing: CGFloat = 10
    let onPrevious: () -> Void
    let onPlayPause: () -> Void
    let onNext: () -> Void

    /// The transport row's height, owned here because it is this block's own hit
    /// target: each skin's `controlsHeight` derives from it, so the row a surface
    /// reserves and the row the buttons fill cannot be two different numbers.
    nonisolated static let buttonSide: CGFloat = 28

    /// .plain buttons render custom labels unchanged when disabled — the
    /// affordance has to be drawn by hand or the dead control looks live. Shared
    /// with the scrubber beside them: one dimming for every dead control on the
    /// surface, or the bar reads as the only live thing on a player that is not.
    nonisolated static let disabledOpacity: Double = 0.35

    var body: some View {
        HStack(spacing: spacing) {
            skipButton(
                "backward.fill",
                label: String(localized: "transport.previousTrack", defaultValue: "Previous Track"),
                action: onPrevious
            )
            Button(action: onPlayPause) {
                let glyph = isPlaying ? "pause.fill" : "play.fill"
                Image(systemName: glyph)
                    .font(.title3)
                    // The glyph alone is a ~15 pt target — too small for an
                    // ephemeral surface whose linger timers race the click.
                    .frame(width: buttonSide, height: buttonSide)
                    .contentShape(Rectangle())
                    // Native play↔pause replace, the same dynamic-glyph idiom as
                    // the HUD icons; keyed on the glyph so only the icon animates.
                    .symbolReplace(on: glyph)
            }
            .buttonStyle(.plain)
            .disabled(!enabled)
            .opacity(enabled ? 1 : Self.disabledOpacity)
            // Explicit, like the skips beside it, and for the same two reasons:
            // the derived label is whatever SF Symbols calls the glyph, which is
            // not a string this app translates, and what a control announces is
            // the command rather than the picture. This one also flips with the
            // state it draws — the label is half the button's meaning.
            .accessibilityLabel(
                isPlaying
                    ? String(localized: "transport.pause", defaultValue: "Pause")
                    : String(localized: "transport.play", defaultValue: "Play")
            )
            skipButton(
                "forward.fill",
                label: String(localized: "transport.nextTrack", defaultValue: "Next Track"),
                action: onNext
            )
        }
        .frame(height: buttonSide)
        .shadedOnGlass()
    }

    /// Skips render a step smaller than play/pause (the native hierarchy:
    /// the primary action reads largest) but keep the full hit target. The
    /// explicit label matters: the symbol-derived one says "Back"/"Forward"
    /// (navigation language), not what the button commands.
    private func skipButton(_ systemName: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.callout)
                .frame(width: buttonSide, height: buttonSide)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!skipEnabled)
        .opacity(skipEnabled ? 1 : Self.disabledOpacity)
        .accessibilityLabel(label)
    }
}
