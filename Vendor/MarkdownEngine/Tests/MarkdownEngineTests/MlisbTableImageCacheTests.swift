//
//  MlisbTableImageCacheTests.swift
//  MarkdownEngineTests
//
//  mlisb: which widths share a table image and how many widths stay cached per table. (The bound
//  on the bitmaps is tested with the overlays, in one serialized suite: the count is process-wide.)
//

import AppKit
import Foundation
import Testing
@testable import MarkdownEngine

@Suite("Table images across widths")
struct MlisbTableImageCacheTests {

    private func image(_ source: String, width: CGFloat) throws -> (image: NSImage, rendered: Bool) {
        let font = NSFont.systemFont(ofSize: 15)
        let ctx = MarkdownStyler.StylingContext(
            nsText: source as NSString,
            tokens: [], codeTokens: [], activeTokenIndices: [],
            baseFont: font, layoutBridge: nil, baseDefaultLineHeight: 18,
            codeBackgroundColor: .windowBackgroundColor, latexMarkerFont: font,
            configuration: .default, wikiLinkIDProvider: { _ in nil }
        )
        return MarkdownStyler.tableImage(
            for: source,
            parsed: try #require(MarkdownStyler.parseTableSource(source)),
            ctx: ctx,
            appearance: try #require(NSAppearance(named: .aqua)),
            availableWidth: width
        )
    }

    /// Each test has its own table: the caches are shared by the whole process.
    private func sentences(_ tag: String, rows: Int = 2) -> String {
        "| \(tag) | text |\n|---|---|\n" + (0..<rows).map {
            "| row \($0) | a sentence long enough to wrap when the table is squeezed, word after word after word after word |"
        }.joined(separator: "\n")
    }

    @Test("A table that fits keeps one image at any width")
    func fittingTableSharesOneImage() throws {
        let source = "| fits-\(#line) | b |\n|---|---|\n| 1 | 2 |"
        let first = try image(source, width: 400)
        #expect(first.rendered)
        for width: CGFloat in [401.5, 800, 2000, 400] {
            let other = try image(source, width: width)
            #expect(!other.rendered)
            #expect(other.image === first.image)
        }
    }

    @Test("A table at its narrowest keeps one image at any narrower width")
    func narrowestTableSharesOneImage() throws {
        let source = "| CannotBreakAnywhereAtAll\(#line) | NorCanThisOtherLongWord |\n|---|---|\n| x | y |"
        let first = try image(source, width: 200)
        #expect(first.image.size.width > 200)
        for width: CGFloat in [150, 120.25, 199] {
            let other = try image(source, width: width)
            #expect(!other.rendered)
            #expect(other.image === first.image)
        }
    }

    @Test("A table being squeezed gets a new image per width, down to its narrowest and up to its natural width")
    func squeezedTableRendersPerWidth() throws {
        let source = sentences("squeezed-\(#line)")
        let natural = try image(source, width: 5000)
        let alsoNatural = try image(source, width: 6000)
        #expect(alsoNatural.image === natural.image)

        let narrow = try image(source, width: 400)
        let wider = try image(source, width: 500)
        #expect(narrow.rendered)
        #expect(wider.rendered)
        #expect(narrow.image !== wider.image)
        #expect(narrow.image !== natural.image)
        #expect(abs(narrow.image.size.width - 400) < 1)
        #expect(abs(wider.image.size.width - 500) < 1)
        #expect(narrow.image.size.height > wider.image.size.height)
    }

    @Test("Only the last two widths of a table stay cached")
    func supersededWidthsAreEvicted() throws {
        let source = sentences("superseded-\(#line)")
        let first = try image(source, width: 400)
        let second = try image(source, width: 450)
        let third = try image(source, width: 500)
        #expect(first.rendered && second.rendered && third.rendered)

        // Going back one width (a sidebar closing again) is still free.
        let secondAgain = try image(source, width: 450)
        #expect(!secondAgain.rendered)
        #expect(secondAgain.image === second.image)
        let thirdAgain = try image(source, width: 500)
        #expect(thirdAgain.image === third.image)

        // The width before those is gone.
        let firstAgain = try image(source, width: 400)
        #expect(firstAgain.rendered)
        #expect(firstAgain.image !== first.image)
    }
}
