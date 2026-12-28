import WebKit

// MARK: - Find in Read mode
//
// The page hands its visible text to Swift once per load; `FindEngine` searches
// it there, with the same options as Edit mode, and only offsets go back to
// highlight and scroll. So neither the document nor the search text ever
// reaches the JavaScript below, which is static (see "Scroll bridge" in
// ReadModeWebView). It runs in its own content world: page content can't see it
// even if content JavaScript were on.
//
// Highlights are the CSS Custom Highlight API (Safari 17.2), which paints
// ranges without touching the DOM. Before it (macOS 14.0–14.1) the current
// match shows as the page's selection and the others are only counted.

/// The page's text as Find sees it.
public struct ReadFindText: Sendable {
    /// Visible text in document order; a line feed separates blocks, so no
    /// match spans two of them. Whitespace outside code reads as spaces.
    public let text: String
    /// Offset of the first text at or below the top of the viewport: where a
    /// search starts, as it starts at the caret in Edit mode.
    public let viewportOffset: Int
    /// What is selected on the page, to seed the search field.
    public let selection: String
}

extension ReadModeWebView {

    static let findWorld = WKContentWorld.world(name: "edmund-find")

    /// Highlighting more than this many matches costs more than it shows: one
    /// letter in a 1 MB document has 100,000. All of them are still counted
    /// and stepped through.
    static let maxHighlightedMatches = 2_000

    /// Indexes the page that is loaded now and returns its text. Call again
    /// after every load: a new page drops the index.
    public func loadFindText(completion: @escaping @MainActor (ReadFindText?) -> Void) {
        callAsyncJavaScript(Self.indexScript, arguments: [:], in: nil, in: Self.findWorld) { result in
            guard case .success(let value) = result, let reply = value as? [String: Any],
                  let text = reply["text"] as? String else {
                if case .failure(let error) = result { Log.error("Read find: \(error)") }
                return completion(nil)
            }
            completion(ReadFindText(text: text, viewportOffset: reply["top"] as? Int ?? 0,
                                    selection: reply["selection"] as? String ?? ""))
        }
    }

    /// Highlights `matches` (ranges in `ReadFindText.text`), the one at
    /// `current` more strongly. `reveal` scrolls it into view when it isn't,
    /// opening the folded callout it may be in.
    public func showFindMatches(_ matches: [NSRange], current: Int?, reveal: Bool) {
        let center = current ?? 0
        let lower = max(0, min(center - Self.maxHighlightedMatches / 2,
                               matches.count - Self.maxHighlightedMatches))
        let shown = matches[lower..<min(matches.count, lower + Self.maxHighlightedMatches)]
        callAsyncJavaScript(Self.showScript, arguments: [
            "offsets": shown.flatMap { [$0.location, $0.length] },
            "current": current.map { $0 - lower } ?? -1,
            "reveal": reveal,
        ], in: nil, in: Self.findWorld) { result in
            if case .failure(let error) = result { Log.error("Read find: \(error)") }
        }
    }

    public func clearFindMatches() { showFindMatches([], current: nil, reveal: false) }

    // MARK: Scripts

    private static let indexScript = """
    const inline = new Set(['a','abbr','b','bdi','bdo','cite','code','del','dfn','em','font','i','ins',
      'kbd','label','mark','q','s','samp','small','span','strike','strong','sub','sup','time','u','var','tspan']);
    const skipped = 'style,script,template,title,desc,defs,[hidden],.code-copy-btn';
    const containers = new Set(['body','div','section','ul','ol','li','blockquote','details','table',
      'thead','tbody','tfoot','tr']);
    const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_ELEMENT | NodeFilter.SHOW_TEXT,
      n => n.nodeType === 1 && n.matches(skipped) ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT);
    const nodes = [], starts = [], parts = [];
    let length = 0, block = null, broken = false;
    for (let n = walker.nextNode(); n; n = walker.nextNode()) {
      if (n.nodeType === 1) {
        const name = n.localName;
        if (name === 'br' || n.classList.contains('line-gap')) broken = true;
        continue;
      }
      const parent = n.parentElement, code = parent.closest('pre') !== null;
      let data = n.data;
      if (!data) continue;
      // The source's own line ends between tags, which draw nothing.
      if (!code && containers.has(parent.localName) && data.includes('\\n') && !data.trim()) continue;
      let owner = parent;
      while (inline.has(owner.localName) && owner.parentElement) owner = owner.parentElement;
      if (length && (owner !== block || broken)) { parts.push('\\n'); length += 1; }
      block = owner; broken = false;
      if (!code) data = data.replace(/[\\t\\n\\f\\r]/g, ' ');
      nodes.push(n); starts.push(length); parts.push(data); length += data.length;
    }
    // Keeps this page's highlights when the bar is opened on it again.
    globalThis.edmundFind = { ...globalThis.edmundFind, nodes, starts };

    if (!document.getElementById('edmund-find-style')) {
      const style = document.createElement('style');
      style.id = 'edmund-find-style';
      style.textContent = '::highlight(edmund-find) { background-color: rgba(128, 128, 128, 0.45); }'
        + '::highlight(edmund-find-current) { background-color: #ffd60a; color: #000; }';
      document.head.appendChild(style);
    }

    // First text node reaching below the viewport's top, by bisection.
    const range = document.createRange();
    function bottom(node) {
      range.selectNodeContents(node);
      let box = range.getBoundingClientRect();
      // Text in a diagram or a folded callout has no box: its surroundings do.
      for (let e = node.parentElement; e && !box.height; e = e.parentElement) box = e.getBoundingClientRect();
      return box.bottom;
    }
    let low = 0, high = nodes.length;
    while (low < high) {
      const mid = (low + high) >> 1;
      if (bottom(nodes[mid]) > 0) high = mid; else low = mid + 1;
    }
    return { text: parts.join(''), top: low < nodes.length ? starts[low] : 0,
             selection: String(getSelection()) };
    """

