//
//  MlisbTableCellLinkTests.swift
//  MarkdownEngineTests
//
//  mlisb: a link in a table cell shows its text, so its address does not set the column's width.
//

import AppKit
import Foundation
import Testing
@testable import MarkdownEngine

@Suite("Links in table cells")
struct MlisbTableCellLinkTests {

    private func cell(_ raw: String) -> NSAttributedString {
        MarkdownStyler.formattedCellString(
            raw, baseFont: .systemFont(ofSize: 15), header: false, theme: .default,
            codeBackgroundColor: .windowBackgroundColor, latex: NoOpLatexRenderer()
        )
    }

    @Test("A link shows its text in the link colour, without its address")
    func linkShowsItsText() {
        let shown = cell("[openWakeWord](https://github.com/dscripka/openWakeWord) and **[bold](https://a.example)**")
        #expect(shown.string == "openWakeWord and bold")
        let color = shown.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
        #expect(color == MarkdownEditorTheme.default.link)
        let bold = shown.attribute(.font, at: shown.length - 1, effectiveRange: nil) as? NSFont
        #expect(bold?.fontDescriptor.symbolicTraits.contains(.bold) == true)
    }

    @Test("A wiki link shows its name")
    func wikiLinkShowsItsName() {
        #expect(cell("see [[Release notes]]").string == "see Release notes")
    }

    @Test("A table of links fits a column that its addresses alone would overflow")
    func linkTableFits() throws {
        let source = """
        | Option | Runs on | Fit |
        |---|---|---|
        | [openWakeWord](https://github.com/dscripka/openWakeWord) | Python/ONNX, x86, ARM | Best fit |
        | [Porcupine](https://picovoice.ai/products/voice/wake-word/) | All platforms, very low CPU | Excluded |
        | [microWakeWord](https://esphome.io/components/micro_wake_word/) | ESP32 | Only for an ESP32 mic satellite |
        """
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
            appearance: try #require(NSAppearance(named: .aqua)), availableWidth: 560
        ).image
        #expect(image.size.width <= 560)
    }
}
