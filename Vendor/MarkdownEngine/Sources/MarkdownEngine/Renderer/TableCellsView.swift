//
//  TableCellsView.swift
//  MarkdownEngine
//
//  mlisb: a transparent view over a rendered table that makes its cells selectable. A click
//  selects in the table instead of putting the caret in its hidden source; the source opens on
//  request (Return, or Edit as Markdown in the context menu) with the caret in the cell.
//

import AppKit

/// What is selected in a table: text inside one cell, or a block of whole cells.
enum TableSelection: Equatable {
    case text(TableCellIndex, NSRange)
    case cells(anchor: TableCellIndex, focus: TableCellIndex)

    /// The cell the selection started in.
    var anchorCell: TableCellIndex {
        switch self {
        case .text(let cell, _): cell
        case .cells(let anchor, _): anchor
        }
    }

    var isEmpty: Bool {
        if case .text(_, let range) = self { return range.length == 0 }
        return false
    }

    /// The rows and columns of a block of cells.
    var block: (rows: ClosedRange<Int>, cols: ClosedRange<Int>)? {
        guard case .cells(let a, let b) = self else { return nil }
        return (min(a.row, b.row)...max(a.row, b.row), min(a.col, b.col)...max(a.col, b.col))
    }
}

final class TableCellsView: NSView {

    weak var ownerTextView: NativeTextView?
    /// Document index of the table's anchor character.
    var anchorTextLocation: Int
    /// Over a table drawn by its line (not a wide one): how far below its line's top the table starts.
    var verticalOffset: CGFloat = 0
    let tableID: Int

    private(set) var geometry: TableGeometry?
    private var layouts: [TableCellIndex: TableCellLayout] = [:]
    private var dragAnchor: (cell: TableCellIndex, index: Int)?
    /// The cell a right click or the last click was in, for Edit as Markdown with nothing selected.
    private var lastCell: TableCellIndex?
    private var selectionView: TableSelectionView?
    private weak var shownImage: NSImage?

    private(set) var selection: TableSelection? {
        didSet {
            guard selection != oldValue else { return }
            updateSelectionView()
        }
    }