    private static let showScript = """
    const index = globalThis.edmundFind;
    if (!index) return;
    const { nodes, starts } = index;
    // The node holding `offset`; an end offset belongs to the node it closes.
    function point(offset, isEnd) {
      let low = 0, high = starts.length - 1;
      while (low < high) {
        const mid = (low + high + 1) >> 1;
        if (isEnd ? starts[mid] < offset : starts[mid] <= offset) low = mid; else high = mid - 1;
      }
      return [nodes[low], Math.min(offset - starts[low], nodes[low].data.length), low];
    }
    function bounds(i) {
      const [startContainer, startOffset] = point(offsets[i * 2], false);
      const [endContainer, endOffset] = point(offsets[i * 2] + offsets[i * 2 + 1], true);
      return { startContainer, startOffset, endContainer, endOffset };
    }
    // WebKit paints no highlight on SVG text, so a match in a diagram gets a
    // box behind its label instead.
    document.querySelectorAll('.edmund-find-box').forEach(e => e.remove());
    function box(b, color) {
      const label = b.startContainer.parentElement.closest('text');
      if (!label || !label.contains(b.endContainer)) return;
      const before = document.createRange();
      before.setStart(label, 0);
      before.setEnd(b.startContainer, b.startOffset);
      const from = String(before).length;
      before.setEnd(b.endContainer, b.endOffset);
      const to = Math.min(String(before).length, label.getNumberOfChars());
      let left = Infinity, top = Infinity, right = -Infinity, bottom = -Infinity;
      for (let c = from; c < to; c++) {
        const e = label.getExtentOfChar(c);
        left = Math.min(left, e.x); right = Math.max(right, e.x + e.width);
        top = Math.min(top, e.y); bottom = Math.max(bottom, e.y + e.height);
      }
      if (!(right > left)) return;
      const rect = document.createElementNS('http://www.w3.org/2000/svg', 'rect');
      const place = { x: left, y: top, width: right - left, height: bottom - top, class: 'edmund-find-box' };
      for (const key in place) rect.setAttribute(key, place[key]);
      if (label.hasAttribute('transform')) rect.setAttribute('transform', label.getAttribute('transform'));
      rect.style.fill = color;
      rect.style.stroke = 'none';
      label.before(rect);
    }
    for (let i = 0; i * 2 < offsets.length; i++) {
      if (nodes[point(offsets[i * 2], false)[2]].parentElement.closest('svg'))
        box(bounds(i), i === current ? '#ffd60a' : 'rgba(128, 128, 128, 0.45)');
    }
    const painted = typeof Highlight === 'function' && CSS.highlights;
    if (painted) {
      // One pair of highlights per page, emptied and refilled. Replacing them
      // in the registry left the old matches painted: WebKit repaints for
      // ranges removed from a highlight, not for a highlight removed.
      if (!index.all) {
        CSS.highlights.set('edmund-find', index.all = new Highlight());
        CSS.highlights.set('edmund-find-current', index.one = new Highlight());
        index.one.priority = 1;
      }
      index.all.clear();
      index.one.clear();
      for (let i = 0; i * 2 < offsets.length; i++) if (i !== current) index.all.add(new StaticRange(bounds(i)));
    }
    if (current < 0) return;
    const b = bounds(current), range = document.createRange();
    range.setStart(b.startContainer, b.startOffset);
    range.setEnd(b.endContainer, b.endOffset);
    if (painted) {
      index.one.add(range);
    } else {
      getSelection().removeAllRanges();
      getSelection().addRange(range);
    }
    if (!reveal) return;
    const parent = b.startContainer.parentElement;
    for (let d = parent.closest('details'); d; d = d.parentElement && d.parentElement.closest('details')) d.open = true;
    // Sideways first, inside a wide code block or diagram.
    for (let e = parent; e && e !== document.body; e = e.parentElement) {
      if (e.scrollWidth <= e.clientWidth || getComputedStyle(e).overflowX === 'visible') continue;
      const r = range.getBoundingClientRect(), box = e.getBoundingClientRect();
      if (r.left < box.left || r.right > box.right) e.scrollLeft += r.left - box.left - box.width / 3;
    }
    const r = range.getBoundingClientRect();
    // A third of the way down, so the match shows with what leads to it.
    if (r.top < 0 || r.bottom > innerHeight) document.scrollingElement.scrollTop += r.top - innerHeight / 3;
    """
}
