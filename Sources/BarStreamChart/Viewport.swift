//===----------------------------------------------------------------------===//
//
// Viewport, zoom, pan, and the affine frame.
//
// This is the layer that makes zoom and pan cheap.
//
// The rule the chart depends on: **zooming and panning change only the
// viewport state and one affine transform per layer.** The per-bar
// shapes are never rewritten -- they stay byte-identical across a zoom,
// because the scale is applied to the group that contains them.
//
// That is why `Affine` exists, and why `frame` returns one per data
// layer rather than a redrawn shape list.
//
// Ported from the Gleam `bar_stream_chart` 1.2.0.
//
//===----------------------------------------------------------------------===//

import Foundation

// MARK: - Viewport

/// The default viewport: the most recent `min(160, total)` bars.
public func defaultViewport(total: Int) -> Viewport {
    let visible = min(160, total)
    return Viewport(firstVisible: max(0, total - visible), visibleCount: visible)
}

/// Keep a viewport inside the data bounds.
public func clampViewport(_ vp: Viewport, total: Int) -> Viewport {
    let minVisible = 10
    let visible = max(minVisible, min(total, vp.visibleCount))
    let first = max(0, min(total - visible, vp.firstVisible))
    return Viewport(firstVisible: first, visibleCount: visible)
}

/// Zoom around the cursor: `deltaY < 0` zooms in, `deltaY > 0` zooms out.
public func zoomAt(
    _ vp: Viewport,
    total: Int,
    width: Double,
    deltaY: Double,
    cursorX: Double
) -> Viewport {
    let (left, right) = plotLeftRight(width)
    let plotW = max(right - left, 1.0)
    let frac = max(0.0, min(1.0, (cursorX - left) / plotW))
    let barUnder = vp.firstVisible + Int((frac * Double(vp.visibleCount)).rounded())
    let step = max(1, vp.visibleCount / 8)
    let rawVisible = deltaY < 0.0 ? vp.visibleCount - step : vp.visibleCount + step
    let zoomed = clampViewport(
        Viewport(firstVisible: vp.firstVisible, visibleCount: rawVisible),
        total: total)
    let newFirst = barUnder - Int((frac * Double(zoomed.visibleCount)).rounded())
    return clampViewport(
        Viewport(firstVisible: newFirst, visibleCount: zoomed.visibleCount),
        total: total)
}

/// Pan by a horizontal mouse delta in pixels.
public func panByPixels(
    _ vp: Viewport,
    total: Int,
    width: Double,
    dxPixels: Double
) -> Viewport {
    let (left, right) = plotLeftRight(width)
    let plotW = max(right - left, 1.0)
    let barsPerPx = Double(vp.visibleCount) / plotW
    let deltaBars = Int((dxPixels * barsPerPx).rounded())
    return clampViewport(
        Viewport(
            firstVisible: vp.firstVisible - deltaBars,
            visibleCount: vp.visibleCount),
        total: total)
}

/// Keyboard zoom around the viewport centre -- no pointer coordinate
/// needed. The centre bar stays put; the step is the same
/// eighth-of-window used by `zoomAt`.
public func zoomStep(
    _ vp: Viewport,
    total: Int,
    direction: ZoomDirection
) -> Viewport {
    let centreBar = vp.firstVisible + vp.visibleCount / 2
    let step = max(1, vp.visibleCount / 8)
    let rawVisible: Int
    switch direction {
    case .zoomIn: rawVisible = vp.visibleCount - step
    case .zoomOut: rawVisible = vp.visibleCount + step
    }
    let zoomed = clampViewport(
        Viewport(firstVisible: vp.firstVisible, visibleCount: rawVisible),
        total: total)
    let newFirst = centreBar - zoomed.visibleCount / 2
    return clampViewport(
        Viewport(firstVisible: newFirst, visibleCount: zoomed.visibleCount),
        total: total)
}

