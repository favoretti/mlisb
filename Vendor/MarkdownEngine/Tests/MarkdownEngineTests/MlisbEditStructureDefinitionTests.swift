//
//  MlisbEditStructureDefinitionTests.swift
//  MarkdownEngineTests
//
//  mlisb: a definition line restyles the whole document when what its uses read changes — the label,
//  destination or title of a link definition, the id of a footnote — or when it starts or stops being
//  a definition. A footnote's text is ordinary typing.
//

import AppKit
import Testing
@testable import MarkdownEngine

@Suite("mlisb edit structure: definition lines")
struct EditStructureDefinitionLineTests {
    private func line(_ text: String) -> EditLineStructure {
        let ns = text as NSString
        return EditLineStructure.of(line: ns.lineRange(for: NSRange(location: 0, length: 0)), in: ns)
    }

    private func changes(_ before: String, _ after: String) -> Bool {
        EditLineStructure.changesDistantStructure(before: [line(before)], after: [line(after)])
    }

    @Test("what the uses of a label read")
    func comparison() {
        #expect(!changes("[^n]: The text", "[^n]: The texts"))
        #expect(!changes("[^n]: ", "[^n]: T"))
        #expect(!changes("[^N]: a", "[^n]: a"))                      // ids match case-insensitively
        #expect(!changes("[ref]: /url", "[ref]: /url "))
        #expect(!changes("[ref]: /url \"T\"", "[ref]: /url  \"T\""))
        #expect(changes("[^n]: text", "[^m]: text"))
        #expect(changes("[^n] text", "[^n]: text"))                  // the colon makes the definition
        #expect(changes("[^n]: text", "^n]: text"))
        #expect(changes("[ref]: /url", "[ref]: /urls"))
        #expect(changes("[ref]: /url", "[ref]: /url \"T\""))
        #expect(changes("[ref]: /url \"T\"", "[ref]: /url \"Tx\""))
        #expect(changes("[ref]: /url", "[reg]: /url"))
        #expect(changes("[ref]: /url \"T\"", "[ref]: /url \"T\"x"))  // no longer a definition
        #expect(changes("[ref]: /url", "[^ref]: /url"))              // a link definition becomes a footnote
    }

    @Test("a definition-shaped line below the edit: whether it is a definition block")
    func below() {
        func state(_ text: String, edit: Int) -> EditLineStructure.DefinitionBelow {
            EditLineStructure.definitionBelow(in: text as NSString, around: NSRange(location: edit, length: 0),
                                              blocks: BlockParser.computeBlocks(text))
        }
        #expect(state("\n[^n]: note\n", edit: 0) == .definition)
        #expect(state("x\n[^n]: note\n", edit: 1) == .absorbed)
        #expect(state("x\n[ref]: /url\n", edit: 1) == .absorbed)
        #expect(state("# x\n[ref]: /url\n", edit: 1) == .definition)
        #expect(state("x\nplain\n", edit: 1) == .none)
        #expect(state("x", edit: 1) == .none)
        #expect(EditLineStructure.definitionBelowChanged(before: .definition, after: .absorbed))
        #expect(EditLineStructure.definitionBelowChanged(before: nil, after: .definition))
        #expect(!EditLineStructure.definitionBelowChanged(before: .absorbed, after: .absorbed))
        #expect(!EditLineStructure.definitionBelowChanged(before: nil, after: .none))
    }
}

@MainActor
@Suite("mlisb edit structure: definitions in the editor", .serialized)
struct EditStructureDefinitionEditorTests {
    static let document = "A use of [ref] and a footnote[^n].\n\nmore text\n\n[ref]: https://example.com\n\n[^n]: The note\n"

    private func target(_ tv: NativeTextView) -> String? {
        tv.textStorage?.attribute(.gfmLinkTarget, at: EditStructure.location(of: "ref", in: tv), effectiveRange: nil) as? String
    }

    private func isFootnote(_ tv: NativeTextView) -> Bool {
        tv.textStorage?.attribute(.gfmFootnoteID, at: EditStructure.location(of: "[^n]", in: tv) + 2, effectiveRange: nil) != nil
    }

    @Test("a footnote's text is ordinary typing")
    func footnoteText() async throws {
        let (tv, c) = try await EditStructure.stage(Self.document)
        let at = EditStructure.location(of: "The note", in: tv, end: true)
        #expect(EditStructure.type(" grows", tv, c, at: at) == [false, false, false, false, false, false])
        #expect(EditStructure.type("ab", tv, c, at: EditStructure.location(of: "The note", in: tv)) == [false, false])
        #expect(isFootnote(tv))
    }

    @Test("a footnote definition that appears, goes or is renamed restyles its uses")
    func footnoteMarker() async throws {
        let (tv, c) = try await EditStructure.stage(Self.document)
        try #require(isFootnote(tv))
        let colon = EditStructure.location(of: "[^n]: The", in: tv) + 4
        #expect(EditStructure.edit(tv, c, at: colon, remove: 1, insert: ""))
        #expect(!isFootnote(tv))
        #expect(EditStructure.edit(tv, c, at: colon, insert: ":"))
        #expect(isFootnote(tv))
        #expect(EditStructure.edit(tv, c, at: colon - 1, insert: "x"))   // [^nx]:
        #expect(!isFootnote(tv))
    }

    @Test("a link definition's destination restyles its uses; a trailing space does not")
    func linkDefinition() async throws {
        let (tv, c) = try await EditStructure.stage(Self.document)
        try #require(target(tv) == "https://example.com")
        let end = EditStructure.location(of: "https://example.com", in: tv, end: true)
        #expect(EditStructure.type("/a", tv, c, at: end) == [true, true])
        #expect(target(tv) == "https://example.com/a")
        #expect(!EditStructure.edit(tv, c, at: end + 2, insert: " "))
        #expect(EditStructure.edit(tv, c, at: end + 3, insert: "x"))     // a title needs its quotes: no definition
        #expect(target(tv) == nil)
    }

    @Test("text typed on the line above a definition absorbs it")
    func lineAbove() async throws {
        let (tv, c) = try await EditStructure.stage("A footnote[^n].\n\n\n[^n]: The note\n")
        try #require(isFootnote(tv))
        let blank = EditStructure.location(of: "\n[^n]: The", in: tv)
        #expect(EditStructure.edit(tv, c, at: blank, insert: "x"))
        #expect(!isFootnote(tv))
        #expect(!EditStructure.edit(tv, c, at: blank + 1, insert: "y"))
        #expect(EditStructure.edit(tv, c, at: blank, remove: 2, insert: ""))
        #expect(isFootnote(tv))
    }
}
