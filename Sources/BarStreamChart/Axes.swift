//===----------------------------------------------------------------------===//
//
// The axes and crosshair layers.
//
// These two layers are **recomputed on every frame** -- unlike the bar
// layers, which are generated once per bar and never rewritten.
//
// That asymmetry is deliberate: axes and crosshair depend on the
// viewport and the pointer, so they cannot be baked. The bar layers
// can, which is what keeps a zoom cheap.
//
// Ported from the Gleam `bar_stream_chart` 1.2.0.
//
//===----------------------------------------------------------------------===//

import Foundation

#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// The crosshair colour.
let crosshairHex = "#6e7681"

/// One-decimal formatting, matching the original's `f1`.
func f1(_ value: Double) -> String {
    String(format: "%.1f", value)
}

/// Two-decimal formatting, matching the original's `f2`.
func f2(_ value: Double) -> String {
    String(format: "%.2f", value)
}

/// Undo the price transform (identity for linear, exp for log).
func untransform(_ value: Double, _ scale: PriceScale) -> Double {
    switch scale {
    case .linear: return value
    case .log: return exp(value)
    }
}

/// The horizontal grid lines and the price labels.
func axesLayer(
    _ p: Panes,
    _ tmin: Double,
    _ tmax: Double,
    _ scale: PriceScale
) -> [SpecShape] {
    let price = p.price
    let steps = [0.0, 0.25, 0.5, 0.75, 1.0]

    var grid: [SpecShape] = []
    var labels: [SpecShape] = []

    for (i, f) in steps.enumerated() {
        let y = price.top + f * (price.bottom - price.top)

        grid.append(
            .line(
                id: ShapeId("axes:grid:\(i)"),
                x1: price.left, y1: y,
                x2: price.right, y2: y,
                stroke: Stroke(color: gridHex, width: 1.0)))

        let raw = untransform(tmin + f * (tmax - tmin), scale)
        labels.append(
            .text(
                id: ShapeId("axes:label:\(i)"),
                x: price.right + 4.0, y: y,
                content: f1(raw),
                fill: labelHex, size: 10.0))
    }

    return grid + labels
}

/// The crosshair lines and the price label, when the pointer is over the
/// price pane.
func crosshairLayer(
    _ chart: Chart,
    _ p: Panes,
    _ liveTmin: Double,
    _ liveTmax: Double,
    _ mouse: CGPoint?
) -> [SpecShape] {
    guard let mouse else { return [] }
    guard mouse.x >= p.price.left && mouse.x <= p.price.right else {
        return []
    }

    var out: [SpecShape] = [
        .line(
            id: ShapeId("crosshair:v"),
            x1: mouse.x, y1: p.price.top,
            x2: mouse.x, y2: p.kdj.bottom,
            stroke: Stroke(color: crosshairHex, width: 1.0))
    ]

    // The horizontal line only appears while the pointer is inside the
    // price pane.
    guard mouse.y >= p.price.top && mouse.y <= p.price.bottom else {
        return out
    }

    let f = (p.price.bottom - mouse.y) / (p.price.bottom - p.price.top)
    let raw = untransform(
        liveTmin + f * (liveTmax - liveTmin), chart.priceScale)

    out.append(
        .line(
            id: ShapeId("crosshair:h"),
            x1: p.price.left, y1: mouse.y,
            x2: p.price.right, y2: mouse.y,
            stroke: Stroke(color: crosshairHex, width: 1.0)))

    out.append(
        .text(
            id: ShapeId("crosshair:p"),
            x: p.price.right + 4.0, y: mouse.y,
            content: f2(raw),
            fill: crosshairHex, size: 10.0))

    return out
}

// MARK: - The six layers

/// The six canvas layers produced for one view.
///
/// The four data layers are wrapped in a group that carries the layer's
/// affine transform. That is the whole trick behind cheap zooming: the
/// per-bar shapes inside are never rewritten, only the group's
/// transform changes.
public struct ChartShapes {
    /// The grid lines and the price labels. Not transformed: they are
    /// recomputed for the current viewport.
    public var axes: [SpecShape]
    /// The candle bodies and wicks, wrapped in their transform group.
    public var candles: [SpecShape]
    /// The indicator lines, wrapped in their transform group.
    public var overlays: [SpecShape]
    /// The volume bars, wrapped in their transform group.
    public var volume: [SpecShape]
    /// The KDJ lines, wrapped in their transform group.
    public var kdj: [SpecShape]
    /// The crosshair lines and label. Not transformed.
    public var crosshair: [SpecShape]

    /// The affine each data layer was wrapped with, for backends that
    /// prefer to apply the transform themselves rather than draw a
    /// group.
    public var candlesAffine: Affine
    public var overlaysAffine: Affine
    public var volumeAffine: Affine
    public var kdjAffine: Affine

    public init(
        axes: [SpecShape], candles: [SpecShape], overlays: [SpecShape],
        volume: [SpecShape], kdj: [SpecShape], crosshair: [SpecShape],
        candlesAffine: Affine = Affine(scaleX: 1, scaleY: 1, dx: 0, dy: 0),
        overlaysAffine: Affine = Affine(scaleX: 1, scaleY: 1, dx: 0, dy: 0),
        volumeAffine: Affine = Affine(scaleX: 1, scaleY: 1, dx: 0, dy: 0),
        kdjAffine: Affine = Affine(scaleX: 1, scaleY: 1, dx: 0, dy: 0)
    ) {
        self.axes = axes
        self.candles = candles
        self.overlays = overlays
        self.volume = volume
        self.kdj = kdj
        self.crosshair = crosshair
        self.candlesAffine = candlesAffine
        self.overlaysAffine = overlaysAffine
        self.volumeAffine = volumeAffine
        self.kdjAffine = kdjAffine
    }
}

/// Assemble the six layers for a view.
///
/// The data layers come back wrapped in a group carrying their affine
/// transform, so a backend can draw them as-is. The per-bar shapes
/// inside the group are the same objects the chart has been carrying
/// since each bar was pushed -- a zoom changes the wrapper, never the
/// contents.
public func shapes(
    _ chart: Chart,
    vp: Viewport,
    mouse: CGPoint?
) -> ChartShapes {
    let f = frame(chart, vp: vp, mouse: mouse)

    func wrapped(_ name: String, _ layer: [SpecShape], _ affine: Affine)
        -> [SpecShape]
    {
        guard !layer.isEmpty else { return [] }
        return [
            .group(
                id: ShapeId(name),
                children: layer,
                transforms: affine.specTransforms)
        ]
    }

    return ChartShapes(
        axes: f.axes,
        candles: wrapped("candles", chart.candleShapes, f.candles),
        overlays: wrapped("overlays", chart.overlayShapes, f.overlays),
        volume: wrapped("volume", chart.volumeShapes, f.volume),
        kdj: wrapped("kdj", chart.kdjShapes, f.kdj),
        crosshair: f.crosshair,
        candlesAffine: f.candles,
        overlaysAffine: f.overlays,
        volumeAffine: f.volume,
        kdjAffine: f.kdj)
}
