import AppKit
import Testing
@testable import edmd

@MainActor
@Suite("Title bar double-click")
struct TitlebarDoubleClickTests {

    /// macOS 27 only: the title's press recognizer swallowed double-clicks on
    /// all the empty space beside it. Elsewhere there may be no such view.
    @Test("The title's press recognizer is off beside the title and on over it", arguments: [false, true])
    func pressRecognizerIsOffBesideTheTitle(inFolderWindow: Bool) throws {
        let folderURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("TitlebarDoubleClickTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folderURL) }
        let doc: NSDocument = inFolderWindow
            ? try FolderDocument(contentsOf: folderURL, ofType: FolderDocument.typeName) : Document()
        doc.makeWindowControllers()
        let window = try #require(doc.windowControllers.first?.window)
        defer { window.close() }
        window.setContentSize(NSSize(width: 800, height: 500))
        window.layoutIfNeeded()
        let frameView = try #require(window.contentView?.superview)

        func find(_ view: NSView) -> NSView? {
            view.className == "NSToolbarPrimaryTitleContainerView"
                ? view : view.subviews.lazy.compactMap(find).first
        }
        guard let container = find(frameView) else { return }
        let presses = container.gestureRecognizers.compactMap { $0 as? NSPressGestureRecognizer }
            .filter { $0.buttonMask & 1 != 0 }
        guard !presses.isEmpty else { return }

        let area = container.convert(container.bounds, to: nil)
        let beside = NSPoint(x: area.maxX - 20, y: area.midY)
        let title = NSPoint(x: area.minX + 20, y: area.midY)
        #expect(frameView.hitTest(beside) === container)
        #expect(frameView.hitTest(title) !== container)

        TitlebarDoubleClick.prepare(window, forClickAt: beside)
        #expect(presses.allSatisfy { !$0.isEnabled })
        TitlebarDoubleClick.prepare(window, forClickAt: title)
        #expect(presses.allSatisfy { $0.isEnabled })
    }
}
