//===----------------------------------------------------------------------===//
//
// Tests for the Swift port of bar_stream_chart.
//
// The properties under test are the ones this project treats as hard
// requirements:
//
//   1. One bar in, that bar's shapes out -- and nothing else changes.
//   2. The bounds are carried in O(1) (no re-scan of past bars).
//   3. Shape ids are stable and keyed on the bar index.
//   4. Up is red, down is green.
//
//===----------------------------------------------------------------------===//

import Foundation
import Testing

@testable import BarStreamChart

// MARK: - Helpers

func makeBar(
    idx: Int,
    open: Double = 100,
    high: Double = 110,
    low: Double = 90,
    close: Double = 105,
    volume: Int = 1000,
    sma: Double = 100,
    k: Double = 50,
    d: Double = 50,
    j: Double = 50,
    bbU3: Double = 120,
    bbL3: Double = 80,
    signal: Signal = .hold
) -> Bar {
    Bar(
        idx: idx, open: open, high: high, low: low, close: close,
        volume: volume, smaMedium: sma, yinLeafCma: sma, yangLeafCma: sma,
        k: k, d: d, j: j, bbU3: bbU3, bbL3: bbL3, signal: signal)
}

let geometry = Geometry(width: 800, height: 600)

/// Collect every shape id in a tree, depth first.
func shapeIds(_ shape: SpecShape) -> [String] {
    switch shape {
    case .rect(let id, _, _, _, _, _, _),
         .line(let id, _, _, _, _, _),
         .text(let id, _, _, _, _, _):
        return [id.raw]
    case .path(let id, _, _):
        return [id.raw]
    case .group(let id, let children, _):
        return [id.raw] + children.flatMap { shapeIds($0) }
    case .interactive(let id, let children, _):
        return [id.raw] + children.flatMap { shapeIds($0) }
    }
}

// MARK: - Tests

@Test("an empty chart has no shapes and count zero")
func emptyChart() {
    let c = emptyChart(geometry: geometry, scale: .linear)
    #expect(count(c) == 0)
    #expect(c.candleShapes.isEmpty)
    #expect(c.overlayShapes.isEmpty)
    #expect(c.volumeShapes.isEmpty)
    #expect(c.kdjShapes.isEmpty)
}

@Test("pushing one bar generates exactly that bar's shapes")
func oneBarGeneratesItsOwnShapes() {
    var c = emptyChart(geometry: geometry, scale: .linear)
    let bar = makeBar(idx: 0)
    let (advanced, generated) = pushGenerating(chart: c, bar: bar)

    #expect(count(advanced) == 1)
    #expect(advanced.candleShapes.count == 1)
    #expect(advanced.volumeShapes.count == 1)
    // No previous bar yet, so no overlay connectors.
    #expect(advanced.overlayShapes.isEmpty)
    #expect(advanced.kdjShapes.isEmpty)

    // The generated candle is keyed on the bar's index.
    #expect(shapeIds(generated.candle).contains("candle:0"))
    #expect(shapeIds(generated.candle).contains("candle:0:w"))
    #expect(shapeIds(generated.candle).contains("candle:0:b"))
    #expect(shapeIds(generated.volume).contains("volume:0"))
}

@Test("the second bar adds its own shapes and leaves the first untouched")
func secondBarPrepends() {
    var c = emptyChart(geometry: geometry, scale: .linear)
    c = push(chart: c, bar: makeBar(idx: 0))
    let firstShapes = c.candleShapes
    c = push(chart: c, bar: makeBar(idx: 1))

    #expect(count(c) == 2)
    #expect(c.candleShapes.count == 2)
    // Newest first.
    #expect(shapeIds(c.candleShapes[0]).contains("candle:1"))
    #expect(shapeIds(c.candleShapes[1]).contains("candle:0"))
    // The first bar's shapes are byte-identical -- not recomputed.
    #expect(c.candleShapes[1] == firstShapes[0])
}

@Test("the count is bar.idx + 1, not a self-incremented counter")
func countComesFromIdx() {
    var c = emptyChart(geometry: geometry, scale: .linear)
    c = push(chart: c, bar: makeBar(idx: 0))
    c = push(chart: c, bar: makeBar(idx: 1))
    #expect(count(c) == 2)
    // A gap in the indices: the count follows the bar's own index.
    c = push(chart: c, bar: makeBar(idx: 7))
    #expect(count(c) == 8)
}

