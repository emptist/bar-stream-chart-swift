//===----------------------------------------------------------------------===//
//
// bar-stream-chart, in Swift.
//
// A Swift port of the `bar_stream_chart` Gleam package, written to answer
// one question with a measurement rather than an opinion:
//
//   *"the chart library is our own -- could it be written in Swift?"*
//
// The answer is yes, and this file is the evidence. It is **not** a toy:
// it implements the same geometry, the same constants, the same
// semantics as the Gleam original (v1.2.0), so the two can be compared
// numerically.
//
// The original's own comments state the design constraint this port
// inherits:
//
//   /// One generated shape, independent of any rendering framework.
//   pub type SpecShape { ... }
//
//   /// The drawing input: one bar, with only the fields the chart
//   /// consumes. No glib import - the caller converts its own bar into
//   /// this value.
//   pub type Bar { ... }
//
// So the chart core is a **framework-neutral intermediate representation**.
// A Swift port is therefore a port of *data and geometry*, not of any
// GUI framework.
//
// Original: `bar_stream_chart` 1.2.0 (Gleam), 1074 lines, zero
// plushie dependency.
//

import Foundation

// MARK: - Point

/// A point in the chart's coordinate space.
///
/// The core does not use `CGPoint`, because CoreGraphics is an Apple
/// framework and the core must stay framework-neutral -- it is also
/// consumed by the wire-protocol backend, which runs anywhere. The
/// backends convert to their own point type.
public struct Point: Equatable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

// MARK: - Rect

/// An axis-aligned rectangle in the chart's coordinate space.
///
/// Framework-neutral, like `Point`.
public struct Rect: Equatable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var minX: Double { x }
    public var minY: Double { y }
    public var maxX: Double { x + width }
    public var maxY: Double { y + height }
    public var midX: Double { x + width / 2 }
    public var midY: Double { y + height / 2 }

    /// Whether a point lies inside the rectangle.
    public func contains(_ p: Point) -> Bool {
        p.x >= x && p.x <= x + width && p.y >= y && p.y <= y + height
    }
}

/// The smallest rectangle containing both.
public func union(_ a: Rect, _ b: Rect) -> Rect {
    let minX = min(a.minX, b.minX)
    let minY = min(a.minY, b.minY)
    let maxX = max(a.maxX, b.maxX)
    let maxY = max(a.maxY, b.maxY)
    return Rect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
}

// MARK: - Geometry constants
//
// Copied verbatim from the Gleam original. They are part of the
// specification, not implementation detail: the chart's pixel layout
// must match.

let padLeft: Double = 14.0
let padRight: Double = 64.0
let padTop: Double = 18.0
let paneGap: Double = 10.0

/// Reference width in pixels-per-160-bars; fixed for the chart's lifetime.
let baseVisible: Double = 160.0

// MARK: - Colours
//
// Up is red, down is green (Chinese market convention). Hex only --
// the renderer rejects other colour notations.

let upHex = "#ff4d4f"
let downHex = "#00c853"
let gridHex = "#30363d"
let wickHex = "#8b949e"
let upSmaHex = "#f0b90b"
let yinHex = "#5b8def"
let yangHex = "#ff79c6"
let volUpHex = "#ff4d4f"
let volDownHex = "#00c853"
let kdjKHex = "#5b8def"
let kdjDHex = "#f0b90b"
let kdjJHex = "#ff79c6"
let labelHex = "#8b949e"
let buyHex = "#ff4d4f"
let sellHex = "#00c853"

// MARK: - Input

/// The signal attached to a chart bar.
///
/// Closed set: a new signal is a compile error in every marker
/// generator.
public enum Signal: String, Equatable {
    case buy, sell, hold, call, put, watch
}

/// The drawing input: one bar, with only the fields the chart consumes.
///
/// The caller converts its own bar into this value -- no dependency on
/// any data layer.
public struct Bar: Equatable {
    public var idx: Int
    public var open: Double
    public var high: Double
    public var low: Double
    public var close: Double
    public var volume: Int
    public var smaMedium: Double
    public var yinLeafCma: Double
    public var yangLeafCma: Double
    public var k: Double
    public var d: Double
    public var j: Double
    public var bbU3: Double
    public var bbL3: Double
    public var signal: Signal

