import SwiftUI
import Testing
@testable import Crema

/// The outline pours over a rect that never moves
/// (docs/DECISIONS.md: the-notch-pours-out-of-the-slit).
struct NotchShapeTests {

    private let rect = CGRect(x: 0, y: 0, width: 185, height: 152)
    private let slit: CGFloat = 32

    private func outline(_ depth: CGFloat?, in rect: CGRect? = nil) -> CGRect {
        shape(depth).path(in: rect ?? self.rect).boundingRect
    }

    private func band(_ depth: CGFloat) -> Path {
        NotchSlitBand(slitHeight: slit, outline: shape(depth)).path(in: rect)
    }

    private func shape(_ depth: CGFloat?) -> NotchShape {
        NotchShape(topRadius: 19, bottomRadius: 24, depth: depth)
    }

    @Test func insideTheSlitNothingIsDrawn() {
        // Below zero too: a spring's value is the animation's to choose.
        for depth: CGFloat in [0, -4] {
            #expect(shape(depth).path(in: rect).isEmpty)
            #expect(band(depth).isEmpty)
        }
    }

    @Test(arguments: [8, 76, 152, 160] as [CGFloat])
    func theOutlineHangsFromTheTopAtFullWidth(depth: CGFloat) {
        let drawn = outline(depth)
        #expect(abs(drawn.minY) < 0.01)
        #expect(abs(drawn.height - depth) < 0.01)
        // The width is the slit's throughout: the menu bar beside it stays bare.
        #expect(abs(drawn.width - rect.width) < 0.01)
    }

    @Test func theDepthIgnoresTheRectsOwnHeight() {
        // A compact appearance after an expanded one: the rect shrinks in the same
        // pass, and the outline must not travel with it.
        let compact = CGRect(x: 0, y: 0, width: rect.width, height: 76)
        #expect(outline(40, in: rect) == outline(40, in: compact))
    }

    @Test func withoutADepthTheOutlineIsTheRect() {
        var shape = NotchShape(topRadius: 6, bottomRadius: 14)
        shape.animatableData = shape.animatableData
        #expect(abs(shape.path(in: rect).boundingRect.height - rect.height) < 0.01)
    }

    @Test(arguments: [4, 16, 32, 36, 44, 56] as [CGFloat])
    func theBandsSquareCornersNeverStickOutOfTheOutline(depth: CGFloat) {
        let corner = band(depth).boundingRect
        let inside = CGPoint(x: corner.minX + 0.1, y: corner.maxY - 0.1)
        #expect(shape(depth).path(in: rect).contains(inside))
    }

    @Test(arguments: [76, 152] as [CGFloat])
    func atRestTheBandCoversTheWholeSlit(depth: CGFloat) {
        #expect(band(depth).boundingRect.height == slit)
    }

    @Test func reduceMotionNeverPutsTheOutlineBackInTheSlit() {
        #expect(!NotchView.isPoured(.empty, reduceMotion: false))
        #expect(NotchView.isPoured(.empty, reduceMotion: true))
        #expect(NotchView.isPoured(.hud, reduceMotion: false))
    }
}
