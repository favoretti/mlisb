//
//  MlisbTableCellsTests.swift
//  MarkdownEngineTests
//
//  mlisb: a rendered table's cells are selectable, and its source opens only on request.
//

import AppKit
import SwiftUI
import Testing
@testable import MarkdownEngine

// MARK: - Cell sources, hit-testing and what a copy writes

@Suite("Table cells: geometry and copy")
struct MlisbTableCellGeometryTests {

    @Test("Each cell's source range, trimmed, with or without outer pipes, escapes and missing cells")
    func cellSourceRanges() {
        let text = "Intro\n\n| A | B \\| b |\n|:-|-:|\n| one |  |\n| two |\n" as NSString
        let table = NSRange(location: 7, length: text.length - 7)
        let rows = MarkdownStyler.tableCellSourceRanges(in: text, range: table, columns: 2)
        #expect(rows.count == 3)
        #expect(text.substring(with: rows[0][0]) == "A")
        #expect(text.substring(with: rows[0][1]) == "B \\| b")
        #expect(text.substring(with: rows[1][0]) == "one")
        #expect(rows[1][1].length == 0 && text.character(at: rows[1][1].location - 1) == 0x20)
        #expect(text.substring(with: rows[2][0]) == "two")
        #expect(rows[2][1].length == 0)

        let bare = "a | b\n---|---\nc | d\n" as NSString
        let bareRows = MarkdownStyler.tableCellSourceRanges(in: bare, range: NSRange(location: 0, length: bare.length), columns: 2)
        #expect(bareRows.map { $0.map(bare.substring(with:)) } == [["a", "b"], ["c", "d"]])
    }

    static func image(_ source: String, width: CGFloat = 600) throws -> TableImage {
        let font = NSFont.systemFont(ofSize: 15)
        let ctx = MarkdownStyler.StylingContext(
            nsText: source as NSString,
            tokens: [], codeTokens: [], activeTokenIndices: [],
            baseFont: font, layoutBridge: nil, baseDefaultLineHeight: 18,
            codeBackgroundColor: .windowBackgroundColor, latexMarkerFont: font,
            configuration: .default, wikiLinkIDProvider: { _ in nil }
        )
        let image = MarkdownStyler.tableImage(
            for: source, parsed: try #require(MarkdownStyler.parseTableSource(source)), ctx: ctx,
            appearance: try #require(NSAppearance(named: .aqua)), availableWidth: width
        ).image
        return try #require(image as? TableImage)
    }

    @Test("The image carries where every cell is, and a point finds its cell and character")
    func geometryHitTesting() throws {
        let geometry = try #require(try Self.image("| Name | Value |\n|---|---|\n| alpha | **beta** gamma |\n").geometry)
        #expect(geometry.rowCount == 2 && geometry.columnCount == 2)
        let cell = TableCellIndex(row: 1, col: 1)
        let content = geometry.contentRect(cell)
        #expect(geometry.cell(at: CGPoint(x: content.midX, y: content.midY)) == cell)
        #expect(geometry.cell(at: CGPoint(x: -1, y: 1)) == nil)
        #expect(geometry.clampedCell(at: CGPoint(x: geometry.size.width + 50, y: geometry.size.height + 50)) == cell)
        #expect(geometry.cells[1][1].string == "beta gamma")

        let layout = TableCellLayout(geometry.cells[1][1], in: content)
        #expect(layout.characterIndex(at: CGPoint(x: content.minX + 1, y: content.midY)) == 0)
        #expect(layout.characterIndex(at: CGPoint(x: content.maxX + 40, y: content.maxY + 40)) == layout.length)
        #expect(layout.wordRange(at: 6) == NSRange(location: 5, length: 5))
        #expect(!layout.rects(for: NSRange(location: 0, length: 4)).isEmpty)
    }

