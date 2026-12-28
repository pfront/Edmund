import AppKit

// MARK: - QuickLookPage
//
// What the Quick Look extensions hand to Quick Look.
//
// - The preview: the same self-contained document HTML export builds (math,
//   images and diagrams inlined as data URIs, so Quick Look's renderer needs no
//   file access), in the `.quickLook` theme with a few adjustments for a preview
//   pane.
// - The thumbnail, which Finder's preview column and large icons show (the
//   column never displays a data-based preview live): the RTF export's page
//   through AppKit's HTML importer, drawn onto a white portrait page. No web
//   view, so it renders off-window. TextKit 1 is fine here: the TextKit 2 rule
//   is about the editor's storage (see `RichTextExport`), and the importer's
//   `NSTextTable` blocks only draw through `NSLayoutManager`.
@MainActor
public enum QuickLookPage {

    /// Read mode's padding (18px top, 24px sides, 48px bottom) is sized for a
    /// window; the system text preview insets about 7pt.
    /// Bullets: Read mode's 0.85em marker is tuned for Iowan; in the system font
    /// it sits 1px below the x-height middle at 13pt, and 1em puts it 1px above,
    /// as Iowan's does (measured from WebKit renders).
    static let css = """
        body { padding: 12px 14px; }
        ul > li::marker { font-size: 1em; }
        """

    public static func html(markdown: String, baseURL: URL?, dark: Bool) -> String {
        DocumentHTML.full(markdown: markdown, theme: .quickLook,
                          callouts: Callout.defaultStyles, dark: dark,
                          baseURL: baseURL, options: ReadRenderOptions(),
                          extraCSS: css)
    }

    /// The page a thumbnail draws, in points: US Letter's 8.5:11 ratio, but
    /// narrower than Letter's 612pt so 13pt text stays legible scaled down.
    public static let thumbnailPageSize = CGSize(width: 400, height: 400 * 11 / 8.5)
    static let thumbnailMargin: CGFloat = 28

    /// The start of `markdown` that a thumbnail renders. The page shows about
    /// 40 lines, but the page build and the HTML import cost the whole document
    /// (every equation, diagram and image inlined), about 0.7 s at 1 MB, once
    /// per file Finder asks about. Cut after roughly `limit` UTF-8 bytes, at a
    /// blank line outside a code fence so no block is split. Without such a
    /// line, cut at the line boundary nearest the limit.
    static func thumbnailSource(_ markdown: String, limit: Int = 6_000) -> String {
        guard markdown.utf8.count > limit else { return markdown }
        var inFence = false, bytes = 0
        var lastBlockEnd: String.Index?, lastLineEnd = markdown.startIndex
        var lineStart = markdown.startIndex
        while lineStart < markdown.endIndex, bytes <= limit {
            let lineEnd = markdown[lineStart...].firstIndex(of: "\n") ?? markdown.endIndex
            let line = markdown[lineStart..<lineEnd]
            let trimmed = line.drop { $0 == " " }
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") { inFence.toggle() }
            let next = lineEnd < markdown.endIndex ? markdown.index(after: lineEnd) : lineEnd
            bytes += line.utf8.count + 1
            if !inFence, line.allSatisfy(\.isWhitespace) { lastBlockEnd = next }
            lastLineEnd = next
            lineStart = next
        }
        return String(markdown[..<(lastBlockEnd ?? lastLineEnd)])
    }

