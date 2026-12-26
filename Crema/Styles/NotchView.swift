import SwiftUI

/// Notch skin. Same discipline as CardView: shape/content derive from the
/// Coordinator's layers (through the display policy, which names the ones this
/// panel draws: `presentedState`), the live scrubber position is read by the
/// row's own view (`LiveScrubberRow`), intents go
/// back as Coordinator method calls, no domain copies in @State. Hover detection
/// is not here: the panel's SurfaceHoverMonitor drives it against stable
/// regions, so the view never reacts to the animating frame.
///
/// The surface anchors at the slit but its content lives in the band below the
/// physical cutout (`notchSlitInset` reserves the dead-zone neck) — that's where
/// pixels are visible. The surface is sized per state (`surfaceStateSizes`) and
/// top-anchored inside the fixed window (sized to the largest state plus
/// overshoot headroom): all visible motion is SwiftUI's, under one morphing
/// outline, so no frame can ever show the material as a raw rectangle. The
/// outline pours out of the slit on an appearance and back into it on a
/// disappearance, over a rect that never moves; only the inner content crossfades.
@MainActor
struct NotchView: View, SurfaceStyleBody {
    /// The shared surface vocabulary (SurfaceStyleCore); aliased so call sites
    /// and tests keep the per-skin spelling.
    typealias LayoutKind = SurfaceLayoutKind

    let coordinator: Coordinator
    var displayPolicy = SurfaceDisplayPolicy()

    /// Slit height for this display (injected by the panel). Content insets below
    /// it so nothing renders on the camera's dead-zone pixels.
    @Environment(\.notchSlitInset) private var slitInset
    @Environment(\.surfaceStateSizes) private var stateSizes
    @Environment(\.surfaceSizeReporter) private var reportSurfaceSize

    /// Not private: SurfaceStyleBody's motion gates read it.
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    /// Storage only; the rule lives in `SurfaceProvenance`.
    @State var provenance = SurfaceProvenance()

    var body: some View {
        Group {
            if let size = surfaceSize {
                surface.frame(width: size.width, height: size.height)
            } else {
                surface
            }
        }
        // The rendered size is the click-interactive truth: view-only shortens
        // the surface, so the panel must follow what is actually drawn.
        .onGeometryChange(for: CGSize.self, of: { $0.size }, action: { size in
            reportSurfaceSize?(size)
        })
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // Geometry: the frame morphs only between visible layouts; an appearance
        // from or disappearance to `.empty` snaps it (geometryAnimation → nil), so
        // the content is laid out at its final drop from the first frame and the
        // outline alone travels over it (`outlineAnimation`, in `surface`). The
        // onChange advances the provenance the gate reads, afterward, so this pass
        // gets the true FROM. Keyed on layoutKind, not the whole state, so
        // HUD/scrubber value ticks aren't animated.
        .animation(geometryAnimation, value: layoutKind)
        // Toggling view-only resizes the band while it is open — a visible morph,
        // so it honors Reduce Motion (nil) like the geometry spring.
        .animation(SurfaceAnimation.morph(reduceMotion: reduceMotion), value: showsControls)
        .onChange(of: contentKind) { _, newValue in
            provenance.advance(to: newValue)
        }
    }

