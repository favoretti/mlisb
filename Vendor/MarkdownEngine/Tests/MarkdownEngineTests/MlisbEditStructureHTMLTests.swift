//
//  MlisbEditStructureHTMLTests.swift
//  MarkdownEngineTests
//
//  mlisb: only the tags GFMHTML pairs across lines — `<!--` / `-->` and `<p>` / `<div>` containers,
//  where it reads them — make an edit restyle the whole document, and only when the edit changes them.
//

import AppKit
import Testing
@testable import MarkdownEngine

@Suite("mlisb edit structure: HTML lines")
struct EditStructureHTMLLineTests {
    private func line(_ text: String) -> EditLineStructure {
        let ns = text as NSString
        return EditLineStructure.of(line: ns.lineRange(for: NSRange(location: 0, length: 0)), in: ns)
    }

    private func changes(_ before: String, _ after: String) -> Bool {
        EditLineStructure.changesDistantStructure(before: [line(before)], after: [line(after)])
    }

    @Test("tags that are not a p or div container, or sit where GFMHTML does not read them, are text")
    func inert() {
        for text in ["<pre>code</pre>", "<path d=\"M0 0\"/>", "let a: Array<Payload> = []", "func f<P: Protocol>(_ p: P)",
                     "<p>", "<div>", "<p class=\"x\">", "text <p align=\"center\"> more", "a </p> b", "<details>",
                     "<p align=\"middle\">", "text <!-- not at the start", "<p align=\"center\"", "<division>"] {
            #expect(line(text).isInert, "\(text.debugDescription)")
        }
    }

    @Test("containers and comments, as GFMHTML reads them")
    func structural() {
        #expect(line("<p align=\"center\">").htmlLead == .init(name: "p", closing: false, align: "center", blockIndent: true,
                                                               blankAfter: true, closedOnLine: false))
        #expect(line("  <DIV ALIGN=Right>x</div> ").htmlLead == .init(name: "div", closing: false, align: "right", blockIndent: true,
                                                                      blankAfter: false, closedOnLine: true))
        #expect(line("     <p align=\"center\">").htmlLead?.blockIndent == false)
        #expect(line("</p>").htmlLead?.closing == true)
        #expect(line("</p>").htmlClosers == ["p"])
        #expect(line("some text</div>  ").htmlClosers == ["div"])
        #expect(line("<p>text</p>").htmlClosers == ["p"])
        #expect(line("<!-- c").opensComment && !line("<!-- c").closesComment)
        #expect(line("   <!-- c -->").closesOwnComment)
        #expect(line("<!-->").closesComment && !line("<!-->").closesOwnComment)
        #expect(!line("    <!-- c").opensComment)
        #expect(line("an arrow --> here").closesComment)
    }

    @Test("an edit that keeps the line's tags as they were keeps the pairing")
    func comparison() {
        #expect(!changes("<p align=\"center\">Title</p>", "<p align=\"center\">Titles</p>"))
        #expect(!changes("some text</div>", "some more text</div>"))
        #expect(!changes("that goes on -->", "that went on -->"))
        #expect(!changes("<!-- a comment", "<!-- a note"))
        #expect(!changes("an arrow --> here", "an arrow --> there"))
        #expect(!changes("<p>text</p>", "<p>texts</p>"))
        #expect(changes("<p align=\"center\"", "<p align=\"center\">"))            // the tag completes
        #expect(changes("<p align=\"center\">", "<p align=\"right\">"))
        #expect(changes("<p align=\"center\">", "<p align=\"center\">x"))          // no longer opens a container
        #expect(changes("<p align=\"center\">x</p>", "<p align=\"center\">x</p>y"))
        #expect(changes("text</p>", "text</p>x"))                                  // no longer ends the line
        #expect(changes("text</p", "text</p>"))
        #expect(changes("text</p>", "text</div>"))
        #expect(changes("<!-- c", " <!-- c") == false)
        #expect(changes("   <!-- c", "    <!-- c"))                                // indented out of a block
        #expect(changes("<!-- c --", "<!-- c -->"))
        #expect(changes("a --> b", "a -> b"))
        #expect(changes("<!-- -->", "<!-->"))
    }

    @Test("the parser's delimiter test asks for a p or div tag name")
    func parserDelimiter() {
        func delimiter(_ text: String) -> Bool {
            let buf = Array(text.utf16)
            return BlockParser.hasBlockDelimiter(buf, 0, buf.count)
        }
        for text in ["<pre>", "</pre>", "<path>", "Array<Payload>", "<Double>", "<details>", "<dl>", "<P: Protocol>", "<divx>", "<p1>", "<p-x>"] {
            #expect(!delimiter(text), "\(text.debugDescription)")
        }
        for text in ["<p>", "<P align=\"center\">", "</p>", "<div>", "</DIV>", "<p", "</div", "<div\t", "<!--", "-->", "<p/>"] {
            #expect(delimiter(text), "\(text.debugDescription)")
        }
    }
}

