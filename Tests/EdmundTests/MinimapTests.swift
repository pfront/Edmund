import AppKit
import Testing
@testable import EdmundCore
@testable import edmd

/// The minimap: the document as rows, and those rows following and moving the
/// text in both modes.
@MainActor
@Suite("Minimap")
struct MinimapTests {

    private func layout(_ text: String) -> MinimapLayout { MinimapLayout(blocks: BlockParser.parse(text)) }

    @Test("Rows cover every line; prose wraps, code doesn't")
    func rows() {
        let long = String(repeating: "word ", count: 40)   // 200 characters
        let text = "# Title\n\n\(long)\n\n```swift\nlet a = 1 // \(long)\n```\n\n```mermaid\na --> b\n```\n\n- item"
        let layout = layout(text)
        let lines = text.components(separatedBy: "\n")
        #expect(Set(layout.rows.map(\.line)) == Set(1...lines.count))
        #expect(layout.rows.map(\.line) == layout.rows.map(\.line).sorted())
        #expect(layout.rows.filter { $0.line == 3 }.count == 3)
        #expect(layout.rows.filter { $0.line == 6 }.count == 1)
        func kind(_ line: Int) -> MinimapLayout.Kind? { layout.rows.first { $0.line == line }?.kind }
        #expect(kind(1) == .heading(1) && kind(2) == .blank && kind(3) == .text)
        #expect(kind(6) == .code && kind(10) == .diagram && kind(13) == .list)
        for row in layout.rows where row.kind != .blank {
            let line = lines[row.line - 1]
            #expect(line.contains((text as NSString).substring(with: row.range)))
        }
    }

    @Test("Offsets and positions convert both ways, clamped to the document")
    func positions() {
        let text = "# One\n\n" + String(repeating: "abcd ", count: 50) + "\n\nlast"
        let layout = layout(text)
        for offset in [0, 3, 7, 90, 200, (text as NSString).length - 2] {
            #expect(layout.offset(at: layout.position(ofOffset: Double(offset)) + 0.001) == offset)
        }
        #expect(layout.position(ofOffset: 1e9) == Double(layout.rows.count))
        #expect(layout.offset(at: -5) == 0)
        #expect(layout.rowSpan(ofLines: 1, 1) == 0..<1)
        #expect(layout.rowSpan(ofLines: 3, 3) == 2..<6)
        #expect(self.layout("").offset(at: 3) == 0)
        #expect(MinimapLayout(blocks: []).position(ofOffset: 3) == 0)
    }

    @Test("The page's report is four finite numbers or nothing")
    func report() {
        #expect(ReadModeWebView.parseViewport([3.0, 0.5, 9.0, 1.0])?.bottom == ReadPosition(line: 9, fraction: 1))
        #expect(ReadModeWebView.parseViewport([3.0, .nan, 9.0, 1.0]) == nil)
        #expect(ReadModeWebView.parseViewport([3.5, 0, 9.0, 1.0]) == nil)
        #expect(ReadModeWebView.parseViewport("3,0,9,1") == nil)
    }

    private static let text = "# Title\n\n" + (1...300).map { "Paragraph \($0) of the text." }.joined(separator: "\n\n")

    /// The settings hold only while the window is made, as in OpenInReadModeTests.
    private func open(readMode: Bool, minimap: Bool) throws -> Document {
        let saved = (AppSettings.openInReadMode, AppSettings.showMinimap)
        defer { (AppSettings.openInReadMode, AppSettings.showMinimap) = saved }
        (AppSettings.openInReadMode, AppSettings.showMinimap) = (readMode, minimap)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Minimap-\(UUID().uuidString).md")
        try Self.text.write(to: url, atomically: true, encoding: .utf8)
        let doc = try Document(contentsOf: url, ofType: "net.daringfireball.markdown")
        doc.makeWindowControllers()
        let window = try #require(doc.windowControllers.first?.window)
        window.setContentSize(NSSize(width: 800, height: 600))
        window.layoutIfNeeded()
        return doc
    }

    private func find<T: NSView>(_ type: T.Type, in doc: Document) -> T? {
        func search(_ view: NSView?) -> T? { view as? T ?? view?.subviews.lazy.compactMap(search).first }
        return search(doc.windowControllers.first?.window?.contentView)
    }

