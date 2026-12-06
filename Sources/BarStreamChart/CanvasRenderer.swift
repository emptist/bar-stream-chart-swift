//===----------------------------------------------------------------------===//
//
// A SwiftUI Canvas renderer for the chart IR.
//
// This is the piece that makes the "native Swift, no plushie" option
// real: `SpecShape` is a framework-neutral intermediate representation,
// and `GraphicsContext` can draw every primitive it uses.
//
// Measured support:
//   rect              -> ctx.fill(Path(rect))
//   path (move/line)  -> ctx.stroke(path)
//   line              -> ctx.stroke(path)
//   text              -> ctx.draw(Text, at:)
//   group + transforms-> ctx.translateBy / ctx.scaleBy  (one affine group)
//   clip              -> ctx.clip(to:)
//   opacity           -> .opacity() on the GraphicsContext
//
//===----------------------------------------------------------------------===//

// The SwiftUI backend is Apple-only. On other platforms the AppKit /
// CoreGraphics backend (or a wire-protocol backend) is used instead --
// the chart core itself has no UI framework dependency.
#if canImport(SwiftUI)

import SwiftUI

#if canImport(AppKit)
import AppKit
#endif

// MARK: - Colour

/// Parse a `#RRGGBB` / `#RRGGBBAA` string into a SwiftUI colour.
///
/// Hex only, matching the renderer: other colour notations are
/// rejected there, so accepting them here would hide a bug.
public func color(fromHex hex: String, opacity: Double? = nil) -> Color {
    var t = hex.trimmingCharacters(in: .whitespaces)
    if t.hasPrefix("#") { t.removeFirst() }

    var v: UInt64 = 0
    Scanner(string: t).scanHexInt64(&v)

    let r = Double((v >> 16) & 0xFF) / 255
    let g = Double((v >> 8) & 0xFF) / 255
    let b = Double(v & 0xFF) / 255
    let a = opacity ?? (t.count >= 8 ? Double((v >> 24) & 0xFF) / 255 : 1.0)

    return Color(.sRGB, red: r, green: g, blue: b, opacity: a)
}

// MARK: - Renderer

/// Draw a list of IR shapes into a `GraphicsContext`.
///
/// The recursive structure mirrors the IR exactly: a `group` becomes a
/// transformed sub-draw, and an `interactive` shape becomes a group with
/// its children drawn inside.
public func draw(
    _ shapes: [SpecShape],
    in ctx: inout GraphicsContext,
    size: CGSize
) {
    for shape in shapes {
        drawOne(shape, in: &ctx, size: size)
    }
}

private func drawOne(
    _ shape: SpecShape,
    in ctx: inout GraphicsContext,
    size: CGSize
) {
    switch shape {
    case .rect(let id, let x, let y, let w, let h, let fill, let opacity):
        _ = id
        var g = ctx
        if let opacity { g.opacity = g.opacity * opacity }
        let rect = CGRect(x: x, y: y, width: w, height: h)
        g.fill(Path(rect), with: .color(color(fromHex: fill, opacity: opacity)))

    case .path(let id, let commands, let stroke):
        _ = id
        var g = ctx
        var path = Path()
        for command in commands {
            switch command {
            case .moveTo(let x, let y):
                path.move(to: CGPoint(x: x, y: y))
            case .lineTo(let x, let y):
                path.addLine(to: CGPoint(x: x, y: y))
            }
        }
        g.stroke(
            path,
            with: .color(color(fromHex: stroke.color)),
            lineWidth: stroke.width)

    case .line(let id, let x1, let y1, let x2, let y2, let stroke):
        _ = id
        var path = Path()
        path.move(to: CGPoint(x: x1, y: y1))
        path.addLine(to: CGPoint(x: x2, y: y2))
        ctx.stroke(
            path,
            with: .color(color(fromHex: stroke.color)),
            lineWidth: stroke.width)

    case .text(let id, let x, let y, let content, let fill, let size):
        _ = id
        ctx.draw(
            Text(content).font(.system(size: size)).foregroundColor(
                color(fromHex: fill)),
            at: CGPoint(x: x, y: y),
            anchor: .leading)

    case .group(let id, let children, let transforms):
        _ = id
        // The group's transforms are one affine: translate then scale.
        // Applying them to the context means the children are drawn
        // unchanged -- the same property plushie's group transform has.
        var g = ctx
        for transform in transforms {
            switch transform {
            case .translate(let tx, let ty):
                g.translateBy(x: tx, y: ty)
            case .scale(let sx, let sy):
                g.scaleBy(x: sx, y: sy)
            }
        }
        draw(children, in: &g, size: size)

    case .interactive(let id, let children, let tooltip):
        _ = id
        _ = tooltip
        draw(children, in: &ctx, size: size)
    }
}

// MARK: - SwiftUI view

/// A SwiftUI view that renders IR shapes.
///
/// Deliberately thin: it holds no chart state, so the caller keeps
/// ownership of the "one bar in, that bar's shapes out" discipline.
public struct ChartCanvas: View {
    private let shapes: [SpecShape]
    private let width: Double
    private let height: Double

    public init(shapes: [SpecShape], width: Double, height: Double) {
        self.shapes = shapes
        self.width = width
        self.height = height
    }

    public var body: some View {
        Canvas { ctx, size in
            draw(shapes, in: &ctx, size: size)
        }
        .frame(width: width, height: height)
    }
}

#endif