    init(tableID: Int, image: NSImage, ownerTextView: NativeTextView, anchorLocation: Int) {
        self.tableID = tableID
        self.anchorTextLocation = anchorLocation
        self.ownerTextView = ownerTextView
        super.init(frame: .zero)
        update(image: image)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityRoleDescription(NSLocalizedString("table", comment: "Accessibility role of a rendered table"))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    override var isFlipped: Bool { true }
    // No backing store: the view draws nothing itself; a selection draws in its own subview.
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {}

    /// The table may have been drawn again (another width, theme or edit).
    func update(image: NSImage) {
        guard image !== shownImage else { return }
        shownImage = image
        let geometry = (image as? TableImage)?.geometry
        let shapeChanged = geometry?.rowCount != self.geometry?.rowCount
            || geometry?.columnCount != self.geometry?.columnCount
        self.geometry = geometry
        layouts = [:]
        if shapeChanged || geometry == nil {
            selection = nil
        } else if case .text(let cell, let range)? = selection,
                  let length = geometry?.cells[cell.row][cell.col].length, NSMaxRange(range) > length {
            selection = .text(cell, NSRange(location: min(range.location, length), length: 0))
        }
        selectionView?.needsDisplay = true
        window?.invalidateCursorRects(for: self)
        setAccessibilityChildren(nil)
    }

    // MARK: - Hit-testing

    private func layout(_ cell: TableCellIndex) -> TableCellLayout? {
        if let cached = layouts[cell] { return cached }
        guard let geometry else { return nil }
        let made = TableCellLayout(geometry.cells[cell.row][cell.col], in: geometry.contentRect(cell))
        layouts[cell] = made
        return made
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let geometry, let superview else { return nil }
        let local = convert(point, from: superview)
        return CGRect(origin: .zero, size: geometry.size).contains(local) ? self : nil
    }

    override func resetCursorRects() {
        guard let geometry else { return }
        addCursorRect(CGRect(origin: .zero, size: geometry.size).intersection(bounds), cursor: .iBeam)
    }

    // MARK: - Mouse

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func becomeFirstResponder() -> Bool {
        selectionView?.needsDisplay = true
        return true
    }

    override func resignFirstResponder() -> Bool {
        selection = nil
        dragAnchor = nil
        return true
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        guard let geometry, let cell = geometry.cell(at: point) else {
            selection = nil
            return
        }
        lastCell = cell
        if event.modifierFlags.contains(.shift), let current = selection {
            extend(current, to: point, cell: cell)
            return
        }
        guard let layout = layout(cell) else { return }
        let index = layout.characterIndex(at: point)
        switch event.clickCount {
        case 1:
            dragAnchor = (cell, index)
            selection = .text(cell, NSRange(location: index, length: 0))
        case 2:
            dragAnchor = nil
            selection = .text(cell, layout.wordRange(at: index))
        default:
            dragAnchor = nil
            selection = .text(cell, NSRange(location: 0, length: layout.length))
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let anchor = dragAnchor, let geometry else { return }
        autoscroll(with: event)
        let point = convert(event.locationInWindow, from: nil)
        let target = geometry.clampedCell(at: point)
        if target == anchor.cell, let layout = layout(target) {
            let index = layout.characterIndex(at: point)
            selection = .text(target, NSRange(location: min(index, anchor.index), length: abs(index - anchor.index)))
        } else {
            selection = .cells(anchor: anchor.cell, focus: target)
        }
    }

    override func mouseUp(with event: NSEvent) {
        dragAnchor = nil
    }

    /// Over a table drawn by its line: follows that line in the text view's layout pass.
    override func layout() {
        super.layout()
        if superview === ownerTextView { ownerTextView?.alignTableCellsOverlay(self) }
    }

    private func extend(_ current: TableSelection, to point: CGPoint, cell: TableCellIndex) {
        if case .text(let anchorCell, let range) = current, anchorCell == cell, let layout = layout(cell) {
            let index = layout.characterIndex(at: point)
            let start = min(range.location, index)
            let end = max(NSMaxRange(range), index)
            selection = .text(cell, NSRange(location: start, length: end - start))
        } else {
            selection = .cells(anchor: current.anchorCell, focus: cell)
        }
    }

    // MARK: - Drawing the selection

    private func updateSelectionView() {
        if let selection, !selection.isEmpty {
            if selectionView == nil {
                let view = TableSelectionView(frame: bounds)
                view.autoresizingMask = [.width, .height]
                view.owner = self
                addSubview(view)
                selectionView = view
            }
            selectionView?.needsDisplay = true
        } else {
            selectionView?.removeFromSuperview()
            selectionView = nil
        }
    }

    /// The rects the selection covers, and the cells whose text it covers.
    func selectionRects() -> (rects: [CGRect], cells: [TableCellIndex]) {
        guard let geometry, let selection else { return ([], []) }
        switch selection {
        case .text(let cell, let range):
            return (layout(cell)?.rects(for: range) ?? [], [cell])
        case .cells:
            guard let block = selection.block else { return ([], []) }
            var rects: [CGRect] = [], cells: [TableCellIndex] = []
            for row in block.rows where row < geometry.rowCount {
                for col in block.cols where col < geometry.columnCount {
                    let cell = TableCellIndex(row: row, col: col)
                    rects.append(geometry.boxRect(cell))
                    cells.append(cell)
                }
            }
            return (rects, cells)
        }
    }

    var drawsActiveSelection: Bool {
        window?.firstResponder === self && window?.isKeyWindow == true
    }

    // MARK: - Keyboard

    override func keyDown(with event: NSEvent) {
        interpretKeyEvents([event])
    }

    override func doCommand(by selector: Selector) {
        switch selector {
        case #selector(insertNewline(_:)), #selector(insertLineBreak(_:)), #selector(insertNewlineIgnoringFieldEditor(_:)):
            editAsMarkdown()
        case #selector(cancelOperation(_:)):
            leave(to: nil)
        case #selector(moveUp(_:)), #selector(moveLeft(_:)), #selector(moveBackward(_:)),
             #selector(moveToBeginningOfDocument(_:)):
            leave(to: .before)
        case #selector(moveDown(_:)), #selector(moveRight(_:)), #selector(moveForward(_:)),
             #selector(moveToEndOfDocument(_:)):
            leave(to: .after)
        default:
            NSSound.beep()
        }
    }

    /// Typing does not reach the text view's caret elsewhere in the document.
    override func insertText(_ insertString: Any) {
        NSSound.beep()
    }

    private enum Side { case before, after }

    /// Hands the keyboard back to the text view, with the caret beside the table or where it was.
    private func leave(to side: Side?) {
        guard let textView = ownerTextView, let full = tableRange() else { return }
        textView.window?.makeFirstResponder(textView)
        guard let side else { return }
        let length = (textView.string as NSString).length
        let location = side == .before ? max(0, full.location - 1) : min(length, NSMaxRange(full))
        textView.setSelectedRange(NSRange(location: location, length: 0))
        textView.scrollRangeToVisible(NSRange(location: location, length: 0))
    }

    // MARK: - Showing the source

    /// The table's lines in the document.
    private func tableRange() -> NSRange? {
        guard let storage = ownerTextView?.textStorage, anchorTextLocation >= 0, anchorTextLocation < storage.length,
              let value = storage.attribute(.scrollableBlockFullRange, at: anchorTextLocation, effectiveRange: nil) as? NSValue
        else { return nil }
        return value.rangeValue
    }

    /// Each cell's source in the document.
    func cellSourceRanges() -> [[NSRange]] {
        guard let textView = ownerTextView, let geometry, let full = tableRange() else { return [] }
        return MarkdownStyler.tableCellSourceRanges(in: textView.string as NSString, range: full,
                                                    columns: geometry.columnCount)
    }

    /// Shows the table's source with the caret in `cell` (the selected one by default) and that
    /// cell's text selected, or the selected part of it where the cell has no markup.
    func editAsMarkdown(cell requested: TableCellIndex? = nil) {
        guard let textView = ownerTextView, let geometry else { return }
        let cell = requested ?? selection?.anchorCell ?? lastCell ?? TableCellIndex(row: 0, col: 0)
        let ranges = cellSourceRanges()
        guard cell.row < ranges.count, cell.col < ranges[cell.row].count else { return }
        let source = ranges[cell.row][cell.col]
        var target = source
        if requested == nil, case .text(let selected, let range)? = selection, selected == cell, range.length > 0,
           (textView.string as NSString).substring(with: source) == geometry.cells[cell.row][cell.col].string {
            target = NSRange(location: source.location + range.location, length: range.length)
        }
        textView.window?.makeFirstResponder(textView)
        textView.setSelectedRange(target)
        // The source is laid out by the restyle the caret move starts.
        DispatchQueue.main.async { [weak textView] in textView?.scrollRangeToVisible(target) }
    }

    @objc func editAsMarkdownFromMenu(_ sender: Any?) {
        editAsMarkdown(cell: (sender as? NSMenuItem)?.representedObject as? TableCellIndex)
    }

    // MARK: - Copy

    @objc func copy(_ sender: Any?) {
        guard let selection, !selection.isEmpty else { return }
        writeSelection(to: .general)
    }

    override func selectAll(_ sender: Any?) {
        guard let geometry, geometry.rowCount > 0, geometry.columnCount > 0 else { return }
        selection = .cells(anchor: TableCellIndex(row: 0, col: 0),
                           focus: TableCellIndex(row: geometry.rowCount - 1, col: geometry.columnCount - 1))
    }

    @objc func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(copy(_:)): return selection.map { !$0.isEmpty } ?? false
        default: return true
        }
    }