/// Keyboard pan by a fixed number of bars -- no mouse pixels needed.
/// One step is an eighth of the visible window (at least one bar).
/// `.panLeft` reveals **older** bars (the window moves back), `.panRight`
/// reveals **newer** bars.
public func panStep(
    _ vp: Viewport,
    total: Int,
    direction: PanDirection
) -> Viewport {
    let step = max(1, vp.visibleCount / 8)
    let shift: Int
    switch direction {
    case .panLeft: shift = -step
    case .panRight: shift = step
    }
    return clampViewport(
        Viewport(firstVisible: vp.firstVisible + shift, visibleCount: vp.visibleCount),
        total: total)
}

// MARK: - Frame

/// The frame for one view: the axes, the crosshair, and one affine per
/// data layer.
public struct Frame: Equatable {
    public var axes: [SpecShape]
    public var crosshair: [SpecShape]
    public var candles: Affine
    public var overlays: Affine
    public var volume: Affine
    public var kdj: Affine
}

/// Compute the frame for a viewport.
///
/// `mouse` is the pointer position in canvas coordinates, or `nil` when
/// there is no pointer (no crosshair).
public func frame(
    _ chart: Chart,
    vp: Viewport,
    mouse: CGPoint?
) -> Frame {
    guard chart.count > 0 else {
        let identity = Affine(scaleX: 1, scaleY: 1, dx: 0, dy: 0)
        return Frame(
            axes: [], crosshair: [],
            candles: identity, overlays: identity,
            volume: identity, kdj: identity)
    }

    let aff = frameAffines(chart, vp)
    let p = panes(chart.geometry)
    let liveTmin = priceTransform(chart.liveMin, chart.priceScale)
    let liveTmax = priceTransform(chart.liveMax, chart.priceScale)

    return Frame(
        axes: axesLayer(p, liveTmin, liveTmax, chart.priceScale),
        crosshair: crosshairLayer(chart, p, liveTmin, liveTmax, mouse),
        candles: aff.price,
        overlays: aff.price,
        volume: aff.volume,
        kdj: aff.kdj)
}

/// The three layer affines, computed once per frame.
func frameAffines(_ chart: Chart, _ vp: Viewport) -> (
    price: Affine, volume: Affine, kdj: Affine
) {
    let fixed = clampViewport(vp, total: chart.count)
    let p = panes(chart.geometry)
    let liveTmin = priceTransform(chart.liveMin, chart.priceScale)
    let liveTmax = priceTransform(chart.liveMax, chart.priceScale)

    let scaleX = baseVisible / Double(max(fixed.visibleCount, 1))
    let dx = p.price.left - Double(fixed.firstVisible) * chart.baseSlot * scaleX

    let (priceScaleY, priceDy) = axisTransform(
        chart.tmin, chart.tmax, liveTmin, liveTmax, p.price)
    let (volScaleY, volDy) = axisTransform(
        0, chart.volAxisMax, 0, chart.liveVolMax, p.volume)
    let (kdjScaleY, kdjDy) = axisTransform(
        0, 100, chart.liveKdjMin, chart.liveKdjMax, p.kdj)

    return (
        price: Affine(scaleX: scaleX, scaleY: priceScaleY, dx: dx, dy: priceDy),
        volume: Affine(scaleX: scaleX, scaleY: volScaleY, dx: dx, dy: volDy),
        kdj: Affine(scaleX: scaleX, scaleY: kdjScaleY, dx: dx, dy: kdjDy))
}

/// Map a reference axis onto the live axis, as a scale and a translate.
func axisTransform(
    _ refLo: Double, _ refHi: Double,
    _ liveLo: Double, _ liveHi: Double,
    _ pane: Pane
) -> (scale: Double, dy: Double) {
    let refSpan = refHi - refLo
    guard refSpan > 0 else {
        // Degenerate reference range: no vertical scaling.
        return (1.0, 0.0)
    }
    let liveSpan = liveHi - liveLo
    let scaleY = liveSpan / refSpan
    // The pane's vertical extent is mapped onto the live span.
    let dy = pane.bottom - liveLo * scaleY
    return (scaleY, dy)
}

/// The plot area's left and right edges.
func plotLeftRight(_ width: Double) -> (Double, Double) {
    (padLeft, width - padRight)
}
