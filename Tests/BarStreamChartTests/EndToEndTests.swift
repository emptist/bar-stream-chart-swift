//===----------------------------------------------------------------------===//
//
// End-to-end tests: a chart, assembled into layers, rendered, hit-tested.
//
// These exercise the path an app actually takes:
//
//   push bars -> assemble layers -> render -> hit test
//
//===----------------------------------------------------------------------===//

import Foundation
import Testing

@testable import BarStreamChart

#if canImport(AppKit)
import AppKit
#endif

// MARK: - Helpers

func buildChart(_ n: Int) -> Chart {
    var c = emptyChart(
        geometry: Geometry(width: 800, height: 600), scale: .linear)
    for i in 0..<n {
        let base = 100.0 + Double(i) * 0.5
        c = push(
            chart: c,
            bar: Bar(
                idx: i, open: base, high: base + 3, low: base - 3,
                close: base + 1, volume: 1000 + i, smaMedium: base,
                yinLeafCma: base, yangLeafCma: base,
                k: 50, d: 50, j: 50, bbU3: base + 8, bbL3: base - 8,
                signal: .hold))
    }
    return c
}

// MARK: - Tests

@Test("the layers carry their affine transform, the bars inside do not change")
func layersCarryTransform() {
    let chart = buildChart(100)
    let vp = defaultViewport(total: 100)
    let layers = shapes(chart, vp: vp, mouse: nil)

    // The candle layer is wrapped in one group.
    #expect(layers.candles.count == 1)
    guard case .group(let id, let children, let transforms) = layers.candles[0]
    else {
        Issue.record("expected the candle layer to be a group")
        return
    }
    #expect(id.raw == "candles")
    #expect(children.count == 100)
    #expect(!transforms.isEmpty)

    // The bars inside are the very shapes the chart carries.
    #expect(children == candleShapes(chart))
}

@Test("zooming changes the group's transform, not its contents")
func zoomChangesTransformNotContent() {
    let chart = buildChart(200)
    let wide = defaultViewport(total: 200)
    let narrow = zoomStep(wide, total: 200, direction: .zoomIn)

    let a = shapes(chart, vp: wide, mouse: nil)
    let b = shapes(chart, vp: narrow, mouse: nil)

    // Contents identical.
    guard case .group(_, let childrenA, _) = a.candles[0],
          case .group(_, let childrenB, _) = b.candles[0]
    else {
        Issue.record("expected groups")
        return
    }
    #expect(childrenA == childrenB)

    // Transform different.
    #expect(a.candlesAffine.scaleX != b.candlesAffine.scaleX)
}

@Test("a full chart renders to a bitmap with the expected colours")
func fullChartRenders() {
    #if canImport(AppKit)
    let chart = buildChart(30)
    let layers = shapes(
        chart, vp: defaultViewport(total: 30), mouse: nil)

    // Render the candle layer alone, so the pixels are unambiguous.
    guard let rep = renderOffscreen(
        shapes: layers.candles, width: 800, height: 600)
    else {
        Issue.record("expected a bitmap")
        return
    }
    #expect(rep.pixelsWide == 800)

    // Somewhere in the candle band there must be a red (up) body.
    var sawRed = false
    for x in stride(from: 0, to: 800, by: 3) {
        for y in stride(from: 20, to: 340, by: 4) {
            if let p = pixel(rep, x: x, y: y), p.r > 200, p.g < 100 {
                sawRed = true
                break
            }
        }
        if sawRed { break }
    }
    #expect(sawRed, "expected at least one red (up) candle body")
    #endif
}

@Test("hit testing finds the candle under the pointer")
func hitTestFindsCandle() {
    let chart = buildChart(20)
    let regions = collectHitRegions(candleShapes(chart))
    #expect(!regions.isEmpty)

    // The first region's own centre must hit that region.
    guard let first = regions.first else { return }
    let centre = CGPoint(
        x: first.rect.midX, y: first.rect.midY)
    let hit = hitElement(at: centre, in: regions)
    #expect(hit != nil)
    #expect(hit?.id == first.id)
}

@Test("the ChartView exists and can be created off-screen")
func chartViewCreates() {
    #if canImport(AppKit)
    let view = ChartView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
    #expect(view.frame.width == 800)
    #expect(view.isFlipped)

    // It accepts layers and hit regions.
    let chart = buildChart(10)
    view.chartShapes = shapes(
        chart, vp: defaultViewport(total: 10), mouse: nil)
    view.hitRegions = collectHitRegions(candleShapes(chart))
    #expect(view.hitRegions.count == 10)
    #endif
}

@Test("pushing a bar does not touch the earlier bars' shapes")
func earlierBarsUntouched() {
    let chart = buildChart(5)
    let before = candleShapes(chart)

    // Push one more bar.
    var next = push(
        chart: chart,
        bar: Bar(
            idx: 5, open: 100, high: 103, low: 97, close: 101, volume: 1,
            smaMedium: 100, yinLeafCma: 100, yangLeafCma: 100,
            k: 50, d: 50, j: 50, bbU3: 108, bbL3: 92, signal: .hold))

    let after = candleShapes(next)
    #expect(after.count == before.count + 1)

    // The five earlier bars are byte-identical.
    #expect(Array(after.dropFirst()) == before)
}
