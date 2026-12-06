//===----------------------------------------------------------------------===//
//
// Tests for the AppKit renderer.
//
// These answer a question the earlier rounds left open: if the project
// targets Apple platforms only, is a native (AppKit) chart viable --
// and if so, what exactly is lost compared with the plushie renderer?
//
// The short version the tests establish:
//   * the IR renders through CoreGraphics, off-screen, with no window
//     and no window server;
//   * pixels can be asserted, which replaces the renderer's screenshot
//     facility;
//   * hit testing works with the same topmost-wins rule the renderer
//     uses.
//
//===----------------------------------------------------------------------===//

import Foundation
import Testing

@testable import BarStreamChart

#if canImport(AppKit)
import AppKit
#endif

// MARK: - Helpers

func testBar(idx: Int, open: Double, close: Double) -> Bar {
    Bar(
        idx: idx, open: open, high: max(open, close) + 5,
        low: min(open, close) - 5, close: close, volume: 1000,
        smaMedium: (open + close) / 2, yinLeafCma: (open + close) / 2,
        yangLeafCma: (open + close) / 2, k: 50, d: 50, j: 50,
        bbU3: max(open, close) + 10, bbL3: min(open, close) - 10,
        signal: .hold)
}

// MARK: - Tests

@Test("the IR renders off-screen through CoreGraphics, with no window")
func rendersOffscreen() {
    #if canImport(AppKit)
    var chart = emptyChart(
        geometry: Geometry(width: 400, height: 300), scale: .linear)
    chart = push(chart: chart, bar: testBar(idx: 0, open: 100, close: 110))

    let rep = renderOffscreen(
        shapes: chart.candleShapes, width: 400, height: 300)
    #expect(rep != nil)
    #expect(rep?.pixelsWide == 400)
    #expect(rep?.pixelsHigh == 300)
    #endif
}

@Test("an up candle is red and a down candle is green, verifiable per pixel")
func pixelsAreAssertable() {
    #if canImport(AppKit)
    // Two candles far apart horizontally: one up, one down.
    //
    // The body rect spans open_y..close_y (minimum height 1.0), and the
    // wick spans high_y..low_y behind it -- so the body must be sampled
    // at the body's own y, not somewhere along the wick.
    let up = candleShape(
        baseSlot: 10, bar: testBar(idx: 0, open: 100, close: 110),
        points: BarPoints(
            idx: 0, x: 30, openY: 100, highY: 90, lowY: 160, closeY: 100,
            smaY: 120, yinY: 120, yangY: 120, volumeY: 200, kY: 10, dY: 10,
            jY: 10))
    let down = candleShape(
        baseSlot: 10, bar: testBar(idx: 1, open: 110, close: 100),
        points: BarPoints(
            idx: 1, x: 200, openY: 100, highY: 90, lowY: 160, closeY: 150,
            smaY: 120, yinY: 120, yangY: 120, volumeY: 200, kY: 10, dY: 10,
            jY: 10))

    let rep = renderOffscreen(shapes: [up, down], width: 400, height: 300)
    #expect(rep != nil)
    guard let rep else { return }

    // The up candle's body should contain the up colour (#ff4d4f).
    let upPixel = pixel(rep, x: 30, y: 100)
    #expect(upPixel != nil)
    if let p = upPixel {
        #expect(p.r > 200 && p.g < 100, "up candle body is red, got \(p)")
    }

    // The down candle's body should contain the down colour (#00c853).
    // Its body spans close_y(150)..open_y(100); sample inside it.
    let downPixel = pixel(rep, x: 200, y: 120)
    #expect(downPixel != nil)
    if let p = downPixel {
        #expect(p.g > 150 && p.r < 100, "down candle body is green, got \(p)")
    }
    #endif
}

@Test("hit regions are collected from interactive shapes")
func hitRegionsCollected() {
    let bar = testBar(idx: 0, open: 100, close: 110)
    let chart = push(
        chart: emptyChart(
            geometry: Geometry(width: 400, height: 300), scale: .linear),
        bar: bar)

    let regions = collectHitRegions(chart.candleShapes)
    #expect(regions.count == 1)
    #expect(regions.first?.id == "candle:0")
    #expect(regions.first?.tooltip.contains("O 100.00") == true)
}

@Test("hit testing picks the topmost element, like the renderer does")
func hitTestingTopmostWins() {
    let regions = [
        HitRegion(id: "candle:0", rect: CGRect(x: 0, y: 0, width: 50, height: 50)),
        HitRegion(id: "candle:1", rect: CGRect(x: 40, y: 0, width: 50, height: 50)),
    ]
    // Overlapping region: the later one is drawn on top, so it wins.
    let hit = hitElement(at: CGPoint(x: 45, y: 25), in: regions)
    #expect(hit?.id == "candle:1")

    let miss = hitElement(at: CGPoint(x: 500, y: 500), in: regions)
    #expect(miss == nil)
}

@Test("hex parsing rejects anything that is not hex")
func hexParsingIsStrict() {
    #expect(RGBA(hex: "#ff4d4f") != nil)
    #expect(RGBA(hex: "ff4d4f") != nil)
    #expect(RGBA(hex: "#ff4d4f80") != nil)
    #expect(RGBA(hex: "red") == nil)
    #expect(RGBA(hex: "#fff") == nil)
}
