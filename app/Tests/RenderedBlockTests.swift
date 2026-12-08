import MarkdownEngine
import SwiftUI
import XCTest
@testable import mlisb

final class RenderedBlockTests: XCTestCase {
    /// A table is drawn as one picture on its first line; review tints must cover that picture, not the hidden source.
    @MainActor func testATableReportsThePictureDrawnForIt() async throws {
        let table = "| Name | Value |\n|---|---|\n| one | 1 |\n| two | 2 |\n| three | 3 |\n"
        let text = "Before.\n\n" + table + "\nAfter.\n"
        var stored = text
        let editor = NativeTextViewWrapper(text: Binding(get: { stored }, set: { stored = $0 }), configuration: .default)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: editor)
        window.orderFront(nil)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(400))
        let textView = try XCTUnwrap(window.contentView?.editorTextView())
        let ns = textView.string as NSString
        let source = ns.range(of: "| Name")
        let all = NSRange(location: 0, length: ns.length)

        let blocks = textView.renderedBlockFrames(in: all)
        XCTAssertEqual(blocks.count, 1)
        let block = try XCTUnwrap(blocks.first)
        XCTAssertEqual(block.source.location, source.location)
        XCTAssertGreaterThanOrEqual(NSMaxRange(block.source), ns.range(of: "| three | 3 |").upperBound)

        let tlm = try XCTUnwrap(textView.textLayoutManager)
        func top(_ needle: String) throws -> CGFloat {
            let at = try XCTUnwrap(tlm.location(tlm.documentRange.location, offsetBy: ns.range(of: needle).location))
            return try XCTUnwrap(tlm.textLayoutFragment(for: at)).layoutFragmentFrame.minY + textView.textContainerOrigin.y
        }
        // Five rows tall, between the paragraphs around it.
        XCTAssertGreaterThan(block.frame.height, 80)
        XCTAssertGreaterThan(block.frame.minY, try top("Before."))
        XCTAssertLessThanOrEqual(block.frame.maxY, try top("After.") + 1)

        // A range touching one row still names the whole table; a range outside it names nothing.
        XCTAssertEqual(textView.renderedBlockFrames(in: ns.range(of: "| two | 2 |")).map(\.frame), [block.frame])
        XCTAssertTrue(textView.renderedBlockFrames(in: ns.range(of: "After.")).isEmpty)
    }
}