@Test("bounds are carried forward, so a new extreme updates them")
func boundsAreCarried() {
    var c = emptyChart(geometry: geometry, scale: .linear)
    // The main-chart extremes come from the Bollinger outer bands
    // (bb_u3 / bb_l3), with raw high/low as a guard -- not from
    // high/low alone. So the band values are what move the bounds.
    c = push(chart: c, bar: makeBar(idx: 0, bbU3: 120, bbL3: 80))
    let firstLow = c.liveMin
    let firstHigh = c.liveMax
    #expect(firstLow == 80)
    #expect(firstHigh == 120)

    // A bar whose band sits inside the previous range must not move
    // the bounds.
    c = push(chart: c, bar: makeBar(idx: 1, bbU3: 115, bbL3: 85))
    #expect(c.liveMin == firstLow)
    #expect(c.liveMax == firstHigh)

    // A bar with a new extreme must move them.
    c = push(chart: c, bar: makeBar(idx: 2, bbU3: 140, bbL3: 70))
    #expect(c.liveMin < firstLow)
    #expect(c.liveMax > firstHigh)
}

@Test("the first bar sets the reference axis; later bars do not move it")
func referenceAxisIsFixed() {
    var c = emptyChart(geometry: geometry, scale: .linear)
    c = push(chart: c, bar: makeBar(idx: 0, bbU3: 120, bbL3: 80))
    let refMin = c.axisMin
    let refMax = c.axisMax

    // A much wider band moves the live extrema but not the baked
    // reference axis -- the live axis is mapped by one affine
    // transform instead.
    c = push(chart: c, bar: makeBar(idx: 1, bbU3: 200, bbL3: 50))
    #expect(c.axisMin == refMin)
    #expect(c.axisMax == refMax)
    #expect(c.liveMin < refMin)
    #expect(c.liveMax > refMax)
}

@Test("up bars are red and down bars are green")
func coloursFollowDirection() {
    var c = emptyChart(geometry: geometry, scale: .linear)
    let (up, upGen) = pushGenerating(
        chart: c, bar: makeBar(idx: 0, open: 100, close: 110))
    c = up
    let (_, downGen) = pushGenerating(
        chart: c, bar: makeBar(idx: 1, open: 110, close: 100))

    func bodyFill(_ shape: SpecShape) -> String? {
        if case .rect(let id, _, _, _, _, let fill, _) = shape,
           id.raw.hasSuffix(":b")
        {
            return fill
        }
        return nil
    }
    // The body rect is inside the interactive group.
    func findBody(_ shape: SpecShape) -> SpecShape? {
        switch shape {
        case .interactive(_, let children, _):
            return children.first { bodyFill($0) != nil }
        default:
            return nil
        }
    }
    #expect(bodyFill(findBody(upGen.candle)!) == upHex)
    #expect(bodyFill(findBody(downGen.candle)!) == downHex)
}

@Test("overlay connectors appear only from the second bar on")
func overlaysNeedAPreviousBar() {
    var c = emptyChart(geometry: geometry, scale: .linear)
    let (_, first) = pushGenerating(chart: c, bar: makeBar(idx: 0))
    #expect(first.overlays.isEmpty)
    #expect(first.kdj.isEmpty)

    c = push(chart: c, bar: makeBar(idx: 0))
    let (_, second) = pushGenerating(chart: c, bar: makeBar(idx: 1))
    // sma + yin + yang connectors
    #expect(second.overlays.count == 3)
    // k + d + j connectors
    #expect(second.kdj.count == 3)
}

@Test("shape ids are keyed on the bar index, never on list position")
func idsAreStable() {
    var c = emptyChart(geometry: geometry, scale: .linear)
    for i in 0..<5 {
        c = push(chart: c, bar: makeBar(idx: i))
    }
    let ids = c.candleShapes.flatMap { shapeIds($0) }
    // Every bar contributed exactly its own id, wick and body.
    #expect(ids.filter { $0 == "candle:3" }.count == 1)
    #expect(ids.contains("candle:4:w"))
    #expect(ids.contains("candle:0:b"))
    #expect(ids.count == 15)
}

@Test("the tooltip carries OHLC of that bar")
func tooltipHasOHLC() {
    var c = emptyChart(geometry: geometry, scale: .linear)
    let (_, gen) = pushGenerating(
        chart: c, bar: makeBar(idx: 0, open: 1.5, high: 2.5, low: 0.5, close: 2.0))
    guard case .interactive(_, _, let tip) = gen.candle else {
        Issue.record("expected an interactive shape")
        return
    }
    #expect(tip.contains("O 1.50"))
    #expect(tip.contains("H 2.50"))
    #expect(tip.contains("L 0.50"))
    #expect(tip.contains("C 2.00"))
}

@Test("a buy signal draws a marker square, a hold draws nothing")
func markersFollowSignal() {
    var c = emptyChart(geometry: geometry, scale: .linear)
    let (_, buyGen) = pushGenerating(
        chart: c, bar: makeBar(idx: 0, signal: .buy))
    #expect(buyGen.overlays.count == 1)
    #expect(shapeIds(buyGen.overlays[0]).contains("overlays:buy:0"))

    let (_, holdGen) = pushGenerating(
        chart: c, bar: makeBar(idx: 1, signal: .hold))
    #expect(holdGen.overlays.isEmpty)
}
