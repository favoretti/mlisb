//
//  FindLargeDocumentTests.swift
//  MarkdownEngineTests
//
//  Find on a large document: highlights are applied in one edit cycle, only a
//  window of them is painted, and the reported count stays exact.
//

import AppKit
import SwiftUI
import Testing
@testable import MarkdownEngine

@MainActor
@Suite("Find on large documents")
struct FindLargeDocumentTests {

    private static let resultsName = Notification.Name("findLargeDocumentTests.results")

    private func makeEditor(_ text: String) -> (NativeTextViewCoordinator, NativeTextView, NSWindow) {
        _ = NSApplication.shared
        let coordinator = NativeTextViewCoordinator(
            text: .constant(text), fontName: "SF Pro", fontSize: 16,
            isWikiLinkActive: .constant(false), onLinkClick: nil, onInlineSelectionChange: nil
        )
        coordinator.configuration.services.bus.findResults = Self.resultsName
        let tv = NativeTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        tv.isEditable = true
        tv.delegate = coordinator
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        scrollView.documentView = tv
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
            styleMask: [.borderless], backing: .buffered, defer: false
        )
        window.contentView = scrollView
        coordinator.textView = tv
        coordinator.rebuildTextStorageAndStyle(tv, from: text)
        coordinator.lastSyncedText = text
        coordinator.lastComputedStorage = text
        coordinator.previousDisplayLength = (text as NSString).length
        return (coordinator, tv, window)
    }

    /// Runs the query and returns the count the engine reported.
    @discardableResult
    private func find(_ query: String, index: Int = 0, _ coordinator: NativeTextViewCoordinator) -> Int? {
        var reported: Int?
        let token = NotificationCenter.default.addObserver(
            forName: Self.resultsName, object: nil, queue: nil
        ) { reported = $0.userInfo?["count"] as? Int }
        defer { NotificationCenter.default.removeObserver(token) }
        coordinator.handleFindQuery(Notification(
            name: Notification.Name("findQuery"), object: nil,
            userInfo: ["query": query, "currentIndex": index]
        ))
        return reported
    }

    private func highlightedCount(_ tv: NativeTextView) -> Int {
        guard let storage = tv.textStorage else { return 0 }
        var n = 0
        storage.enumerateAttribute(.findHighlight, in: NSRange(location: 0, length: storage.length)) { value, _, _ in
            if value != nil { n += 1 }
        }
        return n
    }

    /// `n` lines of "x " pairs so each `x` is its own run; separated so runs do not merge.
    private func document(matches n: Int) -> String {
        (0..<n).map { _ in "x" }.joined(separator: " ")
    }

    @Test("highlights are applied for every match and cleared again")
    func appliedAndCleared() {
        let (coordinator, tv, window) = makeEditor(document(matches: 50))
        defer { window.contentView = nil }

        #expect(find("x", coordinator) == 50)
        #expect(highlightedCount(tv) == 50)

        coordinator.handleFindClearHighlights(
            Notification(name: Notification.Name("findClearHighlights"), object: nil)
        )
        #expect(highlightedCount(tv) == 0)
    }

    @Test("beyond the cap only a window is painted, the count stays exact")
    func countExactBeyondCap() {
        let cap = NativeTextViewCoordinator.maxHighlightedFindMatches
        let total = cap + 500
        let (coordinator, tv, window) = makeEditor(document(matches: total))
        defer { window.contentView = nil }

        #expect(find("x", coordinator) == total)
        #expect(highlightedCount(tv) == cap)

        // Navigating to the last match re-windows onto it.
        #expect(find("x", index: total - 1, coordinator) == total)
        #expect(highlightedCount(tv) == cap)
        let lastLocation = (total - 1) * 2
        #expect(tv.textStorage?.attribute(.findHighlight, at: lastLocation, effectiveRange: nil) != nil)
        // ...and the first match is no longer painted.
        #expect(tv.textStorage?.attribute(.findHighlight, at: 0, effectiveRange: nil) == nil)
    }

    @Test("20,000 matches render in well under 2 seconds")
    func manyMatchesAreFast() {
        let (coordinator, tv, window) = makeEditor(document(matches: 20_000) + String(repeating: "\nfiller text line\n", count: 8_000))
        defer { window.contentView = nil }

        let start = ContinuousClock.now
        let count = find("x", coordinator)
        let elapsed = ContinuousClock.now - start

        #expect(count != nil && count! >= 20_000)
        #expect(highlightedCount(tv) == NativeTextViewCoordinator.maxHighlightedFindMatches)
        #expect(elapsed < .seconds(2), "took \(elapsed)")
    }
}
