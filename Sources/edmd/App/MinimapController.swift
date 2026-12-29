import AppKit
import EdmundCore

// MARK: - Minimap

/// Keeps a document's minimap in step with the text on screen, the editor's or
/// the page's, and scrolls whichever that is. Does nothing while hidden.
@MainActor
final class MinimapController {

    let view = MinimapView(frame: .zero)
    /// Where the text ends and the minimap begins; the editor's scroll view
    /// and the page are held to it.
    let textArea = NSLayoutGuide()

    private unowned let editor: EditorTextView
    private weak var page: ReadModeWebView?
    private var textAreaTrailing: NSLayoutConstraint!
    private var top: NSLayoutConstraint!
    private var updateScheduled = false
    private var backgroundObservation: NSKeyValueObservation?
    /// The rows of the page's top-level blocks, by first source line. Parsing
    /// them out is slow in a long document, so once per text.
    private var blockRows: [(line: Int, rows: Range<Double>)]?

    var isShown: Bool { !view.isHidden }

    init(editor: EditorTextView, container: NSView) {
        self.editor = editor
        container.addLayoutGuide(textArea)
        textAreaTrailing = textArea.trailingAnchor.constraint(equalTo: container.trailingAnchor)
        view.isHidden = true
        view.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(view)
        top = view.topAnchor.constraint(equalTo: container.topAnchor)
        NSLayoutConstraint.activate([
            textArea.leadingAnchor.constraint(equalTo: container.leadingAnchor), textAreaTrailing, top,
            view.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            view.widthAnchor.constraint(equalToConstant: MinimapView.width),
        ])
        // Set again on every theme change, which the ink follows too.
        backgroundObservation = editor.observe(\.backgroundColor, options: .initial) { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.view.backgroundColor = self.editor.backgroundColor
            }
        }
        view.onScrollToMiddle = { [weak self] in self?.scrollToMiddle($0) }
        view.scrollTarget = { [weak self] in
            guard let self else { return nil }
            return self.isReading ? self.page : self.editor.enclosingScrollView
        }
    }

    /// Follows the editor's scrolling. Once the editor is in its scroll view.
    func observe(_ scrollView: NSScrollView) {
        scrollView.contentView.postsBoundsChangedNotifications = true
        editor.postsFrameChangedNotifications = true
        for (name, object) in [(NSView.boundsDidChangeNotification, scrollView.contentView as NSView),
                               (NSView.frameDidChangeNotification, editor)] {
            NotificationCenter.default.addObserver(self, selector: #selector(textDidMove), name: name, object: object)
        }
    }

    func setShown(_ shown: Bool) {
        guard shown != isShown else { return }
        view.isHidden = !shown
        textAreaTrailing.constant = shown ? -MinimapView.width : 0
        if shown {
            textDidChange()
            if isReading { page?.trackViewport() }
        }
    }

    /// The height of the bars over the top of the text.
    func setTopInset(_ inset: CGFloat) { top.constant = inset }

    func textDidChange() {
        guard isShown else { return }
        blockRows = nil
        view.setDocument(editor.minimapLayout, text: editor.rawSource)
        scheduleUpdate()
    }

    /// A page has loaded and is on screen.
    func pageDidLoad(_ page: ReadModeWebView) {
        self.page = page
        page.onViewportChange = { [weak self] top, bottom in self?.pageDidMove(top, bottom) }
        if isShown { page.trackViewport() }
    }

    func editorDidShow() { scheduleUpdate() }

    // MARK: Text to minimap

    private var isReading: Bool { editor.viewMode == .reading }

    @objc private func textDidMove() { scheduleUpdate() }

    /// After the current layout pass, and once however many changes it posts.
    private func scheduleUpdate() {
        guard isShown, !isReading, !updateScheduled else { return }
        updateScheduled = true
        RunLoop.main.perform(inModes: [.common]) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.updateScheduled = false
                guard self.isShown, !self.isReading, let offsets = self.editor.visibleOffsets else { return }
                let layout = self.view.layout
                let start = layout.position(ofOffset: offsets.lowerBound)
                self.view.setVisible(start..<max(start, layout.position(ofOffset: offsets.upperBound)))
            }
        }
    }

    private func pageDidMove(_ top: ReadPosition, _ bottom: ReadPosition) {
        guard isShown, isReading else { return }
        let start = row(of: top)
        view.setVisible(start..<max(start, row(of: bottom)))
    }

    private func row(of position: ReadPosition) -> Double {
        let blocks = pageBlocks
        guard let block = blocks.last(where: { $0.line <= position.line }) ?? blocks.first else { return 0 }
        return block.rows.lowerBound + position.fraction * (block.rows.upperBound - block.rows.lowerBound)
    }

    private var pageBlocks: [(line: Int, rows: Range<Double>)] {
        if let blockRows { return blockRows }
        let layout = view.layout
        let blocks = ReadModeAnchors.topLevelBlockSpans(for: editor.rawSource).map {
            (line: $0.startLine, rows: layout.rowSpan(ofLines: $0.startLine, $0.endLine))
        }
        blockRows = blocks
        return blocks
    }

    // MARK: Minimap to text

    private func scrollToMiddle(_ position: Double) {
        guard isReading else {
            editor.scrollCharacterToMiddle(view.layout.offset(at: position))
            return
        }
        guard let block = pageBlocks.last(where: { $0.rows.lowerBound <= position }) ?? pageBlocks.first else { return }
        let length = block.rows.upperBound - block.rows.lowerBound
        page?.scrollToMiddle(ReadPosition(
            line: block.line, fraction: min(1, max(0, (position - block.rows.lowerBound) / max(1, length)))))
    }
}
