import Testing
import AppKit
@testable import edmd
@testable import EdmundCore

// A document window has `.fullSizeContentView` so its inspector runs up
// behind the toolbar. The editor and the inspector's tabs must still start
// below it — measured against `contentLayoutRect`, because the safe area
// misses the toolbar inside a split item on macOS 14 (CI's runner).
@MainActor @Suite struct DocumentWindowLayoutTests {

    @Test("The editor and the inspector tabs sit below the toolbar; the inspector runs full height")
    func belowToolbar() throws {
        let doc = Document()
        doc.makeWindowControllers()
        let window = try #require(doc.windowControllers.first?.window)
        defer { window.close() }
        doc.inspectorItem.isCollapsed = false
        window.layoutIfNeeded()
        let content = try #require(window.contentView)
        let below = window.contentLayoutRect.maxY
        #expect(below < content.bounds.height - 1, "no toolbar inset to test against")

        let scroll = try #require(doc.editor.enclosingScrollView)
        #expect(abs(scroll.convert(scroll.bounds, to: nil).maxY - below) < 1)

        let inspector = doc.inspector.view
        #expect(abs(inspector.convert(inspector.bounds, to: nil).maxY - content.bounds.height) < 1)
        let tabs = try #require(inspector.subviews.first { $0 is NSStackView })
        // Within the strip under the toolbar, not merely somewhere below it:
        // on macOS 14 a stale inset once put things a toolbar height lower.
        let tabsTop = tabs.convert(tabs.bounds, to: nil).maxY
        #expect(tabsTop <= below + 0.5 && tabsTop >= below - FormatBarView.barHeight,
                "tabsTop=\(tabsTop) toolbarBottom=\(below)")
    }

    /// Settings ▸ General ▸ Inspector position, applied to a window already open.
    @Test("The inspector changes sides in an open window, staying open and as wide")
    func inspectorSide() throws {
        let saved = UserDefaults.standard.object(forKey: AppSettings.Key.inspectorSide)
        defer { UserDefaults.standard.set(saved, forKey: AppSettings.Key.inspectorSide) }
        AppSettings.inspectorSide = .right
        let doc = Document()
        doc.makeWindowControllers()
        let window = try #require(doc.windowControllers.first?.window)
        defer { window.close() }
        window.setContentSize(NSSize(width: 900, height: 600))
        doc.inspectorItem.isCollapsed = false
        window.layoutIfNeeded()
        let split = try #require(window.contentViewController as? NSSplitViewController)
        func frame(_ view: NSView) -> NSRect { view.convert(view.bounds, to: nil) }
        let width = doc.inspector.view.frame.width
        #expect(frame(doc.inspector.view).minX > frame(doc.editor).minX)

        AppSettings.inspectorSide = .left
        doc.applyInspectorSide()
        window.layoutIfNeeded()
        #expect(split.splitViewItems.first === doc.inspectorItem)
        #expect(!doc.inspectorItem.isCollapsed)
        #expect(abs(doc.inspector.view.frame.width - width) < 1)
        #expect(frame(doc.inspector.view).minX < frame(doc.editor).minX)
        #expect(window.toolbar?.identifier == Document.documentToolbarID + Document.leftInspectorSuffix)
        // Its toggle still finds it.
        #expect(window.firstResponder?.tryToPerform(#selector(NSSplitViewController.toggleInspector(_:)),
                                                    with: nil) == true)

        AppSettings.inspectorSide = .right
        doc.applyInspectorSide()
        #expect(split.splitViewItems.last === doc.inspectorItem)
        #expect(window.toolbar?.identifier == Document.documentToolbarID)
    }

    /// The titlebar line is the format bar's top border. Each split item
    /// draws its own in a full-size window, and `.automatic` leaves it off
    /// until content scrolls under the toolbar, which the editor never does.
    @Test("The editor and inspector items draw the titlebar line")
    func titlebarLine() throws {
        let doc = Document()
        doc.makeWindowControllers()
        let window = try #require(doc.windowControllers.first?.window)
        defer { window.close() }
        let split = try #require(window.contentViewController as? NSSplitViewController)
        #expect(split.splitViewItems.map(\.titlebarSeparatorStyle) == [.line, .line])
    }
}