    @Test("Copied cells are a Markdown table under the header row, an HTML table and tab-separated text")
    func cellsPasteboard() throws {
        let source = "| Name | Value |\n|:---:|---:|\n| alpha | **beta** |\n| gamma | a \\| b |\n"
        let geometry = try #require(try Self.image(source).geometry)
        let text = source as NSString
        let ranges = MarkdownStyler.tableCellSourceRanges(in: text, range: NSRange(location: 0, length: text.length), columns: 2)

        let body = TableCellsView.cellsPasteboard(geometry: geometry, rows: 1...2, cols: 0...1, source: ranges,
                                                  in: text, extensions: [])
        #expect(body.markdown == "| Name | Value |\n| :---: | ---: |\n| alpha | **beta** |\n| gamma | a \\| b |\n")
        #expect(body.tsv == "alpha\tbeta\ngamma\ta | b")
        #expect(body.html.contains("<td><strong>beta</strong></td>"))
        #expect(!body.html.contains("<th>"))

        let column = TableCellsView.cellsPasteboard(geometry: geometry, rows: 0...1, cols: 1...1, source: ranges,
                                                    in: text, extensions: [])
        #expect(column.markdown == "| Value |\n| ---: |\n| **beta** |\n")
        #expect(column.html.contains("<th>Value</th>"))
    }
}

// MARK: - In a text view

@MainActor
@Suite("Table cells in the editor", .serialized)
struct MlisbTableCellsTests {

    private final class Model: ObservableObject {
        @Published var text: String
        init(_ text: String) { self.text = text }
    }

    private struct Diagram: DiagramRenderer {
        func image(language: String, source: String) -> NSImage? {
            language == "mermaid" ? NSImage(size: NSSize(width: 200, height: 80)) : nil
        }
        func fingerprint() -> AnyHashable { 0 }
    }

    private struct Host: View {
        @ObservedObject var model: Model
        let doubleClick: Bool
        var body: some View {
            var config = MarkdownEditorConfiguration.default
            config.textInsets = TextInsets(horizontal: 100, vertical: 12)
            config.wideTableOverflow = 72
            config.revealsRenderedBlocksOnDoubleClick = doubleClick
            config.services = MarkdownEditorServices(diagrams: Diagram())
            return NativeTextViewWrapper(text: $model.text, configuration: config)
        }
    }

    private static let table = "| Name | Value |\n|---|---|\n| alpha | beta gamma |\n| delta | **epsilon** |"
    private static let document = "Intro paragraph.\n\n\(table)\n\nAfter the table.\n"

