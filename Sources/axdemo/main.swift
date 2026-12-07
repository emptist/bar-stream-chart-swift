//===----------------------------------------------------------------------===//
//
// A real macOS app, for measuring the native accessibility tree.
//
// `axdemo serve` runs the app: a window with a chart, the chart's
// shapes vended as accessibility elements, and every click recorded to
// a file so an outside process can verify that the click really
// arrived.
//
// `axdemo probe <pid>` is the outside process: it queries the running
// app's accessibility tree through the AX API and can inject a
// system-level click.
//
// The point of the split is that a test process is **not** a GUI app:
// the AX server does not build a session for it, so its own tree comes
// back empty. A real bundle, launched by LaunchServices, does get one.
//
//===----------------------------------------------------------------------===//

import Foundation
import AppKit
import ApplicationServices
import BarStreamChart

// MARK: - Shared

/// Where the app records the clicks it receives.
let clickLog = "/tmp/axdemo-clicks.txt"

/// Build a small chart to draw.
func makeChart() -> (ChartView, Chart) {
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
    let view = ChartView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
    view.hitRegions = collectHitRegions(candleShapes(chart))
    return (view, chart)
}

// MARK: - AX reading

func axAttribute(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
    var value: CFTypeRef?
    let error = AXUIElementCopyAttributeValue(
        element, attribute as CFString, &value)
    return error == .success ? value : nil
}

func axChildren(_ element: AXUIElement) -> [AXUIElement] {
    guard let value = axAttribute(element, "AXChildren"),
          let array = value as? [AXUIElement]
    else { return [] }
    return array
}

func axWalk(_ element: AXUIElement) -> [AXUIElement] {
    var out: [AXUIElement] = [element]
    for child in axChildren(element) {
        out.append(contentsOf: axWalk(child))
    }
    return out
}

func axString(_ element: AXUIElement, _ attribute: String) -> String? {
    axAttribute(element, attribute) as? String
}

func axRect(_ element: AXUIElement) -> CGRect? {
    guard let value = axAttribute(element, "AXFrame") else { return nil }
    guard CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
    var rect = CGRect.zero
    guard AXValueGetValue(value as! AXValue, .cgRect, &rect) else { return nil }
    return rect
}

// MARK: - Modes

/// Run the app.
func serve() {
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)

    let (view, _) = makeChart()
    view.onSelect = { region in
        let line = "clicked \(region.id) tooltip=\(region.tooltip)\n"
        // Append. `FileHandle(forWritingAtPath:)` returns nil when the
        // file does not exist yet, so create it first.
        if !FileManager.default.fileExists(atPath: clickLog) {
            FileManager.default.createFile(
                atPath: clickLog, contents: Data(), attributes: nil)
        }
        if let handle = FileHandle(forWritingAtPath: clickLog) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            handle.closeFile()
        }
        print(line, terminator: "")
        fflush(stdout)
    }

    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
        styleMask: [.titled],
        backing: .buffered,
        defer: false)
    window.title = "axdemo"
    let container = NSView(
        frame: NSRect(x: 0, y: 0, width: 800, height: 600))
    container.addSubview(view)
    window.contentView = container
    window.center()
    window.orderFront(nil)
    window.makeKeyAndOrderFront(nil)
    app.activate(ignoringOtherApps: true)

    // Log **every** mouse event the app receives, so a failure can be
    // located: no log at all means the event never arrived; a log
    // without a "clicked" line means it arrived but missed the chart.
    NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
        let point = event.locationInWindow
        let onScreen = window.convertPoint(toScreen: point)
        print("MOUSEDOWN window=(\(point.x),\(point.y)) screen=(\(onScreen.x),\(onScreen.y))", terminator: "")
        fflush(stdout)
        return event
    }

    // Record the pid so the prober can find us, plus where the window
    // actually is on screen, so the prober's coordinates can be
    // checked against reality.
    try? "pid=\(getpid())\n".write(
        toFile: "/tmp/axdemo-pid.txt", atomically: true, encoding: .utf8)
    print("axdemo pid=\(getpid())", terminator: "")
    fflush(stdout)

    // Report the window's screen frame once it is on screen.
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
        let frame = window.frame
        print("windowFrame=\(frame)", terminator: "")
        fflush(stdout)
        try? "window=\(frame.origin.x),\(frame.origin.y),\(frame.size.width),\(frame.size.height)\n"
            .write(toFile: "/tmp/axdemo-window.txt", atomically: true, encoding: .utf8)
    }

    app.run()
}

