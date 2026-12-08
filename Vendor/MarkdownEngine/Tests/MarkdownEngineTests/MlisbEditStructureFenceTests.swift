//
//  MlisbEditStructureFenceTests.swift
//  MarkdownEngineTests
//
//  mlisb: an edit restyles the whole document only when a fence line appears, goes, or changes what it
//  can pair with — not for a ``` in running text or an opener's info string.
//

import AppKit
import Testing
@testable import MarkdownEngine

@Suite("mlisb edit structure: fence lines")
struct EditStructureFenceLineTests {
    private func line(_ text: String) -> EditLineStructure {
        let ns = text as NSString
        return EditLineStructure.of(line: ns.lineRange(for: NSRange(location: 0, length: 0)), in: ns)
    }

    private func changes(_ before: String, _ after: String,
                         roles: (EditLineStructure.FenceRole?, EditLineStructure.FenceRole?) = (nil, nil)) -> Bool {
        EditLineStructure.changesDistantStructure(before: [line(before)], after: [line(after)], roles: roles)
    }

    @Test("only what FenceScanner takes for a fence line is one")
    func classification() {
        for text in ["```", "~~~~ info", "   ```swift", "> ```", ">> ~~~", "    ```", "\t```", "``` \n"] {
            #expect(line(text).fence != nil, "\(text.debugDescription)")
        }
        for text in ["use ``` here", "x```", "``", "``` a`b", "- ```", ">     ```", "~~ ~", "text ~~~"] {
            #expect(line(text).isInert, "\(text.debugDescription)")
        }
        #expect(line("```").fence?.bare == true)
        #expect(line("``` ").fence?.bare == true)
        #expect(line("```swift").fence?.bare == false)
    }

    @Test("an info string edit keeps the pairing; a change to the fence itself does not")
    func comparison() {
        #expect(!changes("```sw", "```swi"))
        #expect(!changes("~~~ a", "~~~ a b"))
        #expect(!changes("use ``` here", "use ``` there"))
        #expect(changes("``", "```"))                 // the third backtick
        #expect(changes("```", "``"))                 // a fence character deleted
        #expect(changes("```swift", "````swift"))     // length
        #expect(changes("```swift", " ```swift"))     // indent
        #expect(changes("```swift", "> ```swift"))
        #expect(changes("```swift", "~~~swift"))
        #expect(changes("```sw", "```sw`"))           // a backtick in the info string: no longer a fence
        #expect(changes("```sw`", "```sw"))
    }

    @Test("an info string that appears or goes is safe only where the line could not close a fence")
    func bareness() {
        #expect(changes("```", "```s"))                                   // place unknown
        #expect(!changes("```", "```s", roles: (.opener, .opener)))
        #expect(!changes("```s", "```", roles: (.opener, .opener)))
        #expect(!changes("```", "```s", roles: (.outside, .outside)))
        #expect(changes("```", "```s", roles: (.interior, .interior)))    // it was the closer
        #expect(changes("```s", "```", roles: (.outside, .interior)))     // it became one
        #expect(changes("```s", "```", roles: (.opener, .interior)))
        #expect(changes("```", "````s", roles: (.opener, .opener)))
    }

    @Test("lines added or removed: any fence line in the window counts")
    func lineCount() {
        let fence = line("```swift"), text = line("text")
        #expect(EditLineStructure.changesDistantStructure(before: [fence], after: [fence, text]))
        #expect(EditLineStructure.changesDistantStructure(before: [text, fence], after: [text]))
        #expect(EditLineStructure.changesDistantStructure(before: nil, after: [fence]))
        #expect(!EditLineStructure.changesDistantStructure(before: [text], after: [text, text]))
        #expect(!EditLineStructure.changesDistantStructure(before: nil, after: [text]))
    }

    @Test("the window takes in the line the edit's end falls on")
    func window() {
        // Deleting ` abc\n` moves the fence line up into `x`: the fence line is part of the window.
        let ns = "x abc\n```\ncode\n```\n" as NSString
        let before = EditLineStructure.window(in: ns, around: NSRange(location: 1, length: 5))
        #expect(before.count == 2 && before[1].fence != nil)
        // An insertion that ends in a line break: the text after it starts a new line.
        let split = "```js\n~~~\n" as NSString
        let after = EditLineStructure.window(in: split, around: NSRange(location: 5, length: 1))
        #expect(after.count == 2 && after[1].fence != nil)
        // Typing at the end of a line stays on that line.
        #expect(EditLineStructure.window(in: ns, around: NSRange(location: 5, length: 0)).count == 1)
    }
}

