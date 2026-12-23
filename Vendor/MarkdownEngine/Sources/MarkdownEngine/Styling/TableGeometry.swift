//
//  TableGeometry.swift
//  MarkdownEngine
//
//  mlisb: where each cell of a rendered table is and what it draws, kept with the table's image
//  so a view over the table can hit-test and select cell text exactly where the image shows it.
//

import AppKit

/// A table's picture, carrying the geometry it was drawn from.
final class TableImage: NSImage {
    /// Set once, right after the image is made, before it is shared.
    nonisolated(unsafe) var geometry: TableGeometry?
}

/// A cell of a table: row 0 is the header row, rows from 1 the body rows.
struct TableCellIndex: Hashable, Comparable {
    var row: Int
    var col: Int

    static func < (a: Self, b: Self) -> Bool { (a.row, a.col) < (b.row, b.col) }
}

struct TableGeometry {
    let size: NSSize
    /// Left edge of each column's cell box, and one past the last (top-down coordinates).
    let columnLeft: [CGFloat]
    /// Top edge of each row's cell box, and one past the last.
    let rowTop: [CGFloat]
    let columnWidths: [CGFloat]
    let rowContentHeights: [CGFloat]
    let cellHPadding: CGFloat
    let cellVPadding: CGFloat
    let borderWidth: CGFloat
    /// Each cell's text as drawn, paragraph style included; a full grid.
    let cells: [[NSAttributedString]]
    let alignments: [MarkdownStyler.TableAlignment]

    var rowCount: Int { cells.count }
    var columnCount: Int { columnWidths.count }

    /// Where a cell's text is laid out.
    func contentRect(_ cell: TableCellIndex) -> CGRect {
        CGRect(x: columnLeft[cell.col] + cellHPadding, y: rowTop[cell.row] + cellVPadding,
               width: columnWidths[cell.col], height: rowContentHeights[cell.row])
    }

    /// The inside of a cell's borders.
    func boxRect(_ cell: TableCellIndex) -> CGRect {
        CGRect(x: columnLeft[cell.col], y: rowTop[cell.row],
               width: columnLeft[cell.col + 1] - borderWidth - columnLeft[cell.col],
               height: rowTop[cell.row + 1] - borderWidth - rowTop[cell.row])
    }

    /// The cell under `point`, a point on a border going to the cell after it; nil outside the table.
    func cell(at point: CGPoint) -> TableCellIndex? {
        guard point.x >= 0, point.y >= 0, point.x < size.width, point.y < size.height else { return nil }
        return clampedCell(at: point)
    }

    /// The nearest cell to `point`, inside the table or not (dragging past its edge).
    func clampedCell(at point: CGPoint) -> TableCellIndex {
        func index(_ edges: [CGFloat], _ value: CGFloat) -> Int {
            var i = 0
            while i + 2 < edges.count, value >= edges[i + 1] { i += 1 }
            return i
        }
        return TableCellIndex(row: index(rowTop, point.y), col: index(columnLeft, point.x))
    }

    func drawText(row: Int, col: Int) {
        cells[row][col].draw(with: contentRect(TableCellIndex(row: row, col: col)),
                             options: [.usesLineFragmentOrigin], context: nil)
    }
}

/// One cell's text laid out as `TableGeometry.drawText` draws it, for hit-testing and selection rects.
struct TableCellLayout {
    private let storage: NSTextStorage
    private let manager = NSLayoutManager()
    private let container: NSTextContainer
    let origin: CGPoint

