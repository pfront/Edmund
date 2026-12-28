import Testing
import AppKit
@testable import EdmundCore

@Suite("QuickLookPage")
struct QuickLookPageTests {

    private func bgLine(_ html: String) -> Substring? {
        html.split(separator: "\n").first { $0.contains("--bg:") }
    }

    @Test("The page uses the 13pt Quick Look theme, tight margins and 1em bullets")
    @MainActor func quickLookStyle() {
        let html = QuickLookPage.html(markdown: "- item", baseURL: nil, dark: false)
        #expect(html.contains("--body-size: 13px"))
        #expect(html.contains("body { padding: 12px 14px; }"))
        #expect(html.contains("ul > li::marker { font-size: 1em; }"))
        #expect(html.contains("<li>"))
    }

    /// What `PreviewProvider` turns on; the thumbnail extension ships without
    /// the library and keeps the fence.
    @Test("The page draws a diagram as inline SVG, in both appearances")
    @MainActor func mermaidDiagram() {
        MermaidRenderer.shared.isEnabled = true
        defer {
            MermaidRenderer.shared.unload()
            MermaidRenderer.shared.isEnabled = false
        }
        let md = "```mermaid\nflowchart LR\n  A[Start] --> B[End]\n```\n"
        for dark in [false, true] {
            let html = QuickLookPage.html(markdown: md, baseURL: nil, dark: dark)
            #expect(html.contains("class=\"mermaid-diagram\" role=\"img\""))
            #expect(html.contains("<svg"))
            #expect(!html.contains("data-source="))
        }
    }

    /// Fraction of `rect`'s pixels darker than mid-gray.
    private func inkFraction(_ image: CGImage, in rect: CGRect) -> Double {
        let rep = NSBitmapImageRep(cgImage: image)
        var dark = 0, total = 0
        for y in Int(rect.minY)..<Int(rect.maxY) {
            for x in Int(rect.minX)..<Int(rect.maxX) {
                total += 1
                if let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                   (c.redComponent + c.greenComponent + c.blueComponent) / 3 < 0.5 { dark += 1 }
            }
        }
        return Double(dark) / Double(max(total, 1))
    }

    @Test("The thumbnail is a white page with the text drawn from the top left")
    @MainActor func thumbnailPage() throws {
        let size = CGSize(width: 400, height: 518)
        let image = try #require(QuickLookPage.thumbnail(
            markdown: "# Heading\n\nSome **bold** body text that runs on for a while.",
            baseURL: nil, pixelSize: size))
        #expect(image.width == 400 && image.height == 518)
        // The heading sits just inside the 28pt margin (bitmap rows run top-down).
        #expect(inkFraction(image, in: CGRect(x: 28, y: 28, width: 150, height: 30)) > 0.02)
        #expect(inkFraction(image, in: CGRect(x: 0, y: 0, width: 400, height: 20)) == 0)
        #expect(inkFraction(image, in: CGRect(x: 300, y: 400, width: 100, height: 118)) == 0)
    }

    @Test("Tables and math still produce a thumbnail")
    @MainActor func thumbnailRichContent() {
        let md = "| a | b |\n| - | - |\n| 1 | 2 |\n\n$$x^2 + y^2$$\n"
        #expect(QuickLookPage.thumbnail(markdown: md, baseURL: nil,
                                        pixelSize: CGSize(width: 200, height: 259)) != nil)
    }

    // The importer drops the space above headings, and drew a bullet in the
    // code box of the item's first word.
    @Test("The thumbnail keeps the space above headings and plain list markers")
    @MainActor func thumbnailPageStyle() throws {
        let md = "# One\n\nBody text, long enough to be most of it.\n\n## Two\n\n- `code` first\n- plain\n\n1. **bold**\n"
        let html = RichTextExport.html(markdown: md, theme: .quickLook, callouts: Callout.defaultStyles,
                                       baseURL: nil, options: ReadRenderOptions())
        let text = QuickLookPage.restoringPageStyle(try RichTextExport.attributedString(fromHTML: html))
        let string = text.string as NSString
        func attribute<T>(_ key: NSAttributedString.Key, _ needle: String, _: T.Type) -> T? {
            text.attribute(key, at: string.range(of: needle).location, effectiveRange: nil) as? T
        }
        let first = try #require(attribute(.paragraphStyle, "One", NSParagraphStyle.self))
        let second = try #require(attribute(.paragraphStyle, "Two", NSParagraphStyle.self))
        #expect(first.paragraphSpacingBefore == 0)
        #expect(second.paragraphSpacingBefore > 5)

        let body = try #require(attribute(.font, "Body", NSFont.self))
        for marker in ["\t\u{2022}\tcode", "\t1.\tbold"] {
            try #require(string.range(of: marker).location != NSNotFound)
            #expect(attribute(.font, marker, NSFont.self) == body)
            #expect(attribute(.backgroundColor, marker, NSColor.self) == nil)
        }
        #expect(attribute(.font, "code first", NSFont.self) != body)
    }

    @Test("A short document renders whole in the thumbnail")
    @MainActor func thumbnailSourceShort() {
        let md = "# Title\n\nShort body.\n"
        #expect(QuickLookPage.thumbnailSource(md) == md)
    }

    @Test("A long document is cut at a blank line near the limit, never inside a code fence")
    @MainActor func thumbnailSourceCut() {
        let para = String(repeating: "word ", count: 40) + "\n\n"            // 202 bytes
        let fence = "```\n" + String(repeating: "code line\n\n", count: 30) + "```\n\n"
        let md = String(repeating: para, count: 20) + fence + String(repeating: para, count: 40)
        // The limit falls inside the fence (bytes 4040–4378), whose blank lines
        // are not cut points, so the cut is the blank line before the fence.
        let cut = QuickLookPage.thumbnailSource(md, limit: 4_300)
        #expect(md.hasPrefix(cut))
        #expect(cut.utf8.count == 4_040)
        #expect(cut.hasSuffix("\n\n"))
        #expect(!cut.contains("```"))
    }

    @Test("Light and dark pages paint different backgrounds")
    @MainActor func appearance() {
        let light = QuickLookPage.html(markdown: "text", baseURL: nil, dark: false)
        let dark = QuickLookPage.html(markdown: "text", baseURL: nil, dark: true)
        #expect(bgLine(light) != nil)
        #expect(bgLine(light) != bgLine(dark))
    }
}