    /// Text inside a cell goes as text; whole cells as a Markdown table (the plain text, under the
    /// table's header row so it stays a table), an HTML table and tab-separated text.
    func writeSelection(to pasteboard: NSPasteboard) {
        guard let geometry, let selection else { return }
        if case .text(let cell, let range) = selection {
            let text = geometry.cells[cell.row][cell.col].string as NSString
            guard NSMaxRange(range) <= text.length else { return }
            pasteboard.clearContents()
            pasteboard.setString(text.substring(with: range), forType: .string)
            return
        }
        guard let block = selection.block else { return }
        let written = Self.cellsPasteboard(
            geometry: geometry, rows: block.rows, cols: block.cols,
            source: cellSourceRanges(), in: (ownerTextView?.string ?? "") as NSString,
            extensions: ownerTextView?.configuration.extensions ?? []
        )
        pasteboard.clearContents()
        pasteboard.setString(written.markdown, forType: .string)
        pasteboard.setString(written.markdown, forType: MarkdownPasteboardWriter.markdownType)
        pasteboard.setString(written.html, forType: .html)
        pasteboard.setString(written.tsv, forType: Self.tabSeparatedType)
    }

    static let tabSeparatedType = NSPasteboard.PasteboardType("public.utf8-tab-separated-values-text")