    init(_ text: NSAttributedString, in rect: CGRect) {
        storage = NSTextStorage(attributedString: text)
        container = NSTextContainer(size: CGSize(width: rect.width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        manager.ensureLayout(for: container)
        origin = rect.origin
    }

    var length: Int { storage.length }

    /// The insertion point nearest `point` (the table's coordinates).
    func characterIndex(at point: CGPoint) -> Int {
        guard storage.length > 0 else { return 0 }
        let local = CGPoint(x: point.x - origin.x, y: point.y - origin.y)
        var fraction: CGFloat = 0
        let glyph = manager.glyphIndex(for: local, in: container, fractionOfDistanceThroughGlyph: &fraction)
        var index = manager.characterIndexForGlyph(at: glyph)
        if fraction > 0.5 { index += 1 }
        // Past the end of the last line, or below it, is the end.
        let used = manager.usedRect(for: container)
        if local.y > used.maxY { return storage.length }
        return min(max(0, index), storage.length)
    }

    /// The rects `range` covers, in the table's coordinates.
    func rects(for range: NSRange) -> [CGRect] {
        guard range.length > 0, NSMaxRange(range) <= storage.length else { return [] }
        let glyphs = manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        var out: [CGRect] = []
        manager.enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: glyphs, in: container) { rect, _ in
            out.append(rect.offsetBy(dx: origin.x, dy: origin.y))
        }
        return out
    }

    /// The word around `index`, as a double click selects it.
    func wordRange(at index: Int) -> NSRange {
        guard storage.length > 0 else { return NSRange(location: 0, length: 0) }
        return storage.doubleClick(at: min(index, storage.length - 1))
    }
}

extension MarkdownStyler {
    /// mlisb: every cell's source in `text`, trimmed of the spaces around it, for the table whose
    /// lines are in `range`: the header row first, then the body rows (the delimiter row is left
    /// out), each padded to `columns`. A missing or empty cell is an empty range where its text
    /// would go.
    static func tableCellSourceRanges(in text: NSString, range: NSRange, columns: Int) -> [[NSRange]] {
        var rows: [[NSRange]] = []
        var lineIndex = 0
        text.enumerateSubstrings(in: range, options: [.byLines, .substringNotRequired]) { _, line, _, _ in
            guard line.length > 0,
                  text.substring(with: line).contains(where: { !$0.isWhitespace }) else { return }
            defer { lineIndex += 1 }
            guard lineIndex != 1 else { return }
            rows.append(cellRanges(inLine: line, of: text, columns: columns))
        }
        return rows
    }

    private static func cellRanges(inLine line: NSRange, of text: NSString, columns: Int) -> [NSRange] {
        let space: (unichar) -> Bool = { $0 == 0x20 || $0 == 0x09 }
        var start = line.location
        var end = NSMaxRange(line)
        while start < end, space(text.character(at: start)) { start += 1 }
        while end > start, space(text.character(at: end - 1)) { end -= 1 }
        let lineEnd = end
        if start < end, text.character(at: start) == 0x7C { start += 1 }
        if end > start, text.character(at: end - 1) == 0x7C, !(end - 2 >= start && text.character(at: end - 2) == 0x5C) {
            end -= 1
        }
        var cells: [NSRange] = []
        var cellStart = start
        var i = start
        func close(_ cellEnd: Int) {
            var a = cellStart, b = cellEnd
            while a < b, space(text.character(at: a)) { a += 1 }
            while b > a, space(text.character(at: b - 1)) { b -= 1 }
            // An empty cell's text goes after the space that follows its opening pipe.
            if a == b, cellEnd > cellStart { a = min(cellStart + 1, cellEnd); b = a }
            cells.append(NSRange(location: a, length: b - a))
        }
        while i < end {
            let c = text.character(at: i)
            if c == 0x5C { i += 2; continue }
            if c == 0x7C {
                close(i)
                cellStart = i + 1
            }
            i += 1
        }
        close(end)
        if cells.count > columns { cells.removeLast(cells.count - columns) }
        while cells.count < columns { cells.append(NSRange(location: lineEnd, length: 0)) }
        return cells
    }
}

extension NSAttributedString.Key {
    /// mlisb: on every character of a table drawn as a picture: its stable source id.
    static let renderedTableID = NSAttributedString.Key("MlisbRenderedTableID")
}