@MainActor
@Suite("mlisb edit structure: HTML in the editor", .serialized)
struct EditStructureHTMLEditorTests {
    @Test("angle brackets in running text are ordinary typing")
    func falsePositives() async throws {
        let (tv, c) = try await EditStructure.stage(
            "A value of type Array<Payload> or <pre>x</pre>,\nand a line with <p in the middle\nand func f<P: Protocol>() here.\n\n<p align=\"center\">Title</p>\n\ntail\n")
        try #require(tv.string.contains("</pre>,\u{2005}and a line"))
        for needle in ["Array<Payload>", " in the middle", "Protocol", " here."] {
            #expect(EditStructure.type("ab", tv, c, at: EditStructure.location(of: needle, in: tv)) == [false, false], "\(needle)")
        }
    }

    @Test("typing inside a container or a comment keeps its tags, and the scoped restyle")
    func containerText() async throws {
        let (tv, c) = try await EditStructure.stage(
            "intro\n\n<p align=\"center\">Title</p>\n\n<div align=\"right\">\nseveral lines\nof content</div>\n\n<!-- a comment\nthat goes on -->\n\nan arrow --> in text\n\ntail\n")
        for needle in ["Title", "several", "content", " comment", "goes on", " in text"] {
            #expect(EditStructure.type("ab", tv, c, at: EditStructure.location(of: needle, in: tv)) == [false, false], "\(needle)")
        }
    }

    @Test("a tag that appears, goes or changes still restyles the document")
    func truePositives() async throws {
        let (tv, c) = try await EditStructure.stage(
            "intro\n\n<p align=\"center\"\nseveral lines\nof content</p>\n\n<!-- a comment\nthat goes on\n\ntail\n")
        // The `>` that completes the opener makes the container.
        var at = EditStructure.location(of: "\"center\"", in: tv, end: true)
        #expect(EditStructure.edit(tv, c, at: at, insert: ">"))
        let align = (tv.textStorage?.attribute(.paragraphStyle, at: EditStructure.location(of: "several", in: tv),
                                               effectiveRange: nil) as? NSParagraphStyle)?.alignment
        #expect(align == .center)
        // Text after the opener: it opens nothing.
        #expect(EditStructure.edit(tv, c, at: at + 1, insert: "x"))
        #expect(EditStructure.edit(tv, c, at: at + 1, remove: 1, insert: ""))
        // Text after the closer, and the closer cut short.
        at = EditStructure.location(of: "content</p>", in: tv, end: true)
        #expect(EditStructure.edit(tv, c, at: at, insert: "x"))
        #expect(EditStructure.edit(tv, c, at: at, remove: 1, insert: ""))
        #expect(EditStructure.edit(tv, c, at: at - 1, remove: 1, insert: ""))
        // A pasted closer ends the comment (typed, `->` turns into an arrow).
        at = EditStructure.location(of: "goes on", in: tv, end: true)
        #expect(EditStructure.edit(tv, c, at: at, insert: " -->"))
        #expect(EditStructure.edit(tv, c, at: at + 3, remove: 1, insert: ""))
    }
}