    static func cellsPasteboard(
        geometry: TableGeometry, rows: ClosedRange<Int>, cols: ClosedRange<Int>,
        source: [[NSRange]], in text: NSString, extensions: [any MarkdownExtension]
    ) -> (markdown: String, html: String, tsv: String) {
        let rows = rows.clamped(to: 0...max(0, geometry.rowCount - 1))
        let cols = cols.clamped(to: 0...max(0, geometry.columnCount - 1))
        func src(_ row: Int, _ col: Int) -> String {
            guard row < source.count, col < source[row].count, NSMaxRange(source[row][col]) <= text.length else {
                return geometry.cells[row][col].string
            }
            return text.substring(with: source[row][col])
        }
        func line(_ cells: [String]) -> String { "| " + cells.joined(separator: " | ") + " |" }
        let delimiter = line(cols.map { col in
            switch geometry.alignments[col] {
            case .left: "---"
            case .center: ":---:"
            case .right: "---:"
            }
        })
        let bodyRows = rows.lowerBound == 0 ? Array(rows.dropFirst()) : Array(rows)
        let markdown = ([line(cols.map { src(0, $0) }), delimiter] + bodyRows.map { row in line(cols.map { src(row, $0) }) })
            .joined(separator: "\n") + "\n"

        func inlineHTML(_ markdown: String) -> String {
            var html = MarkdownHTMLRenderer.html(from: markdown, extensions: extensions)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if html.hasPrefix("<p>"), html.hasSuffix("</p>") { html = String(html.dropFirst(3).dropLast(4)) }
            return html
        }
        let html = "<html><head><meta charset=\"utf-8\"></head><body><table>"
            + rows.map { row in
                "<tr>" + cols.map { col in
                    let tag = row == 0 ? "th" : "td"
                    return "<\(tag)>\(inlineHTML(src(row, col)))</\(tag)>"
                }.joined() + "</tr>"
            }.joined()
            + "</table></body></html>"

        let tsv = rows.map { row in
            cols.map { col in
                geometry.cells[row][col].string.replacingOccurrences(of: "\t", with: " ")
                    .replacingOccurrences(of: "\n", with: " ")
            }.joined(separator: "\t")
        }.joined(separator: "\n")
        return (markdown, html, tsv)
    }