    private func wait(until done: () -> Bool) async throws {
        for _ in 0..<400 where !done() { try await Task.sleep(for: .milliseconds(25)) }
        #expect(done())
    }

    @Test("It shows until it is turned off")
    func shownByDefault() {
        let defaults = UserDefaults.standard, key = AppSettings.Key.showMinimap
        let saved = defaults.object(forKey: key)
        defer { defaults.set(saved, forKey: key) }
        defaults.removeObject(forKey: key)
        #expect(AppSettings.showMinimap)
        AppSettings.showMinimap = false
        #expect(!AppSettings.showMinimap)
    }

    @Test("Showing it narrows the text by its width; hiding it gives that back")
    func toggling() throws {
        let doc = try open(readMode: false, minimap: false)
        defer { doc.close() }
        NSDocumentController.shared.addDocument(doc)
        defer { NSDocumentController.shared.removeDocument(doc) }
        let window = try #require(doc.windowControllers.first?.window)
        let map = try #require(find(MinimapView.self, in: doc))
        let scroll = try #require(doc.editor.enclosingScrollView)
        let width = scroll.frame.width
        let saved = AppSettings.showMinimap
        defer { AppSettings.showMinimap = saved }
        AppSettings.showMinimap = false
        let item = NSMenuItem(title: "", action: #selector(Document.toggleMinimapShown(_:)), keyEquivalent: "")

        #expect(map.isHidden)
        doc.toggleMinimapShown(nil)
        window.layoutIfNeeded()
        _ = doc.validateMenuItem(item)
        #expect(!map.isHidden && item.title == "Hide Minimap")
        #expect(scroll.frame.width == width - MinimapView.width)
        #expect(map.frame.minX == scroll.frame.maxX)
        #expect(!map.layout.rows.isEmpty)

        doc.toggleMinimapShown(nil)
        window.layoutIfNeeded()
        _ = doc.validateMenuItem(item)
        #expect(map.isHidden && item.title == "Show Minimap")
        #expect(scroll.frame.width == width)
    }

    @Test("A click brings its line to the middle of the text, and the frame follows", arguments: [false, true])
    func click(readMode: Bool) async throws {
        let doc = try open(readMode: readMode, minimap: true)
        defer { doc.close() }
        let window = try #require(doc.windowControllers.first?.window)
        let map = try #require(find(MinimapView.self, in: doc))
        if readMode {
            let page = try #require(find(ReadModeWebView.self, in: doc))
            try await wait { page.hasFinishedLoad }
        }
        try await wait { map.visible.upperBound > 0 }
        #expect(map.visible.lowerBound < 2)

        func event(_ type: NSEvent.EventType, y: CGFloat) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(
                with: type, location: map.convert(NSPoint(x: 40, y: y), to: nil), modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        let clicked = map.position(atY: 400)
        try map.mouseDown(with: event(.leftMouseDown, y: 400))
        try map.mouseUp(with: event(.leftMouseUp, y: 400))
        try await wait { map.visible.contains(clicked) }
        let middle = (map.visible.lowerBound + map.visible.upperBound) / 2
        #expect(abs(middle - clicked) < 3, "middle \(middle), clicked \(clicked)")

        // So does a click in the frame, on a line already on screen, even if
        // the pointer slips a little.
        let shown = map.visibleFrame.maxY - 7
        let onScreen = map.position(atY: shown)
        #expect(onScreen - middle > 5 && map.visible.contains(onScreen))
        try map.mouseDown(with: event(.leftMouseDown, y: shown))
        try map.mouseDragged(with: event(.leftMouseDragged, y: shown + 1))
        try map.mouseUp(with: event(.leftMouseUp, y: shown + 1))
        try await wait { abs((map.visible.lowerBound + map.visible.upperBound) / 2 - onScreen) < 3 }

        // Dragging the frame past the end reaches the end of the document.
        let y = map.visibleFrame.midY
        try map.mouseDown(with: event(.leftMouseDown, y: y))
        try map.mouseDragged(with: event(.leftMouseDragged, y: y + 2_000))
        try map.mouseUp(with: event(.leftMouseUp, y: y + 2_000))
        try await wait { map.visible.upperBound > Double(map.layout.rows.count) - 2 }
    }
}
