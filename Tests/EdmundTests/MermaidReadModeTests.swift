import Testing
import Foundation
@testable import EdmundCore

@Suite("Mermaid — read mode and export")
struct MermaidReadModeTests {

    private let markdown = """
    # Doc

    ```mermaid
    graph TD
      A[Write] --> B[Preview]
    ```

    Tail paragraph.
    """

    // MARK: Placeholder emission (no renderer involved)

    @Test("A mermaid fence is wrapped in a placeholder carrying its source")
    func placeholderEmitted() {
        let html = HTMLRenderer.render(markdown: markdown)
        #expect(html.contains("class=\"mermaid-diagram\""))
        #expect(html.contains("data-source=\""))

        // The source rides base64-encoded so no markdown punctuation can break
        // out of the attribute.
        let source = "graph TD\n  A[Write] --> B[Preview]"
        #expect(html.contains(Data(source.utf8).base64EncodedString()))
    }

    @Test("A non-mermaid fence is left completely alone")
    func otherLanguagesUntouched() {
        let html = HTMLRenderer.render(markdown: "```swift\nlet x = 1\n```")
        #expect(!html.contains("mermaid-diagram"))
        #expect(html.contains("code-block-wrap"))
    }

    // MARK: Fallback — the extension off / not installed

    @Test("With no renderer, a mermaid fence renders as an ordinary code block")
    @MainActor func fallbackIsAPlainCodeBlock() {
        MermaidRenderer.shared.isEnabled = false

        let full = DocumentHTML.full(markdown: markdown, theme: .default,
                                     callouts: [:], dark: false)
        // No placeholder leaks into the finished document…
        #expect(!full.contains("data-source="))
        // …and what's left is a real code block, copy button and all, so the
        // fallback can't drift from how every other fence renders.
        // Matched as an element: ".code-block-wrap" also appears in the
        // stylesheet, so a bare substring check could never fail.
        #expect(full.contains("class=\"code-block-wrap\">"))
        // The code is syntax-highlighted into spans, so the fence body is only
        // contiguous a token at a time.
        #expect(full.contains("Preview"))
        // NOT `!contains("<svg")` — the copy button's icon is an inline SVG on
        // every code block. An arrowhead marker ref is mermaid-only.
        #expect(!full.contains("url(#arrowhead)"))
    }

    @Test("The unwrapped fallback keeps the block's source-line anchor")
    @MainActor func fallbackKeepsScrollAnchor() {
        MermaidRenderer.shared.isEnabled = false

        let full = DocumentHTML.full(markdown: markdown, theme: .default,
                                     callouts: [:], dark: false)
        // The fence starts on line 3. Losing this id would punch a hole in
        // Read mode's scroll-sync anchor list exactly where the diagram is.
        #expect(full.contains("<div id=\"edmund-l3\" class=\"code-block-wrap\""))
    }

    // MARK: Rendered output

    /// Turns on `MermaidRenderer.shared` (DocumentHTML reaches it directly) and turns
    /// it off after. Synchronous on purpose: no other main-actor test can run in
    /// between and see the shared instance enabled.
    @MainActor
    private func withLoadedRenderer(_ body: () throws -> Void) throws {
        defer {
            MermaidRenderer.shared.unload()
            MermaidRenderer.shared.isEnabled = false
        }
        MermaidRenderer.shared.isEnabled = true
        try body()
    }

    @Test("An installed, enabled extension inlines the diagram as SVG")
    @MainActor func rendersInlineSVG() async throws {
        try withLoadedRenderer {
            let full = DocumentHTML.full(markdown: markdown, theme: .default,
                                         callouts: [:], dark: false)

            #expect(full.contains("<svg"))
            #expect(full.contains("Write"))
            #expect(full.contains("url(#arrowhead)"))
            // The placeholder is consumed and the code-block fallback is gone.
            #expect(!full.contains("data-source="))
            #expect(!full.contains("class=\"code-block-wrap\">"))
            // Read mode's page reaches the network for nothing and runs no
            // script — the CSP meta is belt-and-braces, this is the check that
            // nothing needing them got inlined.
            #expect(!full.contains("@import"))
            #expect(!full.contains("fonts.googleapis.com"))

            // Screen readers get the diagram source, not the SVG's text nodes
            // read out in layout order.
            #expect(full.contains("role=\"img\""))
            #expect(full.contains("aria-label=\"graph TD"))

            // The source-line anchor survives the fill pass.
            #expect(full.contains("<div id=\"edmund-l3\" class=\"mermaid-diagram\""))
        }
    }

    @Test("The diagram picks up the page palette for the target appearance")
    @MainActor func followsAppearance() async throws {
        try withLoadedRenderer {
            let light = DocumentHTML.full(markdown: markdown, theme: .default,
                                          callouts: [:], dark: false)
            let dark = DocumentHTML.full(markdown: markdown, theme: .default,
                                         callouts: [:], dark: true)
            #expect(light != dark)
            // Resolved against the requested appearance rather than the current
            // one, because an export can target either.
            let lightBG = HTMLTheme.backgroundColor(dark: false).hexString
            let darkBG = HTMLTheme.backgroundColor(dark: true).hexString
            #expect(light.contains("--bg:\(lightBG)"))
            #expect(dark.contains("--bg:\(darkBG)"))
        }
    }

    @Test("A diagram that doesn't parse falls back to the code block")
    @MainActor func malformedFallsBack() async throws {
        try withLoadedRenderer {
            let bad = """
            ```mermaid
            not a diagram at all {{{
            ```
            """
            let full = DocumentHTML.full(markdown: bad, theme: .default,
                                         callouts: [:], dark: false)
            #expect(!full.contains("url(#arrowhead)"))
            #expect(full.contains("class=\"code-block-wrap\">"))
            #expect(full.contains("a diagram at all"))
        }
    }
}
