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
        didSet {
            rebuildAccessibilityElements()
            needsDisplay = true
        }
    }

    /// The element under the pointer, updated by the tracking areas.
    public private(set) var hoveredElement: HitRegion?

    /// The element the user clicked. Set by `mouseDown`.
    public private(set) var selectedElement: HitRegion?

    /// Called when the user clicks an element.
    public var onSelect: ((HitRegion) -> Void)?

    /// The accessibility elements vended for the interactive shapes.
    ///
    /// The view owns them for as long as the UI is around, as Apple's
    /// `NSAccessibilityElement.h` requires.
    private var accessibilityElements: [ChartAccessibilityElement] = []

    private func rebuildAccessibilityElements() {
        accessibilityElements = self.accessibilityElements(for: hitRegions)
    }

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
        hitElement(at: point, in: hitRegions)
    }

    /// Handle a click: hit-test and report the element.
    ///
    /// This is the real event path — a synthetic `NSEvent` routed
    /// through `NSApplication.sendEvent` reaches this method exactly
    /// as a user click would, including the window's hit testing.
    open override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let hit = element(at: point) {
            selectedElement = hit
            hoveredElement = hit
            onSelect?(hit)
            needsDisplay = true
        } else {
            super.mouseDown(with: event)
        }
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

    // MARK: - Accessibility

    /// The accessibility children: one element per interactive shape.
    ///
    /// This is what makes a **custom-drawn** chart addressable: the
    /// accessibility system sees one `NSView`, and this is how the
    /// individual candles are published into the tree that XCUITest
    /// and AXUIElement query.
    open override func accessibilityChildren() -> [Any]? {
        accessibilityElements
    }

    /// The chart view itself is a container, not a single element.
    open override func isAccessibilityElement() -> Bool { false }
}

#endif