    /// Puts back two things of the page's CSS that AppKit's HTML importer loses:
    /// the space above headings (`HTMLTheme`: 1.7em, collapsed with the space
    /// below what precedes it), and list markers in the body's look, which it
    /// gives the style of the item's first word: a bullet in a code box.
    /// Thumbnail only; exported rich text keeps what the importer made.
    static func restoringPageStyle(_ input: NSAttributedString) -> NSAttributedString {
        let text = NSMutableAttributedString(attributedString: input)
        let string = text.string as NSString
        // The body font: what most of the text outside code is set in.
        var lengths: [NSFont: Int] = [:]
        text.enumerateAttribute(.font, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            if let font = value as? NSFont, !font.isFixedPitch { lengths[font, default: 0] += range.length }
        }
        let body = lengths.max { $0.value < $1.value }?.key
        var spacingAbove: CGFloat?   // nil before the first paragraph
        var start = 0
        while start < string.length {
            let paragraph = string.paragraphRange(for: NSRange(location: start, length: 0))
            defer { start = paragraph.upperBound }
            guard let style = text.attribute(.paragraphStyle, at: start, effectiveRange: nil) as? NSParagraphStyle
            else { spacingAbove = 0; continue }
            if style.headerLevel > 0, let above = spacingAbove,
               let font = text.attribute(.font, at: start, effectiveRange: nil) as? NSFont {
                let spaced = style.mutableCopy() as! NSMutableParagraphStyle
                spaced.paragraphSpacingBefore = max(0, 1.7 * font.pointSize - above)
                text.addAttribute(.paragraphStyle, value: spaced, range: paragraph)
            }
            // "\t•\tfirst item": the marker is the text up to the second tab.
            if !style.textLists.isEmpty, let body, string.character(at: start) == 0x09 {
                let rest = NSRange(location: start + 1, length: paragraph.upperBound - start - 1)
                let tab = string.range(of: "\t", range: rest)
                if tab.location != NSNotFound {
                    let marker = NSRange(location: start, length: tab.upperBound - start)
                    text.addAttribute(.font, value: body, range: marker)
                    text.removeAttribute(.backgroundColor, range: marker)
                }
            }
            spacingAbove = style.paragraphSpacing
        }
        return text
    }

    /// The document's first page as a light, paper-like image of `pixelSize`
    /// (document thumbnails read as paper in both appearances). Nil when the
    /// page can't be imported, so Quick Look falls back to the generic icon.
    public static func thumbnail(markdown: String, baseURL: URL?, pixelSize: CGSize) -> CGImage? {
        let html = RichTextExport.html(markdown: thumbnailSource(markdown), theme: .quickLook,
                                       callouts: Callout.defaultStyles,
                                       baseURL: baseURL, options: ReadRenderOptions())
        let width = Int(pixelSize.width.rounded()), height = Int(pixelSize.height.rounded())
        guard width > 0, height > 0,
              let text = (try? RichTextExport.attributedString(fromHTML: html)).map(restoringPageStyle),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.setFillColor(.white)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        let page = thumbnailPageSize, margin = thumbnailMargin
        let scale = min(CGFloat(width) / page.width, CGFloat(height) / page.height)
        // AppKit text draws top-down: flip, then scale the virtual page to fit.
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: scale, y: -scale)

        let storage = NSTextStorage(attributedString: text)
        let layout = PageLayoutManager()
        let container = NSTextContainer(size: CGSize(width: page.width - 2 * margin,
                                                     height: page.height - 2 * margin))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        // Only what fits the page: a finite container stops layout there.
        let glyphs = layout.glyphRange(for: container)

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        let origin = CGPoint(x: margin, y: margin)
        layout.drawBackground(forGlyphRange: glyphs, at: origin)
        layout.drawGlyphs(forGlyphRange: glyphs, at: origin)
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }
}

/// Fills inline code's background behind its own text only. AppKit's fill runs
/// to the ends of the line when the code wraps, over a list item's indent too.
private final class PageLayoutManager: NSLayoutManager {
    private var origin = CGPoint.zero

    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        self.origin = origin
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
    }

    override func fillBackgroundRectArray(_ rectArray: UnsafePointer<NSRect>, count rectCount: Int,
                                          forCharacterRange charRange: NSRange, color: NSColor) {
        let glyphs = glyphRange(forCharacterRange: charRange, actualCharacterRange: nil)
        var rects: [NSRect] = []
        enumerateLineFragments(forGlyphRange: glyphs) { _, _, container, line, _ in
            let part = NSIntersectionRange(glyphs, line)
            guard part.length > 0 else { return }
            rects.append(self.boundingRect(forGlyphRange: part, in: container)
                .offsetBy(dx: self.origin.x, dy: self.origin.y))
        }
        super.fillBackgroundRectArray(rects, count: rects.count, forCharacterRange: charRange, color: color)
    }
}