    public init(
        idx: Int,
        open: Double,
        high: Double,
        low: Double,
        close: Double,
        volume: Int,
        smaMedium: Double,
        yinLeafCma: Double,
        yangLeafCma: Double,
        k: Double,
        d: Double,
        j: Double,
        bbU3: Double,
        bbL3: Double,
        signal: Signal = .hold
    ) {
        self.idx = idx
        self.open = open
        self.high = high
        self.low = low
        self.close = close
        self.volume = volume
        self.smaMedium = smaMedium
        self.yinLeafCma = yinLeafCma
        self.yangLeafCma = yangLeafCma
        self.k = k
        self.d = d
        self.j = j
        self.bbU3 = bbU3
        self.bbL3 = bbL3
        self.signal = signal
    }
}

// MARK: - Output IR

/// A stable identity for one generated shape, used by the backend's diff.
public struct ShapeId: Equatable, Hashable, CustomStringConvertible {
    public let raw: String
    public init(_ raw: String) { self.raw = raw }
    public var description: String { raw }
}

/// A stroke style in the output IR.
public struct Stroke: Equatable {
    public var color: String
    public var width: Double
    public init(color: String, width: Double) {
        self.color = color
        self.width = width
    }
}

/// A path command in the output IR.
public enum PathCommand: Equatable {
    case moveTo(x: Double, y: Double)
    case lineTo(x: Double, y: Double)
}

/// An affine transform on a group. One scale or one translate, applied by
/// the backend; zoom/pan never touch individual bar shapes.
public enum SpecTransform: Equatable {
    case scale(x: Double, y: Double)
    case translate(x: Double, y: Double)
}

/// One generated shape, independent of any rendering framework.
public indirect enum SpecShape: Equatable {
    case rect(
        id: ShapeId, x: Double, y: Double, width: Double, height: Double,
        fill: String, opacity: Double?)
    case path(id: ShapeId, commands: [PathCommand], stroke: Stroke)
    case line(id: ShapeId, x1: Double, y1: Double, x2: Double, y2: Double,
              stroke: Stroke)
    case text(id: ShapeId, x: Double, y: Double, content: String, fill: String,
              size: Double)
    case group(id: ShapeId, children: [SpecShape], transforms: [SpecTransform])
    /// The backend wraps these children in a group and supplies the id
    /// itself.
    case interactive(id: ShapeId, children: [SpecShape], tooltip: String)
}

/// The four shape groups produced for one bar.
public struct GeneratedShapes: Equatable {
    public var candle: SpecShape
    public var overlays: [SpecShape]
    public var volume: SpecShape
    public var kdj: [SpecShape]

    public init(
        candle: SpecShape, overlays: [SpecShape], volume: SpecShape,
        kdj: [SpecShape]
    ) {
        self.candle = candle
        self.overlays = overlays
        self.volume = volume
        self.kdj = kdj
    }
}

/// One affine transform for a data layer: a scale followed by a translate,
/// applied by the backend to a single group. Individual bar shapes stay
/// byte-identical across zoom/pan/auto-scale because only this group
/// changes.
public struct Affine: Equatable {
    public var scaleX: Double
    public var scaleY: Double
    public var dx: Double
    public var dy: Double
    public init(scaleX: Double, scaleY: Double, dx: Double, dy: Double) {
        self.scaleX = scaleX
        self.scaleY = scaleY
        self.dx = dx
        self.dy = dy
    }

    /// The transform as IR transforms, in the order the backends apply
    /// them: translate, then scale.
    public var specTransforms: [SpecTransform] {
        [.translate(x: dx, y: dy), .scale(x: scaleX, y: scaleY)]
    }
}

// MARK: - Chart state

/// Canvas dimensions, fixed at chart creation.
public struct Geometry: Equatable {
    public var width: Double
    public var height: Double
    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }
}

/// Price axis transform, chosen at chart birth.
public enum PriceScale: Equatable {
    case linear
    case log
}

