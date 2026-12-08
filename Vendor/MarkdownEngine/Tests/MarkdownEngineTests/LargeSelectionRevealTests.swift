//
//  LargeSelectionRevealTests.swift
//  MarkdownEngineTests
//
//  A selection longer than `largeSelectionLength` reveals syntax only in the
//  paragraph at its end, so Select All restyles O(paragraph), not O(document).
//

import AppKit
import SwiftUI
import Testing
@testable import MarkdownEngine

@MainActor
@Suite("Large selections reveal only at their end")
struct LargeSelectionRevealTests {

    private func makeEditor(_ text: String) -> (NativeTextViewCoordinator, NativeTextView) {
        _ = NSApplication.shared
        let coordinator = NativeTextViewCoordinator(
            text: .constant(text), fontName: "SF Pro", fontSize: 16,
            isWikiLinkActive: .constant(false), onLinkClick: nil, onInlineSelectionChange: nil
        )
        let tv = NativeTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        tv.isEditable = true
        tv.delegate = coordinator
        coordinator.textView = tv
        coordinator.rebuildTextStorageAndStyle(tv, from: text)
        coordinator.lastSyncedText = text
        coordinator.lastComputedStorage = text
        coordinator.previousDisplayLength = (text as NSString).length
        return (coordinator, tv)
    }

    private static func tasks(_ count: Int) -> String {
        (0..<count).map { "- [ ] task number \($0) with enough words to pad the line out\n" }.joined()
    }

    /// Hanging indent of a task line: wider while its `- [ ] ` syntax is revealed.
    private func headIndent(of line: Int, in tv: NativeTextView) -> CGFloat {
        let ns = tv.string as NSString
        var loc = 0
        for _ in 0..<line { loc = NSMaxRange(ns.paragraphRange(for: NSRange(location: loc, length: 0))) }
        let style = tv.textStorage?.attribute(.paragraphStyle, at: loc, effectiveRange: nil) as? NSParagraphStyle
        return style?.headIndent ?? -1
    }

    @Test("Select All over the threshold hides the middle and reveals the end; collapsing restores")
    func selectAllLarge() {
        let count = 600
        let doc = Self.tasks(count)
        let length = (doc as NSString).length
        #expect(length > MarkdownDetection.largeSelectionLength)
        let (_, tv) = makeEditor(doc)
        tv.setSelectedRange(NSRange(location: 0, length: 0))
        let hiddenWidth = headIndent(of: count / 2, in: tv)
        #expect(headIndent(of: 0, in: tv) > hiddenWidth)

        tv.setSelectedRange(NSRange(location: 0, length: length))
        #expect(headIndent(of: count / 2, in: tv) == hiddenWidth)
        #expect(headIndent(of: count - 1, in: tv) > hiddenWidth)
        #expect(headIndent(of: 0, in: tv) == hiddenWidth)

        tv.setSelectedRange(NSRange(location: 0, length: 0))
        #expect(headIndent(of: count - 1, in: tv) == hiddenWidth)
        #expect(headIndent(of: 0, in: tv) > hiddenWidth)
    }

    @Test("Select All restyles a bounded number of paragraphs")
    func boundedCandidates() {
        let doc = Self.tasks(600)
        let (coord, tv) = makeEditor(doc)
        tv.setSelectedRange(NSRange(location: 0, length: (doc as NSString).length))
        #expect(coord.selectionRestyleCandidateCount > 0)
        #expect(coord.selectionRestyleCandidateCount <= 8)

        tv.setSelectedRange(NSRange(location: 0, length: 0))
        #expect(coord.selectionRestyleCandidateCount <= 8)
    }

    @Test("A selection under the threshold reveals every task it covers")
    func smallSelectionRevealsAll() {
        let count = 100
        let doc = Self.tasks(count)
        let length = (doc as NSString).length
        #expect(length < MarkdownDetection.largeSelectionLength)
        let (_, tv) = makeEditor(doc)
        tv.setSelectedRange(NSRange(location: length, length: 0))
        let hiddenWidth = headIndent(of: count / 2, in: tv)
        tv.setSelectedRange(NSRange(location: 0, length: length))
        #expect(headIndent(of: count / 2, in: tv) > hiddenWidth)
    }

    @Test("revealRange leaves small selections alone and maps large ones to the last paragraph")
    func revealRangeRule() {
        let ns = String(repeating: "abcdefghi\n", count: 3000) as NSString
        let small = NSRange(location: 5, length: 100)
        #expect(MarkdownDetection.revealRange(for: small, in: ns) == small)
        let reveal = MarkdownDetection.revealRange(for: NSRange(location: 0, length: ns.length), in: ns)
        #expect(reveal == NSRange(location: ns.length - 10, length: 10))
    }
}