    // MARK: - Context menu

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        guard let geometry, let cell = geometry.cell(at: point) else { return nil }
        window?.makeFirstResponder(self)
        lastCell = cell
        if !selectionContains(cell), let layout = layout(cell) {
            let word = layout.wordRange(at: layout.characterIndex(at: point))
            selection = word.length > 0 ? .text(cell, word) : .cells(anchor: cell, focus: cell)
        }
        let menu = NSMenu()
        if case .text(let selected, let range)? = selection, range.length > 0 {
            let text = geometry.cells[selected.row][selected.col].string as NSString
            let word = text.substring(with: range)
            if word.count <= 40, !word.contains("\n") {
                let lookUp = NSMenuItem(title: String(format: NSLocalizedString("Look Up “%@”", comment: "Table cell context menu"), word),
                                        action: #selector(lookUpSelection(_:)), keyEquivalent: "")
                lookUp.target = self
                menu.addItem(lookUp)
                menu.addItem(.separator())
            }
        }
        let copy = NSMenuItem(title: NSLocalizedString("Copy", comment: "Table cell context menu"),
                              action: #selector(copy(_:)), keyEquivalent: "")
        copy.target = self
        menu.addItem(copy)
        let all = NSMenuItem(title: NSLocalizedString("Select All Cells", comment: "Table cell context menu"),
                             action: #selector(selectAll(_:)), keyEquivalent: "")
        all.target = self
        menu.addItem(all)
        menu.addItem(.separator())
        let edit = NSMenuItem(title: NSLocalizedString("Edit as Markdown", comment: "Table cell context menu"),
                              action: #selector(editAsMarkdownFromMenu(_:)), keyEquivalent: "")
        edit.target = self
        edit.representedObject = cell
        menu.addItem(edit)
        return menu
    }

    private func selectionContains(_ cell: TableCellIndex) -> Bool {
        switch selection {
        case .text(let selected, let range)?: return selected == cell && range.length > 0
        case .cells?:
            guard let block = selection?.block else { return false }
            return block.rows.contains(cell.row) && block.cols.contains(cell.col)
        case nil: return false
        }
    }

    @objc func lookUpSelection(_ sender: Any?) {
        guard let geometry, case .text(let cell, let range)? = selection, range.length > 0,
              let rect = layout(cell)?.rects(for: range).first else { return }
        let text = geometry.cells[cell.row][cell.col].attributedSubstring(from: range)
        let font = text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        showDefinition(for: text, at: NSPoint(x: rect.minX, y: rect.maxY + (font?.descender ?? -3)))
    }

    // MARK: - Accessibility

    override func accessibilityChildren() -> [Any]? {
        if let children = super.accessibilityChildren(), !children.isEmpty { return children }
        guard let geometry else { return [] }
        var elements: [Any] = []
        for row in 0..<geometry.rowCount {
            for col in 0..<geometry.columnCount {
                let cell = TableCellIndex(row: row, col: col)
                let element = NSAccessibilityElement()
                element.setAccessibilityRole(.staticText)
                element.setAccessibilityValue(geometry.cells[row][col].string)
                element.setAccessibilityParent(self)
                element.setAccessibilityFrameInParentSpace(geometry.boxRect(cell))
                elements.append(element)
            }
        }
        setAccessibilityChildren(elements)
        return elements
    }
}

/// Draws a table's selection: the highlight, then the selected cells' text over it, because the
/// table's own picture is below this view.
final class TableSelectionView: NSView {
    weak var owner: TableCellsView?

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let owner, let geometry = owner.geometry else { return }
        let (rects, cells) = owner.selectionRects()
        guard !rects.isEmpty else { return }
        let color: NSColor = owner.drawsActiveSelection ? .selectedTextBackgroundColor : .unemphasizedSelectedTextBackgroundColor
        color.setFill()
        rects.forEach { $0.fill() }
        NSGraphicsContext.saveGraphicsState()
        let clip = NSBezierPath()
        rects.forEach { clip.appendRect($0) }
        clip.addClip()
        for cell in cells { geometry.drawText(row: cell.row, col: cell.col) }
        NSGraphicsContext.restoreGraphicsState()
    }
}