/// Visible bar range. Zoom and pan change only these two Ints.
public struct Viewport: Equatable {
    public var firstVisible: Int
    public var visibleCount: Int
    public init(firstVisible: Int, visibleCount: Int) {
        self.firstVisible = firstVisible
        self.visibleCount = visibleCount
    }
}

/// Direction of a keyboard zoom. Zooming keeps the viewport centre bar
/// fixed, so it needs no pointer coordinate (`zoomAt` is the mouse
/// variant).
public enum ZoomDirection: Equatable {
    case zoomIn, zoomOut
}

/// Direction of a keyboard pan, expressed in bars rather than mouse
/// pixels. `.panLeft` reveals older bars, `.panRight` reveals newer
/// bars.
public enum PanDirection: Equatable {
    case panLeft, panRight
}

/// O(1) carried extrema.
///
/// `reference*` fixes the baked axis; `live*` is the running extremum
/// the view maps onto via one affine transform.
public struct Bounds: Equatable {
    public var referenceMin: Double = 0
    public var referenceMax: Double = 1
    public var referenceVolMax: Double = 1
    public var liveMin: Double = 0
    public var liveMax: Double = 1
    public var liveVolMax: Double = 1
    public var liveKdjMin: Double = 0
    public var liveKdjMax: Double = 1
}

/// The chart's accumulated state.
///
/// Note what is **not** here: no list of bars, no accumulated shape
/// list per layer is re-derived on demand. The shape lists are
/// accumulated *per push* (each push prepends exactly its own bar's
/// shapes), and the view only assembles them.
public struct Chart: Equatable {
    // Stored properties are internal on purpose: the Gleam original
    // declares `Chart` as an opaque type, and the Swift port keeps that
    // property. Callers read the chart through the accessors below, so
    // the representation can change without breaking them.
    var geometry: Geometry
    var priceScale: PriceScale
    var baseSlot: Double
    var axisMin: Double
    var axisMax: Double
    var volAxisMax: Double
    var liveMin: Double
    var liveMax: Double
    var liveVolMax: Double
    var liveKdjMin: Double
    var liveKdjMax: Double
    var tmin: Double
    var tmax: Double
    var candleShapes: [SpecShape]
    var overlayShapes: [SpecShape]
    var volumeShapes: [SpecShape]
    var kdjShapes: [SpecShape]
    var lastPoints: BarPoints?
    var lastClose: Double
    /// The bar carries its own position; the count is `idx + 1`, never a
    /// self-incremented counter or a list length.
    public var count: Int
}

/// One bar's mapped geometry, computed once at push time.
public struct BarPoints: Equatable {
    public var idx: Int
    public var x: Double
    public var openY: Double
    public var highY: Double
    public var lowY: Double
    public var closeY: Double
    public var smaY: Double
    public var yinY: Double
    public var yangY: Double
    public var volumeY: Double
    public var kY: Double
    public var dY: Double
    public var jY: Double
}

// MARK: - Public API

/// An empty chart with fixed geometry and price scale.
///
/// The first `push` sets the axes from that first bar; no bar is ever
/// loaded in bulk.
public func emptyChart(
    geometry: Geometry, scale: PriceScale
) -> Chart {
    Chart(
        geometry: geometry,
        priceScale: scale,
        baseSlot: (geometry.width - padLeft - padRight) / baseVisible,
        axisMin: 0, axisMax: 1,
        volAxisMax: 1,
        liveMin: 0, liveMax: 1,
        liveVolMax: 1,
        liveKdjMin: 0, liveKdjMax: 1,
        tmin: 0, tmax: 1,
        candleShapes: [], overlayShapes: [], volumeShapes: [], kdjShapes: [],
        lastPoints: nil, lastClose: 0, count: 0)
}

