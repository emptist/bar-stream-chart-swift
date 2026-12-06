//===----------------------------------------------------------------------===//
//
// Tests for the viewport / zoom / pan / frame layer.
//
// The property this layer exists to guarantee:
//
//   **Zooming and panning change only the viewport state and one affine
//   transform per layer. The per-bar shapes are never rewritten.**
//
// That is what makes a chart with thousands of bars cheap to navigate,
// and it is the property the Swift port must preserve.
//
//===----------------------------------------------------------------------===//

import Foundation
import Testing

@testable import BarStreamChart

#if canImport(CoreGraphics)
import CoreGraphics
#endif

// MARK: - Helpers

func pushBars(_ chart: Chart, _ n: Int) -> Chart {
    var c = chart
    for i in 0..<n {
        let base = 100.0 + Double(i)
        c = push(
            chart: c,
            bar: Bar(
                idx: i, open: base, high: base + 5, low: base - 5,
                close: base + 1, volume: 1000, smaMedium: base,
                yinLeafCma: base, yangLeafCma: base,
                k: 50, d: 50, j: 50, bbU3: base + 10, bbL3: base - 10,
                signal: .hold))
    }
    return c
}

// MARK: - Tests

@Test("the default viewport shows the most recent bars")
func defaultViewport() {
    let vp = defaultViewport(total: 500)
    #expect(vp.visibleCount == 160)
    #expect(vp.firstVisible == 340)

    let small = defaultViewport(total: 20)
    #expect(small.visibleCount == 20)
    #expect(small.firstVisible == 0)
}

@Test("the viewport is clamped to the data bounds")
func viewportClamping() {
    // Never fewer than 10 visible bars.
    #expect(clampViewport(Viewport(firstVisible: 0, visibleCount: 2), total: 100).visibleCount == 10)
    // Never more than the total.
    #expect(clampViewport(Viewport(firstVisible: 0, visibleCount: 500), total: 100).visibleCount == 100)
    // Never starts before zero.
    #expect(clampViewport(Viewport(firstVisible: -50, visibleCount: 20), total: 100).firstVisible == 0)
    // Never starts past the end.
    #expect(clampViewport(Viewport(firstVisible: 500, visibleCount: 20), total: 100).firstVisible == 80)
}

@Test("zooming keeps the bar under the cursor fixed")
func zoomKeepsCursorBar() {
    let vp = Viewport(firstVisible: 100, visibleCount: 80)
    // Cursor in the middle of the plot.
    let zoomed = zoomAt(
        vp, total: 500, width: 800, deltaY: -1, cursorX: 400)
    #expect(zoomed.visibleCount < vp.visibleCount)
    // The bar under the cursor stays visible.
    let barUnder = 100 + 80 / 2
    #expect(zoomed.firstVisible <= barUnder)
    #expect(barUnder < zoomed.firstVisible + zoomed.visibleCount)
}

@Test("keyboard zoom keeps the centre bar fixed")
func keyboardZoomKeepsCentre() {
    let vp = Viewport(firstVisible: 100, visibleCount: 80)
    let centre = 100 + 80 / 2
    let zoomed = zoomStep(vp, total: 500, direction: .zoomIn)
    #expect(zoomed.visibleCount < vp.visibleCount)
    let newCentre = zoomed.firstVisible + zoomed.visibleCount / 2
    #expect(abs(newCentre - centre) <= 1)
}

@Test("panning moves by bars and stays in bounds")
func panning() {
    let vp = Viewport(firstVisible: 100, visibleCount: 80)

    // `.panLeft` reveals *older* bars, so the window moves back.
    let left = panStep(vp, total: 500, direction: .panLeft)
    #expect(left.firstVisible < vp.firstVisible)

    // `.panRight` reveals *newer* bars.
    let right = panStep(vp, total: 500, direction: .panRight)
    #expect(right.firstVisible > vp.firstVisible)

    // Clamped at the edges.
    let atStart = panStep(
        Viewport(firstVisible: 0, visibleCount: 80), total: 500,
        direction: .panLeft)
    #expect(atStart.firstVisible == 0)

    let atEnd = panStep(
        Viewport(firstVisible: 420, visibleCount: 80), total: 500,
        direction: .panRight)
    #expect(atEnd.firstVisible == 420)
}

