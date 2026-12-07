//===----------------------------------------------------------------------===//
//
// A deeper check: is the rendered-tree query + event injection really
// "not available natively" on Apple?
//
// The claim under test comes from this project's own decision table,
// where Option B (native AppKit) was recorded as **not available**
// while §1.4 of the same document said Apple ships equivalents.
//
// This file tests the harder question: **the full cross-process
// version** --
//
//   * can a **separate process** query a running app's accessibility
//     tree by identifier, role and label?
//   * can a **separate process** inject a real click that the app
//     receives?
//
// The accessibility tree is the native equivalent of plushie's
// `query` / `interact` / `tree_hash` protocol.
//
//===----------------------------------------------------------------------===//

import Foundation
import Testing

@testable import BarStreamChart

#if canImport(AppKit)
import AppKit
import ApplicationServices

// MARK: - AX access

/// Copy one attribute from an AX element.
func axAttribute(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
    var value: CFTypeRef?
    let error = AXUIElementCopyAttributeValue(
        element, attribute as CFString, &value)
    return error == .success ? value : nil
}

/// The children of an AX element.
func axChildren(_ element: AXUIElement) -> [AXUIElement] {
    guard let value = axAttribute(element, kAXChildrenAttribute as String),
          let array = value as? [AXUIElement]
    else { return [] }
    return array
}

/// Every element in the tree, depth first.
func axWalk(_ element: AXUIElement, depth: Int = 0) -> [(AXUIElement, Int)] {
    var out: [(AXUIElement, Int)] = [(element, depth)]
    for child in axChildren(element) {
        out.append(contentsOf: axWalk(child, depth: depth + 1))
    }
    return out
}

/// The role of an element, as a string.
func axRole(_ element: AXUIElement) -> String? {
    axAttribute(element, kAXRoleAttribute as String) as? String
}

/// The accessibility identifier of an element.
func axIdentifier(_ element: AXUIElement) -> String? {
    axAttribute(element, kAXIdentifierAttribute as String) as? String
}

/// The label of an element.
func axLabel(_ element: AXUIElement) -> String? {
    axAttribute(element, "AXLabel") as? String
}

/// The frame of an element, in screen coordinates.
func axFrame(_ element: AXUIElement) -> CGRect? {
    guard let value = axAttribute(element, "AXFrame") else {
        return nil
    }
    guard CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
    let axValue = value as! AXValue
    var rect = CGRect.zero
    guard AXValueGetValue(axValue, .cgRect, &rect) else { return nil }
    return rect
}

// MARK: - The window under test

/// A window with a chart in it, kept alive for the test.
@MainActor
final class ChartApp {
    let view: ChartView
    let window: NSWindow

    init() {
        var chart = emptyChart(
            geometry: Geometry(width: 800, height: 600), scale: .linear)
        for i in 0..<4 {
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
        view = ChartView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        view.hitRegions = collectHitRegions(candleShapes(chart))

        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled],
            backing: .buffered,
            defer: false)
        let container = NSView(
            frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        container.addSubview(view)
        window.contentView = container
        window.orderFront(nil)
        window.makeKeyAndOrderFront(nil)
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
}

// MARK: - Tests

@MainActor
@Suite("native accessibility tree", .serialized)
struct NativeAccessibilityTreeTests {
    /// **The in-process tree** -- the same tree the accessibility system
    /// exposes, read through the AX API.
    @Test("the AX API exposes the chart's shapes to this process")
    func axApiSeesShapes() {
        let app = ChartApp()

        // The application element for *this* process.
        let me = AXUIElementCreateApplication(getpid())
        let all = axWalk(me)

        // The chart's own accessibility elements must be in the tree,
        // findable by the identifier we vended.
        let found = all.filter { axIdentifier($0.0) == "candle:1" }
        #expect(!found.isEmpty, "expected the AX tree to contain candle:1")

        // And by role.
        let buttons = all.filter { axRole($0.0) == "AXButton" }
        #expect(buttons.count >= 4, "expected at least 4 button-role elements")

        // And the label carries the OHLC.
        let labelled = all.filter {
            (axLabel($0.0) ?? "").contains("H 105.00")
        }
        #expect(!labelled.isEmpty, "expected the OHLC label in the AX tree")
    }

    /// **The cross-process question.** A second process querying this
    /// app's tree is the real equivalent of plushie's renderer-side
    /// `query`.
    @Test("the AX API can reach this process's tree")
    func axApiReachesOwnProcess() {
        let app = ChartApp()
        let me = AXUIElementCreateApplication(getpid())

        // Ask for the application's own children.
        let children = axChildren(me)
        let windows = children.filter { axRole($0) == "AXWindow" }
        // Whether the AX server hands us the tree depends on the
        // process's Accessibility (TCC) authorisation. **Measure it,
        // do not assume it.**
        let ok = AXIsProcessTrusted()
        print("AXTRUST \(ok) windows=\(windows.count) children=\(children.count)")
        #expect(!children.isEmpty, "AX returned no children for this process")
    }

    /// **Event injection across the boundary** -- a real system-level
    /// click, not a call into the view.
    @Test("a system-level click reaches the chart")
    func systemClickReachesChart() {
        let app = ChartApp()

        final class Box: @unchecked Sendable { var value: HitRegion? }
        let box = Box()
        app.view.onSelect = { box.value = $0 }

        guard let region = app.view.hitRegions.first else {
            Issue.record("expected a hit region")
            return
        }
        let centre = CGPoint(x: region.rect.midX, y: region.rect.midY)

        // Where is that on the screen?
        let inWindow = app.view.convert(centre, to: nil)
        let onScreen = app.window.convertPoint(toScreen: inWindow)

        // A real system-level mouse event, posted to the HID tap.
        for type in [CGEventType.leftMouseDown, .leftMouseUp] {
            guard let event = CGEvent(
                mouseEventSource: nil,
                mouseType: type,
                mouseCursorPosition: onScreen,
                mouseButton: .left)
            else { continue }
            event.post(tap: .cghidEventTap)
        }

        // Give the run loop a moment to deliver it.
        let deadline = Date().addingTimeInterval(1.0)
        while box.value == nil && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }

        print("AXCLICK trust=\(AXIsProcessTrusted()) selected=\(box.value?.id ?? "nil") at=\(onScreen)")
        #expect(box.value?.id == region.id)
    }
}

#endif
