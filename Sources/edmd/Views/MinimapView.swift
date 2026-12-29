import AppKit
import EdmundCore

// MARK: - Minimap view

/// Draws the document small beside the text: a dash per word, with the visible
/// part framed. A click brings that line to the middle; dragging scrolls. A
/// document taller than the view scrolls in it, as the text scrolls.
final class MinimapView: NSView {

    static let width: CGFloat = 80
    static let rowHeight: CGFloat = 3
    private static let margin: CGFloat = 8
    private static let charWidth = (width - 2 * margin) / CGFloat(MinimapLayout.columns)

    private(set) var layout = MinimapLayout(blocks: [])
    private var text: NSString = ""
    /// The part of the document on screen, in rows.
    private(set) var visible: Range<Double> = 0..<0

    /// Asks for the row position to be scrolled to the middle of the text.
    var onScrollToMiddle: ((Double) -> Void)?
    /// Gets the scroll wheel, which should move the text.
    var scrollTarget: (() -> NSView?)?

    /// The text's own background, which the window's is not in dark mode.
    var backgroundColor = NSColor.textBackgroundColor {
        didSet { needsDisplay = true; placeFrame() }
    }

    private let frameLayer = CALayer()
    /// A press or drag under way: where it began, the row then in the middle,
    /// and the row to center if it ends as a click.
    private var drag: (y: CGFloat, middle: Double, rowsPerPoint: Double, clicked: Double?)?
    private var isDragging = false
    /// How far the pointer may slip in a click.
    private static let clickSlop: CGFloat = 3

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        frameLayer.zPosition = 1
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Minimap")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }
    // The window moves by its background; a drag here scrolls.
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func setDocument(_ layout: MinimapLayout, text: String) {
        self.layout = layout
        self.text = text as NSString
        needsDisplay = true
        placeFrame()
    }

    func setVisible(_ range: Range<Double>) {
        guard range != visible else { return }
        let before = scrolledRows
        visible = range
        if scrolledRows != before { needsDisplay = true }
        placeFrame()
    }

    // MARK: Geometry

    private var rowsThatFit: Double { bounds.height / Self.rowHeight }

    /// Rows scrolled off the top: none while the document fits, otherwise as
    /// far through as the text is.
    private var scrolledRows: Double {
        let total = Double(layout.rows.count), hidden = total - rowsThatFit
        guard hidden > 0 else { return 0 }
        let range = total - (visible.upperBound - visible.lowerBound)
        // Whole device pixels, or the dashes shimmer as they move.
        let rows = hidden * min(1, max(0, visible.lowerBound / max(1, range)))
        let pixels = Self.rowHeight * (window?.backingScaleFactor ?? 2)
        return (rows * pixels).rounded() / pixels
    }

    func position(atY y: CGFloat) -> Double { Double(y / Self.rowHeight) + scrolledRows }

    var visibleFrame: NSRect {
        let height = max(10, (visible.upperBound - visible.lowerBound) * Self.rowHeight)
        let y = (visible.lowerBound - scrolledRows) * Self.rowHeight
        return NSRect(x: 0, y: min(max(0, y), max(0, bounds.height - height)), width: bounds.width, height: height)
    }