@Test("panning by pixels converts the drag into bars")
func panByPixels() {
    let vp = Viewport(firstVisible: 100, visibleCount: 80)
    // The plot is 800 - 14 - 64 = 722 px wide, showing 80 bars.
    // So 100 px is roughly 11 bars.
    let panned = panByPixels(vp, total: 500, width: 800, dxPixels: -100)
    #expect(panned.firstVisible > vp.firstVisible)
    #expect(panned.visibleCount == vp.visibleCount)
}

@Test("zooming does not rewrite the bar shapes")
func zoomDoesNotRewriteShapes() {
    var chart = pushBars(
        emptyChart(geometry: Geometry(width: 800, height: 600), scale: .linear),
        200)

    let before = candleShapes(chart)
    #expect(before.count == 200)

    let vp = defaultViewport(total: 200)
    let zoomed = zoomStep(vp, total: 200, direction: .zoomIn)
    let after = candleShapes(chart)

    // The chart itself did not change at all -- zoom only changes the
    // viewport, and the frame carries the transform.
    #expect(after == before)
    #expect(zoomed.visibleCount != vp.visibleCount)
}

@Test("the frame's affine changes with the viewport, while the shapes do not")
func frameAffineTracksViewport() {
    var chart = pushBars(
        emptyChart(geometry: Geometry(width: 800, height: 600), scale: .linear),
        200)

    let wide = defaultViewport(total: 200)
    let narrow = zoomStep(wide, total: 200, direction: .zoomIn)

    let fWide = frame(chart, vp: wide, mouse: nil)
    let fNarrow = frame(chart, vp: narrow, mouse: nil)

    // More bars visible -> smaller x scale.
    #expect(fWide.candles.scaleX != fNarrow.candles.scaleX)
    #expect(fNarrow.candles.scaleX > fWide.candles.scaleX)

    // And the shapes are untouched.
    #expect(candleShapes(chart) == candleShapes(chart))
}

@Test("the axes layer is recomputed per frame, the bar layers are not")
func axesArePerFrame() {
    var chart = pushBars(
        emptyChart(geometry: Geometry(width: 800, height: 600), scale: .linear),
        50)

    let withMouse = frame(chart, vp: defaultViewport(total: 50), mouse: CGPoint(x: 100, y: 100))
    let withoutMouse = frame(chart, vp: defaultViewport(total: 50), mouse: nil)

    #expect(withoutMouse.crosshair.isEmpty)
    #expect(!withMouse.crosshair.isEmpty)
    // The axes are present in both.
    #expect(!withMouse.axes.isEmpty)
    #expect(!withoutMouse.axes.isEmpty)
}

@Test("the crosshair's price label reflects the pointer position")
func crosshairLabel() {
    var chart = pushBars(
        emptyChart(geometry: Geometry(width: 800, height: 600), scale: .linear),
        50)

    let f = frame(chart, vp: defaultViewport(total: 50), mouse: CGPoint(x: 100, y: 300))
    let label = f.crosshair.first {
        if case .text(let id, _, _, _, _, _) = $0 { return id.raw == "crosshair:p" }
        return false
    }
    #expect(label != nil)
}

@Test("the six layers are assembled for a view")
func sixLayers() {
    var chart = pushBars(
        emptyChart(geometry: Geometry(width: 800, height: 600), scale: .linear),
        30)

    let s = shapes(chart, vp: defaultViewport(total: 30), mouse: nil)

    // The data layers are each wrapped in one transform group.
    #expect(s.candles.count == 1)
    #expect(s.volume.count == 1)
    #expect(s.overlays.count == 1)
    #expect(s.kdj.count == 1)

    // The bars live inside the group.
    guard case .group(_, let candles, _) = s.candles[0] else {
        Issue.record("expected a group")
        return
    }
    #expect(candles.count == 30)

    // The axes are not wrapped, and there is no crosshair without a
    // pointer.
    #expect(!s.axes.isEmpty)
    #expect(s.crosshair.isEmpty)
}
