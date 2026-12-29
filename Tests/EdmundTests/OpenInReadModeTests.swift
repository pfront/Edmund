import Testing
import AppKit
@testable import edmd
@testable import EdmundCore

/// Settings ▸ General ▸ "Open documents in Read mode": which documents it
/// applies to, and that it is a choice made on opening, not on every switch
/// back to a file in a folder window.
@MainActor
@Suite("Open in Read mode")
struct OpenInReadModeTests {

    /// Holds the settings only while `body` runs, with no run-loop turn inside,
    /// so no other test opens a document under them.
    private func with<T>(readMode: Bool, sourceMode: Bool = false, _ body: () throws -> T) rethrows -> T {
        let saved = (AppSettings.openInReadMode, AppSettings.sourceMode)
        AppSettings.openInReadMode = readMode
        AppSettings.sourceMode = sourceMode
        defer { (AppSettings.openInReadMode, AppSettings.sourceMode) = saved }
        return try body()
    }

    private func makeFolder(_ files: [String: String]) throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("OpenInReadModeTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for (name, text) in files {
            try text.write(to: root.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        return root
    }

    private func open(_ text: String) throws -> Document {
        let url = try makeFolder(["a.md": text]).appendingPathComponent("a.md")
        let doc = try Document(contentsOf: url, ofType: "net.daringfireball.markdown")
        doc.makeWindowControllers()
        return doc
    }

    @Test("A file opens in the mode the setting names, with its text loaded")
    func opensFile() throws {
        for (readMode, expected) in [(true, EditorTextView.ViewMode.reading), (false, .edit)] {
            try with(readMode: readMode) {
                let doc = try open("# Title\n\nText\n")
                defer { doc.close() }
                #expect(doc.editor.viewMode == expected)
                #expect(doc.editor.rawSource == "# Title\n\nText\n")
            }
        }
    }

    /// The editor used to stay up until the page loaded, as on a switch from
    /// Edit, and showed for a moment in a window opening in Read mode.
    @Test("Opening in Read mode never shows the editor; switching to it does until the page loads")
    func editorIsNotShownFirst() async throws {
        func webView(_ doc: Document) -> ReadModeWebView? {
            func find(_ view: NSView?) -> ReadModeWebView? {
                view as? ReadModeWebView ?? view?.subviews.lazy.compactMap(find).first
            }
            return find(doc.windowControllers.first?.window?.contentView)
        }
        let doc = try with(readMode: true) { try open("# Title\n\nText\n") }
        defer { doc.close() }
        let scroll = try #require(doc.editor.enclosingScrollView)
        let page = try #require(webView(doc))
        #expect(scroll.isHidden && !page.isHidden && !page.hasFinishedLoad)
        for _ in 0..<400 where !page.hasFinishedLoad { try await Task.sleep(for: .milliseconds(25)) }
        #expect(page.hasFinishedLoad && scroll.isHidden && !page.isHidden)
        #expect(doc.windowControllers.first?.window?.firstResponder === page)

        let edited = try with(readMode: false) { try open("# Title\n") }
        defer { edited.close() }
        edited.toggleViewMode(nil)
        #expect(edited.editor.enclosingScrollView?.isHidden == false)
        #expect(webView(edited)?.isHidden == true)
    }

    @Test("New documents and empty files open for editing")
    func newAndEmpty() throws {
        try with(readMode: true) {
            let new = Document()
            new.makeWindowControllers()
            defer { new.close() }
            #expect(new.editor.viewMode == .edit)

            // The Services menu and the App Intent: content, but no file yet.
            let seeded = Document()
            seeded.pendingContent = "seeded"
            seeded.makeWindowControllers()
            defer { seeded.close() }
            #expect(seeded.editor.viewMode == .edit)

            let empty = try open("")
            defer { empty.close() }
            #expect(empty.editor.viewMode == .edit)
        }
    }

    @Test("With source mode on, a file opens in Read and toggles to Source")
    func sourceMode() throws {
        try with(readMode: true, sourceMode: true) {
            let doc = try open("# Title\n")
            defer { doc.close() }
            #expect(doc.editor.viewMode == .reading)
            doc.toggleViewMode(nil)
            #expect(doc.editor.viewMode == .source)
        }
    }

    @Test("Switching back to a file in a folder window keeps the mode it was left in",
          arguments: [false, true])
    func folderKeepsMode(sourceMode: Bool) throws {
        let url = try makeFolder(["a.md": "# A", "b.md": "# B"])
        try with(readMode: true, sourceMode: sourceMode) {
            let folder = try FolderDocument(contentsOf: url, ofType: FolderDocument.typeName)
            folder.makeWindowControllers()
            defer { folder.windowController.window?.close() }

            folder.open(url.appendingPathComponent("a.md"))
            let a = try #require(folder.current)
            #expect(a.editor.viewMode == .reading)
            a.toggleViewMode(nil)
            let editing: EditorTextView.ViewMode = sourceMode ? .source : .edit
            #expect(a.editor.viewMode == editing)

            folder.open(url.appendingPathComponent("b.md"))
            let b = try #require(folder.current)
            #expect(b.editor.viewMode == .reading)

            folder.open(url.appendingPathComponent("a.md"))
            #expect(folder.current === a)
            #expect(a.editor.viewMode == editing)
            folder.open(url.appendingPathComponent("b.md"))
            #expect(folder.current === b)
            #expect(b.editor.viewMode == .reading)
        }
    }
}