    private static func drain(_ seconds: TimeInterval = 0.1) {
        let deadline = Date(timeIntervalSinceNow: seconds)
        while Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.005))
        }
    }

    private static var windows: [NSWindow] = []

    private static func findScrollView(_ root: NSView) -> NSScrollView? {
        if let sv = root as? NSScrollView, sv.nativeTextView != nil { return sv }
        for sub in root.subviews { if let found = findScrollView(sub) { return found } }
        return nil
    }

    private func textView(_ text: String, doubleClick: Bool = false) throws -> (NSWindow, NativeTextView) {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: 900, height: 600),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Host(model: Model(text), doubleClick: doubleClick))
        window.orderFrontRegardless()
        Self.windows.append(window)
        Self.drain(0.4)
        let scrollView = try #require(Self.findScrollView(window.contentView!))
        let textView = try #require(scrollView.nativeTextView)
        window.makeFirstResponder(textView)
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        Self.drain()
        return (window, textView)
    }

    private func click(_ view: NSView, at point: CGPoint, count: Int = 1, type: NSEvent.EventType = .leftMouseDown) throws -> NSEvent {
        let window = try #require(view.window)
        return try #require(NSEvent.mouseEvent(
            with: type, location: view.convert(point, to: nil), modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: count, pressure: 1
        ))
    }

    private func center(_ cell: TableCellIndex, in view: TableCellsView) throws -> CGPoint {
        let rect = try #require(view.geometry).contentRect(cell)
        return CGPoint(x: rect.minX + 2, y: rect.midY)
    }

    private func tableView(in textView: NativeTextView) throws -> TableCellsView {
        try #require(textView.tableCellOverlays.values.first, "a table drawn by its line has a cell view")
    }

    @Test("A table that fits the column gets a view over its picture")
    func viewCoversTheTable() throws {
        let (window, textView) = try textView(Self.document)
        defer { window.orderOut(nil) }
        let view = try tableView(in: textView)
        let picture = try #require(textView.renderedBlockFrames(in: NSRange(location: 0, length: textView.string.utf16.count))
            .first?.frame)
        #expect(abs(view.frame.minX - picture.minX) <= 0.5 && abs(view.frame.minY - picture.minY) <= 0.5)
        #expect(view.frame.width >= picture.width && abs(view.frame.height - picture.height) <= 0.5)
        #expect(view.geometry != nil)
    }

    @Test("Clicking a cell selects in the table and leaves the source hidden")
    func clickSelectsInTheTable() throws {
        let (window, textView) = try textView(Self.document)
        defer { window.orderOut(nil) }
        let view = try tableView(in: textView)
        let cell = TableCellIndex(row: 1, col: 1)

        view.mouseDown(with: try click(view, at: try center(cell, in: view)))
        #expect(window.firstResponder === view)
        #expect(textView.selectedRange() == NSRange(location: 0, length: 0))
        #expect(view.selection == .text(cell, NSRange(location: 0, length: 0)))

        view.mouseDown(with: try click(view, at: try center(cell, in: view), count: 2))
        #expect(view.selection == .text(cell, NSRange(location: 0, length: 4)))
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("mlisb-test-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        view.writeSelection(to: pasteboard)
        #expect(pasteboard.string(forType: .string) == "beta")

        view.mouseDown(with: try click(view, at: try center(cell, in: view), count: 3))
        #expect(view.selection == .text(cell, NSRange(location: 0, length: 10)))

        // Typing goes nowhere: the caret elsewhere in the document does not move or take it.
        let before = textView.string
        view.insertText("x")
        #expect(textView.string == before)
        Self.drain()
        #expect(textView.tableCellOverlays[view.tableID] === view, "the table still shows as a table")
    }

    @Test("Dragging from one cell into another selects whole cells")
    func dragSelectsCells() throws {
        let (window, textView) = try textView(Self.document)
        defer { window.orderOut(nil) }
        let view = try tableView(in: textView)
        let from = TableCellIndex(row: 1, col: 0), to = TableCellIndex(row: 2, col: 1)
        view.mouseDown(with: try click(view, at: try center(from, in: view)))
        view.mouseDragged(with: try click(view, at: try center(to, in: view), type: .leftMouseDragged))
        view.mouseUp(with: try click(view, at: try center(to, in: view), type: .leftMouseUp))
        #expect(view.selection == .cells(anchor: from, focus: to))
        #expect(view.selectionRects().rects.count == 4)

        let pasteboard = NSPasteboard(name: NSPasteboard.Name("mlisb-test-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        view.writeSelection(to: pasteboard)
        #expect(pasteboard.string(forType: .string)
                == "| Name | Value |\n| --- | --- |\n| alpha | beta gamma |\n| delta | **epsilon** |\n")
        #expect(pasteboard.string(forType: TableCellsView.tabSeparatedType) == "alpha\tbeta gamma\ndelta\tepsilon")
    }

    @Test("Return shows the source with the caret in the cell and its selected text selected there")
    func returnShowsTheSource() throws {
        let (window, textView) = try textView(Self.document)
        defer { window.orderOut(nil) }
        let view = try tableView(in: textView)
        let cell = TableCellIndex(row: 1, col: 1)
        view.mouseDown(with: try click(view, at: try center(cell, in: view), count: 2))
        view.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        Self.drain()

        let ns = textView.string as NSString
        let beta = ns.range(of: "beta gamma")
        #expect(textView.selectedRange() == NSRange(location: beta.location, length: 4))
        #expect(window.firstResponder === textView)
        #expect(textView.tableCellOverlays.isEmpty, "the table shows its source")
    }

    @Test("Edit as Markdown on a cell with markup selects that cell's whole source")
    func editAsMarkdownSelectsTheCellSource() throws {
        let (window, textView) = try textView(Self.document)
        defer { window.orderOut(nil) }
        let view = try tableView(in: textView)
        view.editAsMarkdown(cell: TableCellIndex(row: 2, col: 1))
        Self.drain()
        let ns = textView.string as NSString
        #expect(textView.selectedRange() == ns.range(of: "**epsilon**"))
    }

    @Test("Escape hands the keyboard back with the caret where it was; arrows put it beside the table")
    func leavingTheTable() throws {
        let (window, textView) = try textView(Self.document)
        defer { window.orderOut(nil) }
        let view = try tableView(in: textView)
        view.mouseDown(with: try click(view, at: try center(TableCellIndex(row: 1, col: 0), in: view)))
        view.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        #expect(window.firstResponder === textView)
        #expect(textView.selectedRange() == NSRange(location: 0, length: 0))
        #expect(view.selection == nil)

        view.mouseDown(with: try click(view, at: try center(TableCellIndex(row: 1, col: 0), in: view)))
        view.doCommand(by: #selector(NSResponder.moveDown(_:)))
        let after = (textView.string as NSString).range(of: "After the table.").location
        #expect(window.firstResponder === textView)
        #expect(textView.selectedRange().location <= after && textView.selectedRange().location > after - 3)
    }

    @Test("A wide table's cells are selectable too, and a click leaves its source hidden")
    func wideTableCells() throws {
        let wide = "| " + (0..<6).map { "ColumnHeaderThatCannotBreak\($0)" }.joined(separator: " | ") + " |\n"
            + "|" + String(repeating: "---|", count: 6) + "\n| " + (0..<6).map { "value\($0)" }.joined(separator: " | ") + " |"
        let (window, textView) = try textView("Intro.\n\n\(wide)\n\nAfter.\n")
        defer { window.orderOut(nil) }
        let overlay = try #require(textView.wideTableOverlays.values.first)
        let view = overlay.cellsView
        view.mouseDown(with: try click(view, at: try center(TableCellIndex(row: 1, col: 0), in: view), count: 2))
        #expect(view.selection == .text(TableCellIndex(row: 1, col: 0), NSRange(location: 0, length: 6)))
        #expect(textView.selectedRange() == NSRange(location: 0, length: 0))
    }

    @Test("With double-click set, one click on a diagram leaves its source hidden and a double click shows it")
    func doubleClickShowsADiagramsSource() throws {
        let (window, textView) = try textView("Intro.\n\n```mermaid\ngraph TD\nA-->B\n```\n\nAfter.\n", doubleClick: true)
        defer { window.orderOut(nil) }
        let all = NSRange(location: 0, length: textView.string.utf16.count)
        let diagram = try #require(textView.renderedBlockFrames(in: all).first)
        let point = CGPoint(x: diagram.frame.midX, y: diagram.frame.midY)
        #expect(textView.renderedBlock(at: point) == diagram.source)

        textView.mouseDown(with: try click(textView, at: point))
        #expect(textView.selectedRange() == NSRange(location: 0, length: 0))
        textView.mouseDown(with: try click(textView, at: point, count: 2))
        #expect(textView.selectedRange() == NSRange(location: diagram.source.location, length: 0))
    }

    @Test("A table is not one of the blocks a double click reveals")
    func tablesAreLeftToTheirView() throws {
        let (window, textView) = try textView(Self.document, doubleClick: true)
        defer { window.orderOut(nil) }
        let all = NSRange(location: 0, length: textView.string.utf16.count)
        let table = try #require(textView.renderedBlockFrames(in: all).first)
        #expect(textView.renderedBlock(at: CGPoint(x: table.frame.midX, y: table.frame.midY)) == nil)
    }
}