    private func placeFrame() {
        if frameLayer.superlayer == nil { layer?.addSublayer(frameLayer) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        frameLayer.isHidden = layout.rows.isEmpty
        frameLayer.frame = visibleFrame
        // The outline is what shows it over the pale rows; a fill dark enough
        // to do that alone would hide them.
        frameLayer.backgroundColor = ink.withAlphaComponent(drag == nil ? 0.14 : 0.22).cgColor
        frameLayer.borderColor = ink.withAlphaComponent(drag == nil ? 0.55 : 0.8).cgColor
        frameLayer.borderWidth = 1
        frameLayer.cornerRadius = 2
        CATransaction.commit()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsDisplay = true
        placeFrame()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
        placeFrame()
    }

    // MARK: Drawing

    private var ink: NSColor {
        EditorTheme.bodyTextColorResolved(dark: effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
    }

    override func draw(_ dirtyRect: NSRect) {
        let ink = ink, scrolled = scrolledRows
        backgroundColor.setFill()
        bounds.fill()
        ink.withAlphaComponent(0.12).setFill()
        NSRect(x: 0, y: 0, width: 1, height: bounds.height).fill()

        let first = max(0, Int(scrolled))
        let last = min(layout.rows.count, Int((scrolled + rowsThatFit).rounded(.up)))
        guard first < last else { return }
        for index in first..<last {
            let row = layout.rows[index]
            let y = (Double(index) - scrolled) * Self.rowHeight
            draw(row, y: y, ink: ink)
        }
    }

    private func draw(_ row: MinimapLayout.Row, y: CGFloat, ink: NSColor) {
        var alpha = 0.42, scale: CGFloat = 1, height: CGFloat = 1.5
        var tint = ink, block: CGFloat = 0
        switch row.kind {
        case .blank: return
        case .text, .list: break
        case .heading(let level):
            (alpha, height) = (0.95, 2.25)
            scale = level == 1 ? 1.6 : level == 2 ? 1.35 : 1.15
        case .quote: alpha = 0.3
        case .dim: alpha = 0.18
        case .code: (alpha, block) = (0.38, 0.07)
        case .table: (alpha, block) = (0.38, 0.05)
        case .diagram: (tint, alpha, block) = (.controlAccentColor, 0.6, 0.14)
        }
        let area = NSRect(x: Self.margin - 3, y: y, width: bounds.width - 2 * Self.margin + 6, height: Self.rowHeight)
        if block > 0 {
            tint.withAlphaComponent(block).setFill()
            area.fill(using: .sourceOver)
        }
        if row.kind == .quote {
            ink.withAlphaComponent(0.3).setFill()
            NSRect(x: area.minX, y: y, width: 1, height: Self.rowHeight).fill(using: .sourceOver)
        }

        tint.withAlphaComponent(alpha).setFill()
        let columns = Int(CGFloat(MinimapLayout.columns) / scale)
        // The text can be a moment ahead of the rows while typing.
        let end = min(row.range.length, columns, text.length - row.range.location)
        var start = 0, column = 0
        while start < end {
            let isSpace = isBlank(row.range.location + start)
            var next = start + 1
            while next < end, isBlank(row.range.location + next) == isSpace { next += 1 }
            if !isSpace {
                NSRect(x: Self.margin + CGFloat(column) * Self.charWidth * scale, y: y + 0.5,
                       width: CGFloat(next - start) * Self.charWidth * scale, height: height)
                    .fill(using: .sourceOver)
            }
            column += next - start
            start = next
        }
    }

    private func isBlank(_ index: Int) -> Bool {
        let c = text.character(at: index)
        return c == 0x20 || c == 0x09 || c == 0xA0
    }

    // MARK: Mouse

    override func mouseDown(with event: NSEvent) {
        let y = convert(event.locationInWindow, from: nil).y
        let frame = visibleFrame
        let length = visible.upperBound - visible.lowerBound
        // Outside the frame the clicked line comes to the middle at once. In it
        // that waits for the mouse to go up, since a drag moves what is on
        // screen without jumping first.
        var middle = visible.lowerBound + length / 2
        var clicked: Double?
        // Dragging the frame from end to end covers the whole document.
        let total = Double(layout.rows.count)
        let rowsPerPoint = total > rowsThatFit
            ? (total - length) / Double(max(1, bounds.height - frame.height)) : Double(1 / Self.rowHeight)
        let position = min(position(atY: y), total)
        if frame.contains(NSPoint(x: 1, y: y)) {
            clicked = position
        } else {
            middle = position
            onScrollToMiddle?(middle)
        }
        drag = (y, middle, rowsPerPoint, clicked)
        isDragging = false
        placeFrame()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let drag else { return }
        let y = convert(event.locationInWindow, from: nil).y
        guard isDragging || abs(y - drag.y) >= Self.clickSlop else { return }
        isDragging = true
        onScrollToMiddle?(min(Double(layout.rows.count), max(0, drag.middle + Double(y - drag.y) * drag.rowsPerPoint)))
    }

    override func mouseUp(with event: NSEvent) {
        if !isDragging, let clicked = drag?.clicked { onScrollToMiddle?(clicked) }
        drag = nil
        placeFrame()
    }

    override func scrollWheel(with event: NSEvent) {
        scrollTarget?()?.scrollWheel(with: event)
    }
}