    private var surface: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: slitInset)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        // The content crossfade (`contentAnimation`), the scope Card and Classic
        // carry too, closest to the branches so the black and the clip below size
        // off it: an appearance moves nothing and leaves the fade below to carry
        // it, and under Reduce Motion the layouts land dry.
        .animation(contentAnimation, value: layoutKind)
        // The content comes down with the edge that uncovers it, and leaves before
        // the edge comes back up.
        .opacity(isPoured ? 1 : 0)
        .offset(y: isPoured ? 0 : -NotchMetrics.contentRise)
        .animation(contentCrossingAnimation, value: layoutKind)
        // Uniform opaque black, no material and no stroke: the notch style
        // camouflages with the physical cutout (Dynamic Island), so any gray or
        // highlight would read as a seam against the hardware. The vibrancy
        // material is the floating skins' look — they float free and need no
        // camouflage.
        // The clip also bounds mid-morph content, which the fixed window
        // (larger than every state) never crops. Filled as the shape, not as a
        // colour under the clip: the spring draws the outline past the rect, where
        // a colour sized to the rect would leave the bounce empty.
        .background(shape.fill(Color.black))
        .clipShape(shape)
        // Fixed black background ⇒ fixed dark palette, regardless of the
        // system appearance.
        .environment(\.colorScheme, .dark)
        .background(alignment: .top) {
            // Static full-slit underlay: the animated surface's rounded
            // outline (plus any nonzero NotchMetrics.lateralInset) doesn't
            // reach the cutout's rounded-corner live pixels, which would sit
            // bare. This rect covers them at the full slit width; its
            // geometry never changes during the morph, so its own edges never
            // re-rasterize — exactly the at-rest configuration that is clean.
            // Only the outline cuts it, while its edge crosses the slit.
            if let width = slitUnderlayWidth {
                NotchSlitBand(slitHeight: slitInset, outline: shape)
                    .fill(Color.black)
                    .frame(width: width)
            }
        }
        // One animation for the whole outline, depth and flare: the flare morphs
        // compact/HUD↔expanded, and a hidden surface holds the last-visible one.
        .animation(outlineAnimation, value: layoutKind)
        // The outline already draws nothing while hidden; the fade is what is left
        // of the crossing under Reduce Motion.
        .opacity(layoutKind == .empty && reduceMotion ? 0 : 1)
        // Hidden, the surface still draws what it faded out with (`drawnContent`):
        // out of reach of VoiceOver, and its loops stopped.
        .accessibilityHidden(layoutKind == .empty)
        .environment(\.surfaceIsShown, layoutKind != .empty)
        // The Reduce Motion fade (`fadeAnimation`, where its reach is stated).
        .animation(fadeAnimation, value: layoutKind)
    }

    /// The inner content, crossfading between layouts (text/controls fade rather
    /// than jumping) while the surface outline morphs around it. The decoded
    /// cover and the accent ride above the branches so their state survives
    /// every branch swap.
    @ViewBuilder private var content: some View {
        ZStack {
            switch drawnContent {
            case .empty:
                Color.clear
            case .nowPlayingCompact(let track):
                compactContent(track).transition(.opacity)
            case .nowPlayingExpanded(let track):
                expandedContent(track).transition(.opacity)
            case .hud(let hud):
                hudContent(hud).transition(.opacity)
            }
        }
        .artworkImage(from: coverArtwork)
        .artworkAccent(from: coverArtwork)
    }

    /// The morphing outline: bottom corners flare more than the top, and the
    /// radii open up when expanded. Keyed on the EFFECTIVE
    /// layout so a hidden surface keeps the flare it faded out with.
    private var shape: NotchShape {
        var shape = Self.shape(for: effectiveLayoutKind)
        shape.depth = isPoured ? surfaceSize?.height : 0
        return shape
    }

    /// Whether the outline is out of the slit. Under Reduce Motion it never goes
    /// back in: the surface fades where it stands.
    private var isPoured: Bool { Self.isPoured(layoutKind, reduceMotion: reduceMotion) }

    nonisolated static func isPoured(_ kind: LayoutKind, reduceMotion: Bool) -> Bool {
        kind != .empty || reduceMotion
    }

    private var outlineAnimation: Animation? {
        SurfaceAnimation.notchOutline(
            fromEmpty: provenance.previous == .empty,
            toEmpty: layoutKind == .empty,
            expanding: isExpanded,
            isHUD: layoutKind == .hud,
            reduceMotion: reduceMotion
        )
    }

    private var contentCrossingAnimation: Animation? {
        SurfaceAnimation.respecting(
            reduceMotion: reduceMotion,
            layoutKind == .empty ? SurfaceAnimation.notchContentExit : SurfaceAnimation.emergence(isHUD: layoutKind == .hud)
        )
    }

    nonisolated static func shape(for kind: LayoutKind) -> NotchShape {
        switch kind {
        case .expanded:
            NotchShape(topRadius: NotchMetrics.expandedTopRadius, bottomRadius: NotchMetrics.expandedBottomRadius)
        default:
            NotchShape(topRadius: NotchMetrics.compactTopRadius, bottomRadius: NotchMetrics.compactBottomRadius)
        }
    }

    /// Rule-derived size for the EFFECTIVE layout; a hidden surface freezes the
    /// last-visible rect (`effectiveLayoutKind`) so the outline crosses over a rect
    /// that holds still, never a telescope across the expanded↔compact drop.
    private var surfaceSize: CGSize? {
        guard let stateSizes else { return nil }
        return Self.surfaceSize(for: effectiveLayoutKind, in: stateSizes, showsControls: showsControls)
    }

    // One-line delegates into SurfaceLayout (the shared implementation): the
    // per-skin fact is only which Metrics feeds controlsSectionHeight, and the
    // per-view spelling is what SurfaceEmptyGeometryTests pins.
    nonisolated static func surfaceSize(
        for kind: LayoutKind,
        in stateSizes: SurfaceStateSizes,
        showsControls: Bool
    ) -> CGSize {
        SurfaceLayout.surfaceSize(
            for: kind, in: stateSizes, showsControls: showsControls,
            controlsSectionHeight: NotchMetrics.controlsSectionHeight
        )
    }

    /// The underlay undoes the animated surface's lateral inset: rule width
    /// plus the inset back on each side = the slit's full bounding width.
    private var slitUnderlayWidth: CGFloat? {
        stateSizes.map { $0.compact.width + 2 * NotchMetrics.lateralInset }
    }

    nonisolated static func effectiveLayoutKind(layout: LayoutKind, lastVisible: LayoutKind) -> LayoutKind {
        SurfaceLayout.effectiveLayoutKind(layout: layout, lastVisible: lastVisible)
    }

    /// Binds the shared freeze rule to this view's provenance @State — here it
    /// freezes the drop AND the shape flare (see SurfaceLayout.effectiveLayoutKind
    /// for the contract).
    private var effectiveLayoutKind: LayoutKind {
        Self.effectiveLayoutKind(layout: layoutKind, lastVisible: provenance.lastVisible)
    }

    // MARK: - Rendering

    private func compactContent(_ track: NowPlaying) -> some View {
        HStack(spacing: NotchMetrics.compactGap) {
            ArtworkView(
                side: NotchMetrics.compactArtworkSide,
                cornerRadius: NotchMetrics.compactArtworkRadius
            )
            // The family's type ramp, single line — the narrow band carries
            // no artist. It also takes the flexible role, pinning the waveform
            // to the trailing edge: a Spacer would do the same and charge for
            // it, because each of its neighbours pays the HStack's own spacing —
            // the gap beside it lands doubled (8 becomes 16), 8 pt of title
            // spent on air on the narrowest surface in the app. Same rule the
            // card's rows follow.
            TrackTextStack(title: track.title, artist: nil)
                .frame(maxWidth: .infinity, alignment: .leading)
            WaveformGlyph(animating: track.isPlaying)
        }
        .padding(.horizontal, NotchMetrics.contentPaddingHorizontal)
    }

    /// The reference layout on the narrow band: artwork + stacked text up top,
    /// thin scrubber, transport block at the base — the slit width has no room
    /// for a side-by-side control row. Fixed section heights sum to the
    /// derived expanded drop, so no dead space can pool between rows.
    private func expandedContent(_ track: NowPlaying) -> some View {
        VStack(spacing: NotchMetrics.expandedSectionGap) {
            HStack(spacing: NotchMetrics.expandedGap) {
                ArtworkView(
                    side: NotchMetrics.expandedArtworkSide,
                    cornerRadius: NotchMetrics.expandedArtworkRadius
                )
                // Flexible role on the text again, never a trailing Spacer: the
                // Spacer is a subview like any other, so the row pays its gap to
                // reach it — 8 pt of title column for nothing (see compactContent).
                TrackTextStack(title: track.title, artist: track.artist, scrolls: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: NotchMetrics.expandedArtworkSide)
            scrubber
                .frame(height: NotchMetrics.scrubberRowHeight)
            // View-only omits the transport row entirely; the band is sized
            // without it (expandedSurfaceSize), so the sections above fill it.
            if showsControls {
                TransportControls(
                    isPlaying: track.isPlaying,
                    enabled: controlsEnabled,
                    skipEnabled: skipControlsEnabled,
                    buttonSide: NotchMetrics.controlsHeight,
                    spacing: NotchMetrics.controlsSpacing,
                    onPrevious: { previousTapped() },
                    onPlayPause: { playPauseTapped() },
                    onNext: { nextTapped() }
                )
                .frame(maxWidth: .infinity)
                .frame(height: NotchMetrics.controlsHeight)
            }
        }
        .padding(.horizontal, NotchMetrics.expandedPaddingHorizontal)
        .padding(.vertical, NotchMetrics.expandedPaddingVertical)
    }

    private var scrubber: some View {
        LiveScrubberRow(
            coordinator: coordinator,
            enabled: controlsEnabled,
            onScrub: { scrubbed(to: $0) }
        )
    }

    private func hudContent(_ hud: SystemHUD) -> some View {
        let presentation = HUDPresentation(hud: hud)
        return HStack(spacing: NotchMetrics.hudGap) {
            Image(systemName: presentation.iconSystemName)
                // Anchored leading inside the column, not centred: the volume
                // family steps through glyphs of different widths as the level
                // moves (HUDPresentation), and a centred glyph slides inside its
                // own column at every swap — the column exists to hold the BAR
                // still, not to re-centre the icon. The card's fused indicator
                // already anchors its glyph to the leading edge for the same reason.
                    .frame(width: NotchMetrics.hudIconColumnWidth, alignment: .leading)
                    // The slider beside it is the accessibility element and carries the
                    // label; unhidden, the glyph makes VoiceOver read the symbol's name
                    // before the control it decorates.
                    .accessibilityHidden(true)
                    .symbolReplace(on: presentation.iconSystemName)
            HUDLevelSlider(kind: hud.kind, value: presentation.value, onChange: { hudSliderMoved(to: $0) }, onRelease: { hudSliderReleased() },
                           isHovered: displayPolicy.pointerInside)
        }
        .padding(.horizontal, NotchMetrics.contentPaddingHorizontal)
    }
}