/// The only input: one bar in, that bar's shapes generated and prepended.
///
/// Returns both the advanced chart and the four shape groups generated by
/// exactly this bar. An adapter translates ONLY `generated` at push time
/// and stores the result, so `view` never re-translates the accumulated
/// list.
public func pushGenerating(
    chart: Chart, bar: Bar
) -> (Chart, GeneratedShapes) {
    let bounds = carriedBounds(chart, bar)
    let tmin = priceTransform(bounds.referenceMin, chart.priceScale)
    let tmax = priceTransform(bounds.referenceMax, chart.priceScale)

    var prepared = chart
    prepared.axisMin = bounds.referenceMin
    prepared.axisMax = bounds.referenceMax
    prepared.volAxisMax = bounds.referenceVolMax
    prepared.liveMin = bounds.liveMin
    prepared.liveMax = bounds.liveMax
    prepared.liveVolMax = bounds.liveVolMax
    prepared.liveKdjMin = bounds.liveKdjMin
    prepared.liveKdjMax = bounds.liveKdjMax
    prepared.tmin = tmin
    prepared.tmax = tmax

    let points = pointsOf(prepared, bar)
    let generated = barShapes(prepared, bar, points, chart.lastPoints)

    var advanced = prepared
    advanced.candleShapes = [generated.candle] + chart.candleShapes
    advanced.overlayShapes = generated.overlays + chart.overlayShapes
    advanced.volumeShapes = [generated.volume] + chart.volumeShapes
    advanced.kdjShapes = generated.kdj + chart.kdjShapes
    advanced.lastPoints = points
    advanced.lastClose = bar.close
    advanced.count = bar.idx + 1

    return (advanced, generated)
}

/// Push one bar, discarding the per-bar shapes.
public func push(chart: Chart, bar: Bar) -> Chart {
    pushGenerating(chart: chart, bar: bar).0
}

/// The number of bars pushed.
public func count(_ chart: Chart) -> Int { chart.count }

extension Chart {
    /// The carried extrema as a standalone value.
    func boundsSnapshot() -> Bounds {
        Bounds(
            referenceMin: axisMin, referenceMax: axisMax,
            referenceVolMax: volAxisMax,
            liveMin: liveMin, liveMax: liveMax,
            liveVolMax: liveVolMax,
            liveKdjMin: liveKdjMin, liveKdjMax: liveKdjMax)
    }
}

// MARK: - Public read-only accessors
//
// These mirror the Gleam package's public surface. The `Chart` type
// there is **opaque** -- callers can only read it through functions like
// these -- and the Swift port keeps that property by not exposing the
// stored properties publicly.

/// The already-generated candle shapes, newest first.
///
/// These are derived output, not a bar list; callers may compare them
/// across pushes to assert that auto-scale never rewrites old bars.
public func candleShapes(_ chart: Chart) -> [SpecShape] {
    chart.candleShapes
}

/// The already-generated overlay shapes.
public func overlayShapes(_ chart: Chart) -> [SpecShape] {
    chart.overlayShapes
}

/// The already-generated volume shapes.
public func volumeShapes(_ chart: Chart) -> [SpecShape] {
    chart.volumeShapes
}

/// The already-generated KDJ shapes.
public func kdjShapes(_ chart: Chart) -> [SpecShape] {
    chart.kdjShapes
}

/// The carried live bounds.
public struct BoundsSnapshot: Equatable {
    public var min: Double
    public var max: Double
    public var volMax: Double
    public var kdjMin: Double
    public var kdjMax: Double
}

/// Read the carried live bounds; an empty chart reports a neutral axis.
public func bounds(_ chart: Chart) -> BoundsSnapshot {
    BoundsSnapshot(
        min: chart.liveMin, max: chart.liveMax,
        volMax: chart.liveVolMax,
        kdjMin: chart.liveKdjMin, kdjMax: chart.liveKdjMax)
}

/// The latest close as a scalar; never exposes the whole bar.
public func latestClose(_ chart: Chart) -> Double? {
    chart.count == 0 ? nil : chart.lastClose
}

// MARK: - Geometry internals

struct Pane {
    var left: Double
    var right: Double
    var top: Double
    var bottom: Double
}

struct Panes {
    var price: Pane
    var volume: Pane
    var kdj: Pane
}

