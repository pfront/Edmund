import AppKit

// MARK: - Double-click on the title bar

/// On macOS 27 a double-click beside the title (zoom, or what System Settings
/// says) does nothing except near the title bar's edges. The title's container
/// stretches over all the empty space up to the toolbar's items, and its press
/// recognizer, there for the title, keeps the window's own double-click
/// recognizer from firing. Any AppKit window with a toolbar has this.
///
/// So that press recognizer is off for a click on the container itself and on
/// for one on the title in it. The view is AppKit's own, found by class name:
/// under any other name this does nothing.
@MainActor
enum TitlebarDoubleClick {

    private static let titleContainer = "NSToolbarPrimaryTitleContainerView"
    private static var monitor: Any?

    static func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            MainActor.assumeIsolated {
                if let window = event.window { prepare(window, forClickAt: event.locationInWindow) }
            }
            return event
        }
    }

    /// `point` is in window coordinates.
    static func prepare(_ window: NSWindow, forClickAt point: NSPoint) {
        guard point.y > window.contentLayoutRect.maxY,
              let hit = window.contentView?.superview?.hitTest(point) else { return }
        var view: NSView? = hit
        while let candidate = view, candidate.className != titleContainer { view = candidate.superview }
        for case let press as NSPressGestureRecognizer in view?.gestureRecognizers ?? []
        where press.buttonMask & 1 != 0 {
            press.isEnabled = view !== hit
        }
    }
}
