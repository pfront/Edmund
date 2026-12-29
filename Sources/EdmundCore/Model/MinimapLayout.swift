import Foundation

/// The document as the minimap draws it: a list of equally tall rows, a source
/// line taking as many as it would wrap to. Positions are fractional rows
/// (12.5 is halfway down the 13th), which both modes' scroll positions convert
/// to and from.
public struct MinimapLayout: Sendable {

    public enum Kind: Equatable, Sendable {
        case text, heading(Int), list, quote, code, table, diagram, dim, blank
    }

    public struct Row: Equatable, Sendable {
        /// UTF-16 range in the source; empty for a blank line.
        public let range: NSRange
        /// 1-based source line.
        public let line: Int
        public let kind: Kind
    }

    /// Characters to a row; longer prose wraps, longer code and tables are cut.
    public static let columns = 72

    public let rows: [Row]

    public init(blocks: [Block]) {
        var rows: [Row] = []
        var line = 1
        for block in blocks {
            let text = block.content as NSString
            let kind = Self.kind(of: block)
            let wraps = switch kind { case .code, .table, .diagram: false; default: true }
            var start = 0
            while true {
                let rest = NSRange(location: start, length: text.length - start)
                let newline = text.range(of: "\n", options: .literal, range: rest)
                let end = newline.location == NSNotFound ? text.length : newline.location
                var from = start
                repeat {
                    let length = wraps ? min(Self.columns, end - from) : end - from
                    rows.append(Row(range: NSRange(location: block.range.location + from, length: length),
                                    line: line, kind: end == start ? .blank : kind))
                    from += length
                } while from < end
                line += 1
                guard newline.location != NSNotFound else { break }
                start = end + 1
            }
        }
        self.rows = rows
    }

    private static func kind(of block: Block) -> Kind {
        switch block.kind {
        case .heading(let level): return .heading(level)
        case .listItem: return .list
        case .quoteRun: return .quote
        case .fence:
            let info = block.content.prefix { $0 != "\n" }.drop { $0 == "`" || $0 == "~" || $0 == " " }
            return info.lowercased().hasPrefix("mermaid") ? .diagram : .code
        case .indentedCode, .htmlBlock, .mathDisplay: return .code
        case .table: return .table
        case .frontMatter, .multiBlockComment, .thematicBreak: return .dim
        case .blank: return .blank
        case .paragraph: return .text
        }
    }

    // MARK: Positions

    /// The row position of a (fractional) character offset.
    public func position(ofOffset offset: Double) -> Double {
        guard !rows.isEmpty else { return 0 }
        let index = lastRow { Double($0.range.location) <= offset }
        let range = rows[index].range
        let into = (offset - Double(range.location)) / Double(max(1, range.length))
        return Double(index) + min(1, max(0, into))
    }

    /// The character offset at a row position.
    public func offset(at position: Double) -> Int {
        guard let (row, into) = row(at: position) else { return 0 }
        return row.range.location + min(max(0, row.range.length - 1), Int(into * Double(row.range.length)))
    }

    /// The row at a position, clamped to the document, and how far into it.
    public func row(at position: Double) -> (row: Row, into: Double)? {
        guard !rows.isEmpty else { return nil }
        let clamped = min(max(0, position), Double(rows.count))
        let index = min(rows.count - 1, Int(clamped))
        return (rows[index], clamped - Double(index))
    }

    /// The rows source lines `first...last` take up.
    public func rowSpan(ofLines first: Int, _ last: Int) -> Range<Double> {
        guard !rows.isEmpty else { return 0..<0 }
        let start = rows[lastRow { $0.line < first }].line < first ? lastRow { $0.line < first } + 1 : 0
        let end = lastRow { $0.line <= last } + 1
        return Double(min(start, end))..<Double(end)
    }

    /// Index of the last row satisfying `holds`, true for a prefix of the
    /// rows; 0 when none does.
    private func lastRow(where holds: (Row) -> Bool) -> Int {
        var low = 0, high = rows.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if holds(rows[mid]) { low = mid } else { high = mid - 1 }
        }
        return low
    }
}
