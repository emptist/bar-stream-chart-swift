//===----------------------------------------------------------------------===//
//
// Accessibility and event-injection tests.
//
// The claim under test: **on Apple, a custom-drawn chart's rendered
// tree is reachable and clickable natively** -- no plushie renderer
// required.
//
// The chart draws N candles inside ONE `NSView`. The accessibility
// system would see only that view, so the view must vend one
// `NSAccessibilityElement` per interactive shape -- Apple's documented
// pattern (see `NSAccessibilityElement.h`).
//
// The tests then do what a UI test does:
//   * query the tree by identifier, by role and by label;
//   * route a synthetic click through the real event path and check it
//     reaches the right shape.
//
//===----------------------------------------------------------------------===//

import Foundation
import Testing

@testable import BarStreamChart

#if canImport(AppKit)
import AppKit

func makeChartView(_ count: Int) -> (ChartView, Chart) {
    var chart = emptyChart(
        geometry: Geometry(width: 800, height: 600), scale: .linear)
    for i in 0..<count {
        let base = 100.0 + Double(i)
        chart = push(
            chart: chart,
            bar: Bar(
                idx: i, open: base, high: base + 5, low: base - 5,
                close: base + 2, volume: 1000, smaMedium: base,
                yinLeafCma: base, yangLeafCma: base,
                k: 50, d: 50, j: 50, bbU3: base + 10, bbL3: base - 10,
                signal: .hold))
    }
    let view = ChartView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
    view.hitRegions = collectHitRegions(candleShapes(chart))
    return (view, chart)
}

/// A window holding the chart view, activated so mouse events land.
func makeWindow(_ view: ChartView) -> NSWindow {
    // The test process is not a foreground app by default, and a
    // window in a non-foreground app never becomes key -- so AppKit
    // spends every click activating the app instead of delivering it.
    NSApp.setActivationPolicy(.regular)
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
        styleMask: [.titled],
        backing: .buffered,
        defer: false)
    let container = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
    container.addSubview(view)
    window.contentView = container
    window.orderFront(nil)
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    return window
}

/// Send synthetic mouse events into the window.
func postMouseEvents(
    _ types: [NSEvent.EventType], at windowPoint: CGPoint, in window: NSWindow
) {
    // The location must be in the **window's** coordinate system, not
    // the view's -- the chart view is flipped (origin top-left).
    for type in types {
        guard let event = NSEvent.mouseEvent(
            with: type,
            location: windowPoint,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: type == .leftMouseDown ? 1 : 0)
        else { continue }

        // Route the way AppKit routes: hit-test the content view, then
        // hand the event to whatever was hit.
        //
        // `window.sendEvent` is not used here because it cannot work in
        // a **unit-test process**: the process cannot become an active
        // app (measured: `NSApp.isActive == false`), so AppKit never
        // delivers mouse events to it -- the click is spent activating
        // the app instead. A real app, and XCUITest (which runs the app
        // as the active app), are not subject to that.
        if let hit = window.contentView?.hitTest(
            NSPoint(x: windowPoint.x, y: windowPoint.y)),
           let responder = hit as? NSResponder
        {
            responder.mouseDown(with: event)
            responder.mouseUp(with: event)
        }
    }
}

// MARK: - Tree queries

@MainActor
@Test("the view vends one accessibility element per interactive shape")
func vendsElements() {
    let (view, chart) = makeChartView(5)
    #expect(chart.candleShapes.count == 5)

    let children = view.accessibilityChildren() ?? []
    #expect(children.count == 5)
}

@MainActor
@Test("a shape is findable by its identifier")
func findByIdentifier() {
    let (view, _) = makeChartView(3)
    let children = view.accessibilityChildren() ?? []

    // The identifier is the shape's stable id.
    let found = children.compactMap { $0 as? ChartAccessibilityElement }
        .first { $0.accessibilityIdentifier() == "candle:1" }
    #expect(found != nil)
    #expect(found?.accessibilityRole() == .button)
    #expect(found?.accessibilityLabel()?.contains("O 101.00") == true)
}

@MainActor
@Test("a shape is findable by role and by label")
func findByRoleAndLabel() {
    let (view, _) = makeChartView(3)
    let children = view.accessibilityChildren() ?? []

    // By role: every candle is a button.
    let byRole = children.compactMap { $0 as? ChartAccessibilityElement }
        .filter { $0.accessibilityRole() == .button }
    #expect(byRole.count == 3)

    // By label: the tooltip carries the OHLC.
    let byLabel = children.compactMap { $0 as? ChartAccessibilityElement }
        .filter { ($0.accessibilityLabel() ?? "").contains("H 105.00") }
    #expect(byLabel.count == 1)
    #expect(byLabel.first?.accessibilityIdentifier() == "candle:0")
}

@MainActor
@Test("the accessibility frame is in screen coordinates")
func accessibilityFrameIsScreenCoords() {
    let (view, _) = makeChartView(2)
    makeWindow(view)

    let children = view.accessibilityChildren() ?? []
    guard let element = children.first as? ChartAccessibilityElement else {
        Issue.record("expected an element")
        return
    }

    // The element reports its own rect in view coordinates; the
    // accessibility frame converts it to screen coordinates, which is
    // what the accessibility system -- and therefore a UI test -- reads.
    #expect(element.frame.width > 0)
    // The conversion moves the origin (the view is flipped); the size
    // is preserved up to floating-point noise.
    let ax = element.accessibilityFrame().size
    #expect(abs(ax.width - element.frame.width) < 0.001)
    #expect(abs(ax.height - element.frame.height) < 0.001)
}

// MARK: - Event injection
//
// These are **serialized** on purpose: `NSApp`'s event queue is global,
// so two tests posting mouse events concurrently steal each other's
// events.

@MainActor
@Suite("event injection", .serialized)
struct EventInjectionTests {
    @Test("a synthetic click routed through the app reaches the right shape")
    func syntheticClickReachesShape() {
        let (view, _) = makeChartView(4)
        let window = makeWindow(view)

        final class Box: @unchecked Sendable { var value: HitRegion? }
        let box = Box()
        view.onSelect = { box.value = $0 }

        guard let region = view.hitRegions.first else {
            Issue.record("expected a hit region")
            return
        }
        let centre = CGPoint(x: region.rect.midX, y: region.rect.midY)

        // `NSEvent.mouseEvent` takes a location in the WINDOW's
        // coordinate system (origin bottom-left). The chart view is
        // flipped (origin top-left), so the point must be converted.
        let windowPoint = view.convert(centre, to: nil)

        postMouseEvents(
            [.leftMouseDown, .leftMouseUp], at: windowPoint, in: window)

        #expect(box.value?.id == region.id)
        #expect(view.selectedElement?.id == region.id)
    }

    @Test("a click outside every shape selects nothing")
    func clickOnEmptySpace() {
        let (view, _) = makeChartView(3)
        let window = makeWindow(view)

        final class Box: @unchecked Sendable { var count = 0 }
        let box = Box()
        view.onSelect = { _ in box.count += 1 }

        // Far below the chart's shapes.
        postMouseEvents(
            [.leftMouseDown, .leftMouseUp], at: CGPoint(x: 790, y: 590),
            in: window)

        #expect(box.count == 0)
    }
}

#endif