/// Query a running app's tree and optionally click one of its elements.
func probe(pid: Int32, clickIdentifier: String?) {
    let trusted = AXIsProcessTrusted()
    print("trust=\(trusted) pid=\(pid)")

    let app = AXUIElementCreateApplication(pid)
    let all = axWalk(app)
    print("elements=\(all.count)")

    var byIdentifier: [String: AXUIElement] = [:]
    var buttons = 0
    var labelled = 0
    for element in all {
        let role = axString(element, "AXRole") ?? ""
        if role == "AXButton" { buttons += 1 }
        if let id = axString(element, "AXIdentifier") { byIdentifier[id] = element }
        if (axString(element, "AXLabel") ?? "").contains("H 105.00") {
            labelled += 1
        }
    }
    print("buttons=\(buttons) labelledOHLC=\(labelled)")
    print("identifiers=\(byIdentifier.keys.sorted().joined(separator: ","))")

    // Dump every attribute of the first candle, so a mismatch can be
    // seen rather than guessed at.
    if let first = byIdentifier["candle:0"] {
        for attribute in [
            "AXRole", "AXIdentifier", "AXLabel", "AXTitle", "AXValue",
            "AXDescription", "AXHelp", "AXFrame", "AXPosition", "AXSize",
            "AXParent", "AXChildren", "AXSelected", "AXEnabled", "AXFocused",
        ] {
            let value = axAttribute(first, attribute)
            var text = "nil"
            if let v = value {
                if CFGetTypeID(v) == AXValueGetTypeID() {
                    var rect = CGRect.zero
                    AXValueGetValue(v as! AXValue, .cgRect, &rect)
                    text = "rect(\(rect))"
                } else if let s = v as? String {
                    text = "\"\(s)\""
                } else if let n = v as? NSNumber {
                    text = "\(n)"
                } else {
                    text = "<\(type(of: v))>"
                }
            }
            print("  attr \(attribute) = \(text)")
        }
    }

    guard let identifier = clickIdentifier else { return }
    guard let target = byIdentifier[identifier] else {
        print("NOTFOUND \(identifier)")
        return
    }
    guard let frame = axRect(target) else {
        print("NOFRAME \(identifier)")
        return
    }

    // A synthetic click goes to whatever is under the cursor, so the
    // target app has to be frontmost. `NSRunningApplication.activate`
    // does that without needing the Accessibility API for the *other*
    // app -- unlike `System Events`, which this machine refuses.
    //
    // A background CLI process cannot activate another app, so the
    // prober activates **itself** first: only a foreground app can
    // bring another one forward.
    let me = NSRunningApplication(processIdentifier: getpid())
    _ = me?.activate(options: [.activateAllWindows])
    Thread.sleep(forTimeInterval: 0.3)

    if let running = NSRunningApplication(processIdentifier: pid) {
        let ok = running.activate(options: [.activateAllWindows])
        Thread.sleep(forTimeInterval: 0.5)
        print("activated=\(ok) frontmost=\(running.isActive) proberFrontmost=\(me?.isActive ?? false)")
    }

    let centre = CGPoint(x: frame.midX, y: frame.midY)
    print("clicking \(identifier) at \(centre) frame=\(frame)")
    for type in [CGEventType.leftMouseDown, .leftMouseUp] {
        guard let event = CGEvent(
            mouseEventSource: nil,
            mouseType: type,
            mouseCursorPosition: centre,
            mouseButton: .left)
        else { continue }
        event.post(tap: .cghidEventTap)
    }
    print("clicked \(identifier)")
}

// MARK: - Entry

let arguments = CommandLine.arguments
if arguments.count > 1 && arguments[1] == "serve" {
    serve()
} else if arguments.count > 2 && arguments[1] == "probe" {
    let pid = Int32(arguments[2]) ?? 0
    let click = arguments.count > 3 ? arguments[3] : nil
    probe(pid: pid, clickIdentifier: click)
} else {
    print("usage: axdemo serve | axdemo probe <pid> [click-identifier]")
}
