//===----------------------------------------------------------------------===//
//
// An AppKit view that draws the chart.
//
// This is the Mac-native host for the chart: an `NSView` whose
// `draw(_:)` renders the six layers through CoreGraphics.
//
// Two properties it inherits from the IR for free:
//
//   * **Cheap zoom.** The per-bar shapes are never rewritten; only the
//     transform on each layer's group changes.
//   * **Framework neutrality.** The same `SpecShape` list also renders
//     through SwiftUI's `Canvas`, and the same shape list is what a
//     non-Apple backend (the plushie renderer) consumes over the wire.
//
//===----------------------------------------------------------------------===//

import Foundation

#if canImport(AppKit)
import AppKit

/// A chart view.
///
/// The view owns no chart state: the caller pushes bars into a `Chart`
/// and hands the view the layers to draw. That keeps the "one bar in,
/// that bar's shapes out" discipline on the caller's side.
open class ChartView: NSView {
    /// The layers to draw. Set this and the view redraws.
    public var chartShapes: ChartShapes? {
        didSet { needsDisplay = true }
    }

    /// The interactive elements, for hit testing and tooltips.
    public var hitRegions: [HitRegion] = [] {
        didSet { needsDisplay = true }
    }

    /// The element under the pointer, updated by the tracking areas.
    public private(set) var hoveredElement: HitRegion?

    /// The IR's origin is top-left; AppKit's default is bottom-left.
    /// Flipping the view means the IR coordinates map straight onto the
    /// drawing surface with no per-shape conversion.
    public override var isFlipped: Bool { true }

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.contentsScale = NSScreen.main?.backingScaleFactor ?? 1.0
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    // MARK: - Drawing

    open override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else {
            return
        }
        guard let shapes = chartShapes else { return }

        // The axes and the crosshair are not transformed.
        drawShapes(shapes.axes, in: context)
        drawShapes(shapes.crosshair, in: context)

        // The data layers carry their own transform group.
        drawShapes(shapes.candles, in: context)
        drawShapes(shapes.overlays, in: context)
        drawShapes(shapes.volume, in: context)
        drawShapes(shapes.kdj, in: context)
    }

    // MARK: - Hit testing

    /// The element under a point in the view's coordinates.
    open func element(at point: CGPoint) -> HitRegion? {
        hitElement(at: chartPoint(point), in: hitRegions)
    }

    open override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        hoveredElement = element(at: point)
        needsDisplay = true
    }

    open override func mouseExited(with event: NSEvent) {
        hoveredElement = nil
        needsDisplay = true
    }

    /// Install the tracking areas needed for hover.
    open override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas {
            removeTrackingArea(area)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow,
                      .inVisibleRect],
            owner: self,
            userInfo: nil)
        addTrackingArea(area)
    }
}

#endif
