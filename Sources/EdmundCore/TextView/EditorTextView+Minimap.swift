import AppKit

// MARK: - Minimap

extension EditorTextView {

    public var minimapLayout: MinimapLayout { MinimapLayout(blocks: blocks) }

    /// The character offsets at the top and bottom of the visible text,
    /// fractional: a point halfway down a wrapped paragraph is halfway through
    /// its characters. Lays nothing out, so it is cheap while scrolling.
    public var visibleOffsets: ClosedRange<Double>? {
        guard let clip = enclosingScrollView?.contentView, let tlm = textLayoutManager else { return nil }
        func offset(atY y: CGFloat) -> Double {
            let y = y - textContainerOrigin.y
            guard y > 0 else { return 0 }
            guard let fragment = tlm.textLayoutFragment(for: CGPoint(x: 0, y: y)) else {
                return Double(textStorage?.length ?? 0)
            }
            let frame = fragment.layoutFragmentFrame, range = fragment.rangeInElement
            let start = tlm.offset(from: tlm.documentRange.location, to: range.location)
            let length = tlm.offset(from: range.location, to: range.endLocation)
            let into = min(1, max(0, (y - frame.minY) / max(1, frame.height)))
            return Double(start) + Double(into) * Double(length)
        }
        let top = offset(atY: clip.bounds.minY + viewportTopInset)
        return top...max(top, offset(atY: clip.bounds.maxY))
    }

    /// Scrolls so the line holding `offset` is in the middle of the visible
    /// text, or as near as the top of the document allows.
    public func scrollCharacterToMiddle(_ offset: Int) {
        scrollCharacterToTop(offset, below: visibleContentHeight / 2)
    }
}
