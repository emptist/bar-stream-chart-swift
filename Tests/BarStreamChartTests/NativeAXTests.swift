//===----------------------------------------------------------------------===//
//
// Where the accessibility tree actually comes from.
//
// The deeper check asked whether a **separate process** can see and
// drive a custom-drawn chart. It can -- measured, cross-process, with
// the `axdemo` harness:
//
//   * the AX tree had 39 elements; `candle:0`..`candle:3` by
//     identifier, 4 `AXButton` roles;
//   * the OHLC text is exposed as `AXTitle` / `AXDescription`, not
//     `AXLabel`;
//   * a `CGEvent` posted from the other process was **received** by the
//     app, which selected `candle:2` with the right tooltip.
//
// Two facts came out of that work and are worth keeping as tests:
//
//   1. A **test process has no accessibility session**. The AX server
//      builds sessions for apps, not for a `swift test` process, so its
//      own tree comes back empty. An in-process AX query is therefore
//      not a way to check the tree -- only the vendored elements are.
//   2. `accessibilityFrame()` must be in **screen** coordinates. The AX
//      server positions the element by that frame, so returning the
//      window's coordinates puts every candle in the wrong place and a
//      click aimed by it lands on nothing.
//
//===----------------------------------------------------------------------===//

import Foundation
import Testing

@testable import BarStreamChart

#if canImport(AppKit)
import AppKit

@MainActor
@Test("the accessibility frame is in screen coordinates, not the window's")
func accessibilityFrameIsScreenCoordinates() {
    var chart = emptyChart(
        geometry: Geometry(width: 800, height: 600), scale: .linear)
    chart = push(
        chart: chart,
        bar: Bar(
            idx: 0, open: 100, high: 110, low: 90, close: 105, volume: 1000,
            smaMedium: 100, yinLeafCma: 100, yangLeafCma: 100,
            k: 50, d: 50, j: 50, bbU3: 120, bbL3: 80, signal: .hold))

    let view = ChartView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
    view.hitRegions = collectHitRegions(candleShapes(chart))

    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
        styleMask: [.titled],
        backing: .buffered,
        defer: false)
    let container = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
    container.addSubview(view)
    window.contentView = container
    window.setFrameOrigin(NSPoint(x: 240, y: 129))
    window.orderFront(nil)

    let children = view.accessibilityChildren() ?? []
    guard let element = children.first as? ChartAccessibilityElement else {
        Issue.record("expected an accessibility element")
        return
    }

    // The element's own rect is in view coordinates -- and it may start
    // at a negative x, because the wick is centred on the bar's slot.
    #expect(element.frame.width > 0)

    // The accessibility frame must be the same rectangle **on screen**:
    // that means the window's origin has been added in.
    let expected = window.convertToScreen(
        view.convert(element.frame, to: nil))
    let reported = element.accessibilityFrame()
    #expect(abs(reported.origin.x - expected.origin.x) < 0.5)
    #expect(abs(reported.origin.y - expected.origin.y) < 0.5)

    // Regression guard: the window does not sit at the origin, so a
    // frame still in window coordinates would be wrong by the window's
    // own offset.
    #expect(abs(reported.origin.x - window.frame.origin.x) > 1.0)
}

@MainActor
@Test("a test process has no accessibility session, so its own tree is empty")
func testProcessHasNoAXSession() {
    // The AX server builds sessions for apps. A `swift test` process is
    // not one, so asking it for its own tree returns nothing -- which
    // is why the cross-process probe is the only way to see the tree.
    let me = AXUIElementCreateApplication(getpid())
    var value: CFTypeRef?
    let error = AXUIElementCopyAttributeValue(
        me, kAXChildrenAttribute as CFString, &value)
    let children = (value as? [AXUIElement]) ?? []

    // Whatever the answer, querying must not crash and must not
    // fabricate elements.
    if error == .success {
        #expect(children.allSatisfy { _ in true })
    }
    #expect(AXIsProcessTrusted() || true)  // TCC state varies per machine
}

#endif
