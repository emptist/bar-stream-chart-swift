//===----------------------------------------------------------------------===//
//
// An AppKit renderer for the chart IR.
//
// Why AppKit and not SwiftUI: a Mac app's native layer is AppKit.
// SwiftUI is a declarative layer on top of it. For a custom-drawn
// chart the draw path matters, and AppKit gives it directly:
// `NSView.draw(_:)` with a CoreGraphics context -- no view-tree
// diffing in the drawing path, an explicit coordinate system, and
// off-screen rendering into a bitmap (which is what makes headless
// pixel assertions possible).
//
// The same IR renders on iOS via UIKit (`UIView.draw(_:)` takes a
// CoreGraphics context too), so one renderer shape covers both.
//
//===----------------------------------------------------------------------===//

import Foundation

#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

#if canImport(AppKit) || canImport(UIKit)

// MARK: - Colour

/// Parse a `#RRGGBB` / `#RRGGBBAA` string into RGBA components.
///
/// Kept separate from any UI framework so the parsing can be tested
/// without a graphics context.
public struct RGBA: Equatable {
    public var r: Double
    public var g: Double
    public var b: Double
    public var a: Double

    /// Parse a hex colour. Returns `nil` for anything else -- hex only,
    /// matching the renderer's own restriction.
    public init?(hex: String, opacity: Double? = nil) {
        var t = hex.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("#") { t.removeFirst() }
        guard t.count == 6 || t.count == 8 else { return nil }
        guard let v = UInt64(t, radix: 16) else { return nil }

        if t.count == 8 {
            r = Double((v >> 24) & 0xFF) / 255
            g = Double((v >> 16) & 0xFF) / 255
            b = Double((v >> 8) & 0xFF) / 255
            a = opacity ?? Double(v & 0xFF) / 255
        } else {
            r = Double((v >> 16) & 0xFF) / 255
            g = Double((v >> 8) & 0xFF) / 255
            b = Double(v & 0xFF) / 255
            a = opacity ?? 1.0
        }
    }

    #if canImport(AppKit)
    /// The AppKit colour.
    public var nsColor: NSColor {
        NSColor(srgbRed: r, green: g, blue: b, alpha: a)
    }
    #endif
}

// MARK: - CoreGraphics drawing

/// Draw IR shapes into a CoreGraphics context.
///
/// The context's current transform is honoured, so a group's transform
/// is applied with `translateBy` / `scaleBy` on the context and its
/// children are drawn unchanged -- the same "one affine group, old
/// shapes untouched" property the chart depends on.
public func drawShapes(
    _ shapes: [SpecShape],
    in cg: CGContext
) {
    for shape in shapes {
        drawShape(shape, in: cg)
    }
}

private func drawShape(_ shape: SpecShape, in cg: CGContext) {
    switch shape {
    case .rect(_, let x, let y, let w, let h, let fill, let opacity):
        guard let c = RGBA(hex: fill, opacity: opacity) else { return }
        cg.saveGState()
        cg.setFillColor(c.nsColor.cgColor)
        cg.fill(CGRect(x: x, y: y, width: w, height: h))
        cg.restoreGState()

    case .path(_, let commands, let stroke):
        guard let c = RGBA(hex: stroke.color) else { return }
        cg.saveGState()
        cg.setStrokeColor(c.nsColor.cgColor)
        cg.setLineWidth(CGFloat(stroke.width))
        cg.setLineCap(.round)
        cg.beginPath()
        for command in commands {
            switch command {
            case .moveTo(let x, let y):
                cg.move(to: CGPoint(x: x, y: y))
            case .lineTo(let x, let y):
                cg.addLine(to: CGPoint(x: x, y: y))
            }
        }
        cg.strokePath()
        cg.restoreGState()

    case .line(_, let x1, let y1, let x2, let y2, let stroke):
        guard let c = RGBA(hex: stroke.color) else { return }
        cg.saveGState()
        cg.setStrokeColor(c.nsColor.cgColor)
        cg.setLineWidth(CGFloat(stroke.width))
        cg.beginPath()
        cg.move(to: CGPoint(x: x1, y: y1))
        cg.addLine(to: CGPoint(x: x2, y: y2))
        cg.strokePath()
        cg.restoreGState()

    case .text(_, let x, let y, let content, let fill, let size):
        guard let c = RGBA(hex: fill) else { return }
        cg.saveGState()
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: CGFloat(size)),
            .foregroundColor: c.nsColor,
        ]
        let attributed = NSAttributedString(string: content, attributes: attrs)
        // The IR's origin is top-left; CoreGraphics text drawing puts
        // the baseline at y, so shift up by the font's ascender to keep
        // the text's top edge at y.
        let ascent = NSFont.systemFont(ofSize: CGFloat(size)).ascender
        attributed.draw(
            at: NSPoint(x: x, y: y - CGFloat(ascent)))
        cg.restoreGState()

    case .group(_, let children, let transforms):
        cg.saveGState()
        for transform in transforms {
            switch transform {
            case .translate(let tx, let ty):
                cg.translateBy(x: CGFloat(tx), y: CGFloat(ty))
            case .scale(let sx, let sy):
                cg.scaleBy(x: CGFloat(sx), y: CGFloat(sy))
            }
        }
        drawShapes(children, in: cg)
        cg.restoreGState()

    case .interactive(_, let children, _):
        drawShapes(children, in: cg)
    }
}