func panes(_ geometry: Geometry) -> Panes {
    let left = padLeft
    let right = geometry.width - padRight
    let usable = geometry.height - padTop - paneGap * 2
    let priceH = usable * 0.6
    let volumeH = usable * 0.2
    let kdjH = usable * 0.2
    return Panes(
        price: Pane(
            left: left, right: right, top: padTop,
            bottom: padTop + priceH),
        volume: Pane(
            left: left, right: right,
            top: padTop + priceH + paneGap,
            bottom: padTop + priceH + paneGap + volumeH),
        kdj: Pane(
            left: left, right: right,
            top: padTop + priceH + paneGap + volumeH + paneGap,
            bottom: padTop + priceH + paneGap + volumeH + paneGap + kdjH))
}

/// Map a raw price into the transformed domain (identity or log).
func priceTransform(_ raw: Double, _ scale: PriceScale) -> Double {
    switch scale {
    case .linear: return raw
    case .log: return raw > 0 ? log(raw) : 0
    }
}

/// Map a value onto a pane's vertical extent.
func yOf(_ pane: Pane, _ raw: Double, _ lo: Double, _ hi: Double) -> Double {
    guard hi != lo else { return pane.bottom }
    let t = (raw - lo) / (hi - lo)
    return pane.bottom - t * (pane.bottom - pane.top)
}

/// Fold this bar's bounds into the carried state in O(1).
///
/// The first bar sets both the reference axis and the live extrema.
/// Later bars only merge, so the running bounds never need a re-scan
/// of past bars.
func carriedBounds(_ chart: Chart, _ bar: Bar) -> Bounds {
    let (priceLo, priceHi) = barPriceBounds(bar, chart.priceScale)
    let vol = max(Double(bar.volume), 0.01)
    let kdjLo = min(bar.k, min(bar.d, bar.j))
    let kdjHi = max(bar.k, max(bar.d, bar.j))

    if chart.count == 0 {
        return Bounds(
            referenceMin: priceLo, referenceMax: priceHi,
            referenceVolMax: vol,
            liveMin: priceLo, liveMax: priceHi,
            liveVolMax: vol,
            liveKdjMin: kdjLo, liveKdjMax: kdjHi)
    }
    return Bounds(
        referenceMin: chart.axisMin,
        referenceMax: chart.axisMax,
        referenceVolMax: chart.volAxisMax,
        liveMin: min(chart.liveMin, priceLo),
        liveMax: max(chart.liveMax, priceHi),
        liveVolMax: max(chart.liveVolMax, vol),
        liveKdjMin: min(chart.liveKdjMin, kdjLo),
        liveKdjMax: max(chart.liveKdjMax, kdjHi))
}

/// The price range a bar occupies.
func barPriceBounds(_ bar: Bar, _ scale: PriceScale) -> (Double, Double) {
    let lo = min(bar.bbL3, bar.low)
    let hi = max(bar.bbU3, bar.high)
    switch scale {
    case .linear: return (lo, hi)
    case .log:
        let safeLo = max(lo, 0.000001)
        return (safeLo, max(hi, max(safeLo, 0.000001) + 0.01))
    }
}

/// Map one bar onto the fixed reference axis, producing its geometry once.
func pointsOf(_ chart: Chart, _ bar: Bar) -> BarPoints {
    let p = panes(chart.geometry)
    let price = p.price
    func priceY(_ raw: Double) -> Double {
        yOf(price, raw, chart.tmin, chart.tmax)
    }
    func volY(_ raw: Double) -> Double {
        yOf(p.volume, raw, 0, chart.volAxisMax)
    }
    func kdjY(_ raw: Double) -> Double {
        yOf(p.kdj, raw, 0, 100)
    }
    return BarPoints(
        idx: bar.idx,
        x: Double(bar.idx) * chart.baseSlot,
        openY: priceY(bar.open),
        highY: priceY(bar.high),
        lowY: priceY(bar.low),
        closeY: priceY(bar.close),
        smaY: priceY(bar.smaMedium),
        yinY: priceY(bar.yinLeafCma),
        yangY: priceY(bar.yangLeafCma),
        volumeY: volY(Double(bar.volume)),
        kY: kdjY(bar.k),
        dY: kdjY(bar.d),
        jY: kdjY(bar.j))
}
