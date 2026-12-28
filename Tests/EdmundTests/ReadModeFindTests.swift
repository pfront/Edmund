import Testing
import AppKit
import WebKit
@testable import edmd
@testable import EdmundCore

/// ⌘F in Read mode: what text the page offers to Find, how matches are shown,
/// and the same bar following the user between Read and Edit.
@MainActor
@Suite("Find in Read mode", .serialized)
struct ReadModeFindTests {

    private func settle(until done: () -> Bool) async throws {
        for _ in 0..<400 where !done() { try await Task.sleep(for: .milliseconds(25)) }
        #expect(done())
    }

    private func page(_ markdown: String) async throws -> ReadModeWebView {
        let web = ReadModeWebView()
        web.frame = NSRect(x: 0, y: 0, width: 500, height: 300)
        var loaded = false
        web.onLoadFinished = { loaded = true }
        web.render(markdown: markdown, theme: .default, callouts: Callout.defaultStyles)
        try await settle { loaded }
        return web
    }

    private func text(_ web: ReadModeWebView) async throws -> ReadFindText {
        try #require(await withCheckedContinuation { reply in web.loadFindText { reply.resume(returning: $0) } })
    }

    /// In Find's own content world: WebKit shows another world a stale copy of
    /// the highlight registry.
    private func evaluate(_ web: WKWebView, _ js: String) async throws -> Any? {
        try await web.callAsyncJavaScript("return " + js, arguments: [:], in: nil,
                                          contentWorld: ReadModeWebView.findWorld)
    }

    private func number(_ web: WKWebView, _ js: String) async throws -> Double {
        try #require(try await evaluate(web, js) as? NSNumber).doubleValue
    }

    @Test("Matches span inline formatting but not blocks, and skip what isn't shown")
    func pageText() async throws {
        let web = try await page("""
        # Big **cat**alog

        one `two` three
        next line

        | left | right |
        |---|---|
        | aa | bb |

        ```swift
        let a = 1
        \tlet b = 2
        ```

        > [!note]- Folded
        > hidden text
        """)
        let found = try await text(web).text
        for needle in ["Big catalog", "one two three next line", "hidden text", "let a = 1", "\tlet b = 2"] {
            #expect(FindEngine.matches(of: needle, in: found).count == 1, "\(needle)")
        }
        for apart in ["catalog one", "line left", "left right", "aa bb", "leftright", "<svg"] {
            #expect(FindEngine.matches(of: apart, in: found).isEmpty, "\(apart)")
        }
    }

    @Test("A match is highlighted, scrolled to and unfolded; the text is not interpreted")
    func showing() async throws {
        let filler = (1...60).map { "Paragraph \($0)." }.joined(separator: "\n\n")
        let web = try await page("needle\n\n\(filler)\n\n> [!note]- Folded\n> a nee**dle** here")
        let found = try await text(web)
        #expect(found.viewportOffset == 0)
        let matches = FindEngine.matches(of: "needle", in: found.text)
        #expect(matches.count == 2)

        web.showFindMatches(matches, current: 0, reveal: true)
        #expect(try await number(web, "document.scrollingElement.scrollTop") == 0)
        web.showFindMatches(matches, current: 1, reveal: true)
        // Queued behind the script above, so it reads its result.
        #expect(try await number(web, "document.scrollingElement.scrollTop") > 0)
        #expect(try await number(web, "document.querySelector('details').open ? 1 : 0") == 1)
        if #available(macOS 14.2, *) {
            #expect(try await number(web, "CSS.highlights.get('edmund-find').size") == 1)
            #expect(try await number(web, "CSS.highlights.get('edmund-find-current').size") == 1)
            let current = try await evaluate(
                web, "String([...CSS.highlights.get('edmund-find-current')][0])") as? String
            #expect(current == "needle")
        }
        // Scrolled down, a new search starts from what is on screen.
        #expect(try await text(web).viewportOffset > 0)

