//===----------------------------------------------------------------------===//
//
// Accessibility for the chart view.
//
// A chart is **custom-drawn**: one NSView paints N candles, and the
// accessibility system sees only that one view. To make the candles
// addressable — findable by identifier, label or role, and clickable
// by a UI test — the view must **vend** one accessibility element per
// interactive shape.
//
// This is Apple's documented pattern. From `NSAccessibilityElement.h`:
//
//   "An NSAccessibilityElement is used to convey information regarding
//    onscreen UI through the accessibility API for UI that may not
//    already have a single backing object. For example, if a single
//    NSView subclass draws 4 buttons, it would vend 4
//    NSAccessibilityElements as accessibilityChildren."
//
// So the rendered tree of a custom-drawn chart is reachable natively on
// Apple — the same tree XCUITest and AXUIElement query.
//
//===----------------------------------------------------------------------===//

import Foundation

#if canImport(AppKit)
import AppKit

/// One interactive shape, exposed to the accessibility system.
///
/// The element owns no drawing: it reports the shape's identity, its
/// label, and where it is on screen.
open class ChartAccessibilityElement: NSAccessibilityElement {
    /// The shape's stable id (`candle:42`).
    public let identifier: String
    /// The shape's label — for a candle, the OHLC tooltip.
    public let label: String
    /// The shape's role in the accessibility tree.
    public let role: NSAccessibility.Role
    /// The frame in the **view's** coordinates.
    public let frame: NSRect
    /// The view that owns the element.
    public weak var owner: NSView?

    public init(
        identifier: String,
        label: String,
        role: NSAccessibility.Role = .button,
        frame: NSRect,
        owner: NSView? = nil
    ) {
        self.identifier = identifier
        self.label = label
        self.role = role
        self.frame = frame
        self.owner = owner
    }

    // MARK: NSAccessibility

    open override func isAccessibilityElement() -> Bool { true }
    open override func accessibilityRole() -> NSAccessibility.Role? { role }
    open override func accessibilityLabel() -> String? { label }
    open override func accessibilityValue() -> Any? { nil }
    open override func accessibilityTitle() -> String? { label }
    open override func accessibilityHelp() -> String? { nil }
    open override func accessibilityIdentifier() -> String? { identifier }
    open override func accessibilityParent() -> Any? { owner }
    open override func accessibilityChildren() -> [Any]? { nil }
    open func accessibilityFocused() -> Bool { false }

    open override func accessibilityFrame() -> NSRect {
        guard let owner else { return frame }
        // The accessibility system places the element by this frame, so
        // it must be in **screen** coordinates -- not the view's, and
        // not the window's. Converting only to the window's base
        // coordinates puts every element at the wrong place on screen,
        /// and a click aimed by that frame lands on nothing.
        let inWindow = owner.convert(frame, to: nil)
        guard let window = owner.window else { return inWindow }
        return window.convertToScreen(inWindow)
    }

    open override func accessibilityTopLevelUIElement() -> Any? { owner }
}

// MARK: - View integration

public extension ChartView {
    /// The accessibility elements for the chart's interactive shapes.
    ///
    /// The view keeps ownership for as long as the UI is around, as
    /// Apple's documentation requires.
    func accessibilityElements(for regions: [HitRegion]) -> [ChartAccessibilityElement] {
        regions.map { region in
            ChartAccessibilityElement(
                identifier: region.id,
                label: region.tooltip,
                frame: NSRect(
                    x: region.rect.minX,
                    y: region.rect.minY,
                    width: region.rect.width,
                    height: region.rect.height),
                owner: self)
        }
    }
}

#endif