@MainActor
@Suite("mlisb edit structure: fences in the editor", .serialized)
struct EditStructureFenceEditorTests {
    @Test("typing an opener's language restyles its block, not the document")
    func infoString() async throws {
        let (tv, c) = try await EditStructure.stage("intro\n\n```\nlet a = 1\n```\n\ntail paragraph\n")
        let at = EditStructure.location(of: "```", in: tv, end: true)
        #expect(EditStructure.type("swift", tv, c, at: at) == [false, false, false, false, false])
        #expect(tv.string.contains("```swift\nlet a = 1\n```"))
        // The block took the language's colour (the comparison with a full restyle is in `type`).
        let code = EditStructure.location(of: "let a", in: tv)
        let tint = EditStructure.LanguageTint().highlight(code: "x", language: "swift")?
            .attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
        #expect((tv.textStorage?.attribute(.foregroundColor, at: code, effectiveRange: nil) as? NSColor) == tint)
        // Deleting it again, down to the bare fence.
        for _ in 0..<5 {
            let end = EditStructure.location(of: "\nlet a", in: tv)
            #expect(!EditStructure.edit(tv, c, at: end - 1, remove: 1, insert: ""))
        }
        #expect(tv.string.contains("\n```\nlet a = 1\n```"))
    }

    @Test("an opener with no closer yet: its language is ordinary typing")
    func unclosedOpener() async throws {
        let (tv, c) = try await EditStructure.stage("intro\n\n```\n\nmore text\n")
        let at = EditStructure.location(of: "```", in: tv, end: true)
        #expect(EditStructure.type("js", tv, c, at: at) == [false, false])
    }

    @Test("a fence that appears, goes or changes still restyles the document")
    func truePositives() async throws {
        let (tv, c) = try await EditStructure.stage("intro\n\n``\n\nlet a = 1\n```\n\nsome `code` here\n\ntail\n")
        // The third backtick makes the block.
        var at = EditStructure.location(of: "``\n\n", in: tv) + 2
        #expect(EditStructure.edit(tv, c, at: at, insert: "`"))
        try #require(tv.string.hasPrefix("intro\n\n```\n\nlet a = 1\n```\n"), "\(tv.string.debugDescription)")
        // A fourth changes what closes it.
        #expect(EditStructure.edit(tv, c, at: at + 1, insert: "`"))
        #expect(EditStructure.edit(tv, c, at: at + 1, remove: 1, insert: ""))
        // A language, then a backtick in it: the line is no fence any more.
        at = EditStructure.location(of: "```", in: tv, end: true)
        #expect(EditStructure.type("sw", tv, c, at: at) == [false, false])
        #expect(EditStructure.edit(tv, c, at: at + 2, insert: "`"))
        try #require(tv.string.hasPrefix("intro\n\n```sw`\n\nlet a = 1\n```\n"))
        #expect(EditStructure.edit(tv, c, at: at + 2, remove: 1, insert: ""))
        // Text after the closer: it closes nothing.
        at = EditStructure.location(of: "1\n```", in: tv, end: true)
        #expect(EditStructure.edit(tv, c, at: at, insert: "x"))
        #expect(EditStructure.edit(tv, c, at: at, remove: 1, insert: ""))
        // A fence character deleted.
        #expect(EditStructure.edit(tv, c, at: at - 1, remove: 1, insert: ""))
    }

    @Test("backticks in running text and a paragraph beside a fence are ordinary typing")
    func falsePositives() async throws {
        let (tv, c) = try await EditStructure.stage(
            "open a block with ``` and close it\n\nfirst line\nsecond line\n```swift\nlet a = 1\n```\nafter\n")
        try #require(tv.string.contains("first line\u{2005}second line\n"))
        #expect(EditStructure.type("ab", tv, c, at: EditStructure.location(of: " and close", in: tv)) == [false, false])
        #expect(EditStructure.type("ab", tv, c, at: EditStructure.location(of: "second", in: tv)) == [false, false])
        #expect(EditStructure.type("ab", tv, c, at: EditStructure.location(of: "second line", in: tv, end: true)) == [false, false])
        #expect(EditStructure.type("ab", tv, c, at: EditStructure.location(of: "let a", in: tv)) == [false, false])
        #expect(EditStructure.type("ab", tv, c, at: EditStructure.location(of: "after", in: tv)) == [false, false])
    }
}