        web.clearFindMatches()
        if #available(macOS 14.2, *) {
            #expect(try await number(web, "CSS.highlights.get('edmund-find').size") == 0)
            #expect(try await number(web, "CSS.highlights.get('edmund-find-current').size") == 0)
        }
    }

    /// Their text has no box of its own, which read as "above the viewport" and
    /// started the search past them, at the last match.
    @Test("At the top of a page a search starts at its first match, whatever follows")
    func startsAtTheTop() async throws {
        let on = MermaidRenderer.shared.isEnabled
        MermaidRenderer.shared.isEnabled = true
        defer { MermaidRenderer.shared.isEnabled = on }
        let diagram = "```mermaid\nflowchart LR\n  A[one] --> B[two]\n```"
        for tail in [diagram, "> [!note]- Folded\n> a\n>\n> b\n>\n> c\n>\n> d"] {
            #expect(try await text(page("first\n\n\(tail)")).viewportOffset == 0)
        }
    }

    /// WebKit doesn't repaint for a highlight replaced in the registry, so the
    /// letters of an earlier search stayed marked after it found nothing.
    /// Pixels can't show it here: a snapshot repaints everything.
    @Test("Every search on a page refills the same highlights")
    func highlightsAreReused() async throws {
        guard #available(macOS 14.2, *) else { return }
        let web = try await page("dd\n\nd\n\nd")
        let found = try await text(web).text
        web.showFindMatches(FindEngine.matches(of: "d", in: found), current: 0, reveal: true)
        _ = try await evaluate(web, "globalThis.seen = [...CSS.highlights.values()], null")
        // Opening the bar again indexes the page again.
        _ = try await text(web)
        for needle in ["dd", "ddd", ""] {
            let matches = FindEngine.matches(of: needle, in: found)
            web.showFindMatches(matches, current: matches.isEmpty ? nil : 0, reveal: true)
            #expect(try await number(web, "CSS.highlights.get('edmund-find-current').size") == Double(matches.count))
            #expect(try await number(web, "CSS.highlights.get('edmund-find').size") == 0)
            #expect(try await number(web, "[...CSS.highlights.values()].filter(h => seen.includes(h)).length") == 2)
        }
    }

    @Test("A match in a diagram's label gets a box behind it, gone with the search")
    func diagram() async throws {
        let on = MermaidRenderer.shared.isEnabled
        MermaidRenderer.shared.isEnabled = true
        defer { MermaidRenderer.shared.isEnabled = on }
        let web = try await page("```mermaid\nflowchart LR\n  A[needle one] --> B[two]\n```")
        let matches = FindEngine.matches(of: "needle", in: try await text(web).text)
        #expect(matches.count == 1)
        web.showFindMatches(matches, current: 0, reveal: true)
        #expect(try await number(web, "document.querySelectorAll('svg .edmund-find-box').length") == 1)
        // As wide as the word, not the whole label.
        let share = try await number(web, """
        (() => { const b = document.querySelector('.edmund-find-box').getBoundingClientRect(),
          l = document.querySelector('.edmund-find-box').nextElementSibling.getBoundingClientRect();
          return b.width / l.width; })()
        """)
        #expect(share > 0.4 && share < 0.8)
        web.clearFindMatches()
        #expect(try await number(web, "document.querySelectorAll('.edmund-find-box').length") == 0)
    }

    private func find<T: NSView>(_ type: T.Type, in view: NSView?) -> T? {
        if let hit = view as? T { return hit }
        return view?.subviews.lazy.compactMap { self.find(type, in: $0) }.first
    }

    @Test("The Find commands reach the page, step through it, and follow a switch to Edit")
    func document() async throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("read-find-\(UUID().uuidString).md")
        try "cat **ca**t\n\n[dog](https://cat.example)\n".write(to: url, atomically: true, encoding: .utf8)
        let doc = try Document(contentsOf: url, ofType: "net.daringfireball.markdown")
        doc.makeWindowControllers()
        defer { doc.close() }
        let window = try #require(doc.windowControllers.first?.window)
        let bar = try #require(find(FindBarView.self, in: window.contentView))
        doc.toggleViewMode(nil)
        try await settle { (window.firstResponder as? ReadModeWebView)?.isHidden == false }
        let web = try #require(window.firstResponder as? ReadModeWebView)

        // The web view doesn't answer the Find commands, so the menu sends them
        // to the document, the way it sends Show Editor.
        #expect(!web.responds(to: #selector(Document.showFindBar(_:))))
        func item(_ action: Selector) -> NSMenuItem { NSMenuItem(title: "", action: action, keyEquivalent: "") }
        #expect(doc.validateMenuItem(item(#selector(Document.showFindBar(_:)))))
        #expect(!doc.responds(to: #selector(EditorTextView.showFindReplaceBar(_:))))

        doc.showFindBar(nil)
        #expect(!bar.isHidden && !bar.allowsReplace && bar.hasFocusInside)
        #expect(!bar.validateMenuItem(item(#selector(FindBarView.showFindReplaceBar(_:)))))
        window.layoutIfNeeded()
        // The page starts below the bar instead of under it.
        #expect(web.frame.maxY <= bar.frame.minY + 0.5)

        bar.searchField.stringValue = "cat"
        bar.onSearchChanged?()
        // Two on the page; the link's address is not text there.
        try await settle { bar.searchField.matchInfo?.total == 2 }
        #expect(bar.searchField.matchInfo?.current == 0)
        doc.findNext(nil)
        #expect(bar.searchField.matchInfo?.current == 1)
        doc.findNext(nil)
        #expect(bar.searchField.matchInfo?.current == 0)
        doc.findPrevious(nil)
        #expect(bar.searchField.matchInfo?.current == 1)

        // Edit searches the source: `ca**t` is split there, the address is text.
        doc.toggleViewMode(nil)
        try await settle { web.isHidden }
        #expect(bar.allowsReplace && !bar.isHidden)
        #expect(bar.searchField.matchInfo?.total == 2)
        #expect(bar.hasFocusInside)
        #expect(!doc.validateMenuItem(item(#selector(Document.showFindBar(_:)))))

        bar.onDone?()
        #expect(bar.isHidden)
        #expect(window.firstResponder === doc.editor)
    }
}

private extension FindBarView {
    var hasFocusInside: Bool { (window?.firstResponder as? NSView)?.isDescendant(of: self) == true }
}
