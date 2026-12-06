//===----------------------------------------------------------------------===//
//
// Shape generation for bar-stream-chart (Swift port).
//
// The geometry here is copied from the Gleam original, so the two
// implementations produce the same numbers and the same shape ids.
// Shape ids are stable and keyed on the bar's index -- never on list
// position -- because the backend diffs by id.
//
//===----------------------------------------------------------------------===//

import Foundation

// MARK: - Candle

/// One candle: wick + body rects inside an interactive group keyed by idx.
func candleShape(baseSlot: Double, bar: Bar, points: BarPoints) -> SpecShape {
    let bw = max(baseSlot * 0.62, 1.0)
    let wickW = 1.0
    let wickTop = min(points.highY, points.lowY)
    let wickH = max(abs(points.lowY - points.highY), 1.0)

    let wick = SpecShape.rect(
        id: ShapeId("candle:\(bar.idx):w"),
        x: points.x - wickW / 2,
        y: wickTop,
        width: wickW,
        height: wickH,
        fill: wickHex,
        opacity: nil)

    let bodyTop = min(points.openY, points.closeY)
    let bodyH = max(abs(points.closeY - points.openY), 1.0)
    // Up is red, down is green.
    let fill = bar.close >= bar.open ? upHex : downHex

    let body = SpecShape.rect(
        id: ShapeId("candle:\(bar.idx):b"),
        x: points.x - bw / 2,
        y: bodyTop,
        width: bw,
        height: bodyH,
        fill: fill,
        opacity: nil)

    let tip = "O \(f2(bar.open))  H \(f2(bar.high))  "
        + "L \(f2(bar.low))  C \(f2(bar.close))"

    return .interactive(
        id: ShapeId("candle:\(bar.idx)"),
        children: [wick, body],
        tooltip: tip)
}

// MARK: - Volume

/// One volume bar, keyed by idx; opacity carried as an optional field.
func volumeShape(_ chart: Chart, bar: Bar, points: BarPoints) -> SpecShape {
    let p = panes(chart.geometry).volume
    let bw = max(chart.baseSlot * 0.62, 1.0)
    let h = p.bottom - points.volumeY
    let fill = bar.close >= bar.open ? volUpHex : volDownHex
    return .rect(
        id: ShapeId("volume:\(bar.idx)"),
        x: points.x - bw / 2,
        y: points.volumeY,
        width: bw,
        height: h,
        fill: fill,
        opacity: 0.6)
}

// MARK: - Segments

/// One adjacent-bar indicator segment, keyed on the NEWER bar's idx.
func segment(
    _ value: (BarPoints) -> Double,
    idPrefix: String,
    color: String,
    width: Double,
    previous: BarPoints,
    points: BarPoints
) -> SpecShape {
    .path(
        id: ShapeId("\(idPrefix):\(points.idx)"),
        commands: [
            .moveTo(x: previous.x, y: value(previous)),
            .lineTo(x: points.x, y: value(points)),
        ],
        stroke: Stroke(color: color, width: width))
}

// MARK: - Markers

/// The signal marker for one bar, if it has one.
///
/// Buy draws a square below the bar's low; sell draws one above its high.
/// The other signals are deliberately not drawn.
func markerShape(_ geometry: Geometry, _ bar: Bar, _ points: BarPoints) -> [SpecShape] {
    let p = panes(geometry).price
    let size = 8.0
    let cidx = String(bar.idx)
    switch bar.signal {
    case .buy:
        let y = min(p.bottom - size, points.lowY + 12.0)
        return [
            .rect(
                id: ShapeId("overlays:buy:\(cidx)"),
                x: points.x - size / 2,
                y: y,
                width: size,
                height: size,
                fill: buyHex,
                opacity: nil)
        ]
    case .sell:
        let y = max(p.top, points.highY - 20.0)
        return [
            .rect(
                id: ShapeId("overlays:sell:\(cidx)"),
                x: points.x - size / 2,
                y: y,
                width: size,
                height: size,
                fill: sellHex,
                opacity: nil)
        ]
    case .hold, .call, .put, .watch:
        return []
    }
}

// MARK: - Per-bar shape generation

/// Generate exactly this bar's shapes.
///
/// Connectors use the previous bar's already-computed points, carried in
/// the chart.
func barShapes(
    _ chart: Chart,
    _ bar: Bar,
    _ points: BarPoints,
    _ previous: BarPoints?
) -> GeneratedShapes {
    let candle = candleShape(baseSlot: chart.baseSlot, bar: bar, points: points)
    let marker = markerShape(chart.geometry, bar, points)

    var overlays = marker
    if let prev = previous {
        overlays = [
            segment({ $0.smaY }, idPrefix: "overlays:sma", color: upSmaHex,
                    width: 1.5, previous: prev, points: points),
            segment({ $0.yinY }, idPrefix: "overlays:yin", color: yinHex,
                    width: 1.0, previous: prev, points: points),
            segment({ $0.yangY }, idPrefix: "overlays:yang", color: yangHex,
                    width: 1.0, previous: prev, points: points),
        ] + marker
    }

    var kdj: [SpecShape] = []
    if let prev = previous {
        kdj = [
            segment({ $0.kY }, idPrefix: "kdj:k", color: kdjKHex, width: 1.0,
                    previous: prev, points: points),
            segment({ $0.dY }, idPrefix: "kdj:d", color: kdjDHex, width: 1.0,
                    previous: prev, points: points),
            segment({ $0.jY }, idPrefix: "kdj:j", color: kdjJHex, width: 1.0,
                    previous: prev, points: points),
        ]
    }

    return GeneratedShapes(
        candle: candle,
        overlays: overlays,
        volume: volumeShape(chart, bar: bar, points: points),
        kdj: kdj)
}
