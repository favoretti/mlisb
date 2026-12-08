//
//  MlisbEditStructureParserTests.swift
//  MarkdownEngineTests
//
//  mlisb: the incremental parser scans the whole edited line for delimiters, however long — a long
//  paragraph (its lines shown joined make one line) no longer forces a parse of the whole document.
//

import Foundation
import Testing
@testable import MarkdownEngine

@Suite("mlisb edit structure: incremental parse of long lines")
struct EditStructureParserTests {
    static let long = String(repeating: "word and more words ", count: 500)   // 10,000 characters, one line

    private func splice(_ old: String, insert: String, at: Int) -> (blocks: [Block], window: Int)? {
        let ns = NSMutableString(string: old)
        ns.insert(insert, at: at)
        let oldChars = Array(old.utf16), newChars = Array((ns as String).utf16)
        return BlockParser.incrementalParse(
            oldChars: oldChars, oldBlocks: BlockParser.computeBlocks(old), newChars: newChars, newNS: ns,
            diff: BufferDiff(changeStart: at, changeEndOld: at, changeEndNew: at + insert.utf16.count, delta: insert.utf16.count))
    }

    @Test("typing in a 10,000-character line splices")
    func longLine() throws {
        let text = "# Title\n\n\(Self.long)\n\nA second paragraph.\n\n```\ncode\n```\n"
        let buf = Array(text.utf16)
        #expect(!BlockParser.hasBlockDelimiter(buf, 5000, 5000))
        for at in [9, 5000, 9 + 10_000] {
            let spliced = try #require(splice(text, insert: "x", at: at), "edit at \(at) fell back to a full parse")
            let ns = NSMutableString(string: text)
            ns.insert("x", at: at)
            #expect(spliced.blocks == BlockParser.computeBlocks(ns as String))
        }
    }

    @Test("a joined paragraph is one line to the parser, stand-ins and all")
    func joinedParagraph() throws {
        let stored = (0..<200).map { "line \($0) of a hard-wrapped paragraph that goes on" }.joined(separator: "\n") + "\n\ntail\n"
        let shown = SoftBreaks.display(stored)
        #expect(BlockParser.computeBlocks(shown).first?.range.length == (shown as NSString).range(of: "\n").location + 1)
        #expect(shown.utf16.count > 9000)
        let spliced = try #require(splice(shown, insert: "x", at: 4500))
        let ns = NSMutableString(string: shown)
        ns.insert("x", at: 4500)
        #expect(spliced.blocks == BlockParser.computeBlocks(ns as String))
    }

    @Test("a delimiter anywhere on the line is still found, past the old 4096-step cap")
    func delimiterFarAway() {
        for delimiter in ["```", "~~~", "$$", "<!--", "-->", "</p>", "<div align=\"center\">"] {
            let head = Array((delimiter + " " + Self.long).utf16)
            #expect(BlockParser.hasBlockDelimiter(head, 9000, 9000), "\(delimiter) at the line's start")
            let tail = Array((Self.long + delimiter).utf16)
            #expect(BlockParser.hasBlockDelimiter(tail, 100, 100), "\(delimiter) at the line's end")
        }
        let rule = Array(("===\n" + Self.long).utf16)
        #expect(!BlockParser.hasBlockDelimiter(rule, 9000, 9000))   // another line
    }

    @Test("incremental parse equals full parse over long lines and edits on structural lines")
    func fuzz() {
        let templates = [Self.long, String(Self.long.prefix(5000)) + " <p align=\"center\"> " + String(Self.long.prefix(300)),
                         "```", "```swift", "~~~", "> ```js", "    ```", "- item", "text", "", "<p align=\"center\">", "</p>",
                         "<!-- c", "-->", "[ref]: /url \"T\"", "[^n]: note", "Title", "===", "Array<Payload> and <pre>"]
        let snippets = ["x", " ", "`", "~", "<", ">", "/", "p", "-", "=", "[", "]", "^", ":", "\n", "```", "</p>", "-->", "swift"]
        let seeds = ProcessInfo.processInfo.environment["MLISB_FUZZ_SEEDS"].flatMap(Int.init) ?? 6
        for seed in 1...seeds {
            GFM.fuzz(templates: templates, snippets: snippets, seed: UInt64(seed) &* 0x7F4B, steps: 150, lineEdits: true)
        }
    }
}