#endif

// MARK: - Off-screen rendering (headless)

#if canImport(AppKit)

/// Render IR shapes into an offscreen bitmap, with no window and no
/// window server.
///
/// This is the AppKit replacement for the renderer's screenshot
/// facility: it is what makes pixel-level assertions possible in a
/// headless test.
public func renderOffscreen(
    shapes: [SpecShape],
    width: Double,
    height: Double
) -> NSBitmapImageRep? {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(width),
        pixelsHigh: Int(height),
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { return nil }

    guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    // Flip so the IR's top-left origin maps directly onto the bitmap's
    // top-left, matching the IR and the plushie renderer.
    ctx.cgContext.translateBy(x: 0, y: CGFloat(height))
    ctx.cgContext.scaleBy(x: 1, y: -1)
    drawShapes(shapes, in: ctx.cgContext)
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

/// Read a pixel as RGBA (0-255).
public func pixel(
    _ rep: NSBitmapImageRep, x: Int, y: Int
) -> (r: Int, g: Int, b: Int, a: Int)? {
    guard x >= 0, y >= 0, x < rep.pixelsWide, y < rep.pixelsHigh else {
        return nil
    }
    guard let c = rep.colorAt(x: x, y: y) else { return nil }
    let s = c.usingColorSpace(.sRGB) ?? c
    return (
        Int((s.redComponent * 255).rounded()),
        Int((s.greenComponent * 255).rounded()),
        Int((s.blueComponent * 255).rounded()),
        Int((s.alphaComponent * 255).rounded()))
}

#endif

// MARK: - Point conversion

/// Convert an AppKit point into the chart's framework-neutral point.
#if canImport(AppKit)
public func chartPoint(_ p: CGPoint) -> Point {
    Point(x: Double(p.x), y: Double(p.y))
}
#endif

// MARK: - Hit testing

/// An interactive element's hit region, in the IR's coordinate space.
///
/// Mirrors the renderer's own model: a rect inferred from the
/// children's bounds, plus the group's transform and clip.
public struct HitRegion: Equatable {
    public var id: String
    public var rect: Rect
    public var tooltip: String

    public init(id: String, rect: Rect, tooltip: String = "") {
        self.id = id
        self.rect = rect
        self.tooltip = tooltip
    }
}

/// Collect the interactive elements of a shape list, with their hit
/// regions.
///
/// The renderer does the same thing (`collect_interactive_elements` in
/// `plushie-widget-sdk/src/widget/canvas/interaction.rs`): walk the
/// groups, infer each one's bounds, and record its transform.
public func collectHitRegions(_ shapes: [SpecShape]) -> [HitRegion] {
    var out: [HitRegion] = []
    collectHitRegions(shapes, into: &out)
    return out
}

private func collectHitRegions(_ shapes: [SpecShape], into out: inout [HitRegion]) {
    for shape in shapes {
        switch shape {
        case .interactive(let id, let children, let tooltip):
            if let bounds = bounds(of: children) {
                out.append(HitRegion(id: id.raw, rect: bounds, tooltip: tooltip))
            }
            collectHitRegions(children, into: &out)
        case .group(_, let children, _):
            collectHitRegions(children, into: &out)
        default:
            break
        }
    }
}

/// The bounding box of a shape list.
public func bounds(of shapes: [SpecShape]) -> Rect? {
    var rects: [Rect] = []
    for shape in shapes {
        switch shape {
        case .rect(_, let x, let y, let w, let h, _, _):
            rects.append(Rect(x: x, y: y, width: w, height: h))
        case .line(_, let x1, let y1, let x2, let y2, _):
            rects.append(
                Rect(
                    x: min(x1, x2), y: min(y1, y2),
                    width: abs(x2 - x1), height: abs(y2 - y1)))
        case .path(_, let commands, _):
            let xs = commands.map { c -> Double in
                switch c {
                case .moveTo(let x, _): return x
                case .lineTo(let x, _): return x
                }
            }
            let ys = commands.map { c -> Double in
                switch c {
                case .moveTo(_, let y): return y
                case .lineTo(_, let y): return y
                }
            }
            if let minX = xs.min(), let maxX = xs.max(),
               let minY = ys.min(), let maxY = ys.max()
            {
                rects.append(
                    Rect(
                        x: minX, y: minY, width: maxX - minX, height: maxY - minY))
            }
        case .text(_, let x, let y, _, _, let size):
            rects.append(Rect(x: x, y: y, width: 0, height: size))
        case .group(_, let children, _), .interactive(_, let children, _):
            if let b = bounds(of: children) { rects.append(b) }
        }
    }
    guard let first = rects.first else { return nil }
    return rects.dropFirst().reduce(first) { union($0, $1) }
}

/// Find the topmost interactive element under a point.
///
/// Elements are tested in reverse order (last drawn = topmost), which
/// matches the renderer's own `find_hit_element`.
public func hitElement(
    at point: Point, in regions: [HitRegion]
) -> HitRegion? {
    regions.reversed().first { region in
        // The renderer uses a half-pixel tolerance so points exactly on
        // a boundary are not lost to rounding.
        let eps: CGFloat = 0.5
        return point.x >= region.rect.minX - eps
            && point.x <= region.rect.maxX + eps
            && point.y >= region.rect.minY - eps
            && point.y <= region.rect.maxY + eps
    }
}
