import WebKit

// MARK: - The visible part of the page, for the minimap
//
// The page reports which blocks the top and bottom of the viewport are in,
// as numbers only: the blocks' source lines and how far into them. Static
// script in a content world of its own, as Find's is (ReadModeWebView+Find).

/// A place on the page: the source line its top-level block starts on, and how
/// far down the block it is (0–1).
public struct ReadPosition: Equatable, Sendable {
    public let line: Int
    public let fraction: Double

    public init(line: Int, fraction: Double) {
        self.line = line
        self.fraction = fraction
    }
}

extension ReadModeWebView {

    static let viewportWorld = WKContentWorld.world(name: "edmund-viewport")
    static let viewportHandler = "edmundViewport"

    /// Starts reporting to `onViewportChange`: once now, then on every scroll
    /// and resize until the page is replaced. Call after each load.
    public func trackViewport() {
        callAsyncJavaScript(Self.trackScript, arguments: [:], in: nil, in: Self.viewportWorld) { result in
            if case .failure(let error) = result { Log.error("Read viewport: \(error)") }
        }
    }

    /// Scrolls `position` to the middle of the viewport.
    public func scrollToMiddle(_ position: ReadPosition) {
        callAsyncJavaScript("""
        const e = document.getElementById('edmund-l' + line);
        if (!e) return;
        const box = e.getBoundingClientRect(), page = document.scrollingElement;
        page.scrollTop += box.top + fraction * box.height - innerHeight / 2;
        """, arguments: ["line": position.line, "fraction": position.fraction],
             in: nil, in: Self.viewportWorld) { result in
            if case .failure(let error) = result { Log.error("Read viewport: \(error)") }
        }
    }

    /// The message's four numbers, or nil for anything else.
    static func parseViewport(_ body: Any) -> (top: ReadPosition, bottom: ReadPosition)? {
        guard let n = body as? [Double], n.count == 4, n.allSatisfy(\.isFinite),
              let top = Int(exactly: n[0]), let bottom = Int(exactly: n[2]) else { return nil }
        return (ReadPosition(line: top, fraction: n[1]), ReadPosition(line: bottom, fraction: n[3]))
    }

    private static let trackScript = """
    if (globalThis.edmundReport) return edmundReport();
    const blocks = [...document.querySelectorAll('[id^="edmund-l"]')];
    if (!blocks.length) return;
    function at(y) {
      let low = 0, high = blocks.length - 1;
      while (low < high) {
        const mid = (low + high + 1) >> 1;
        if (blocks[mid].getBoundingClientRect().top <= y) low = mid; else high = mid - 1;
      }
      const box = blocks[low].getBoundingClientRect();
      return [Number(blocks[low].id.slice(8)), Math.min(1, Math.max(0, (y - box.top) / Math.max(1, box.height)))];
    }
    globalThis.edmundReport = () =>
      webkit.messageHandlers.edmundViewport.postMessage([...at(0), ...at(innerHeight)]);
    // Scroll events come once a frame already.
    addEventListener('scroll', edmundReport, { passive: true });
    addEventListener('resize', edmundReport);
    document.addEventListener('toggle', edmundReport, true);   // a callout folding
    edmundReport();
    """
}

/// Weakly held owner: the user content controller retains its handlers, and
/// the web view retains the controller.
final class ReadViewportMessages: NSObject, WKScriptMessageHandler {
    weak var owner: ReadModeWebView?

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let (top, bottom) = ReadModeWebView.parseViewport(message.body) else { return }
        owner?.onViewportChange?(top, bottom)
    }
}
