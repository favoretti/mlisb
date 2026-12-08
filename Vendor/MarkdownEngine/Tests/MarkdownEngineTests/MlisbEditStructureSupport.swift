//
//  MlisbEditStructureSupport.swift
//  MarkdownEngineTests
//
//  mlisb: a hosted editor whose every edit is checked against a restyle of the whole document, for the
//  suites that narrow when a keystroke takes that path (`MlisbEditStructure*Tests`).
//

import AppKit
import SwiftUI
import Testing
@testable import MarkdownEngine

@MainActor
enum EditStructure {
    final class Model: ObservableObject {
        @Published var text: String
        init(_ text: String) { self.text = text }
    }

    /// Colours a block's code by its language, so a stale block shows after an info-string edit.
    struct LanguageTint: SyntaxHighlighter {
        func codeFont(size: CGFloat) -> NSFont { .monospacedSystemFont(ofSize: size, weight: .regular) }
        func backgroundColor() -> NSColor { NSColor.textBackgroundColor.withAlphaComponent(0) }
        var appearanceDidChangeNotification: Notification.Name? { nil }
        func highlight(code: String, language: String?) -> NSAttributedString? {
            guard let language else { return nil }
            let hue = CGFloat(language.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 360 }) / 360
            return NSAttributedString(string: code, attributes: [
                .foregroundColor: NSColor(calibratedHue: hue, saturation: 0.8, brightness: 0.6, alpha: 1)])
        }
    }

    private struct Host: View {
        @ObservedObject var model: Model
        var body: some View {
            var config = MarkdownEditorConfiguration.default
            config.services = MarkdownEditorServices(syntaxHighlighter: LanguageTint())
            return NativeTextViewWrapper(text: $model.text, configuration: config)
        }
    }

    private static var windows: [NSWindow] = []

    private static func findScrollView(_ root: NSView) -> NSScrollView? {
        if let sv = root as? NSScrollView, sv.nativeTextView != nil { return sv }
        for sub in root.subviews { if let f = findScrollView(sub) { return f } }
        return nil
    }

    static func spin(_ seconds: TimeInterval) async {
        let deadline = Date(timeIntervalSinceNow: seconds)
        while Date() < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
    }

    static func stage(_ text: String) async throws -> (NativeTextView, NativeTextViewCoordinator) {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: 900, height: 500),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Host(model: Model(text)))
        window.orderFrontRegardless()
        windows.append(window)
        await spin(0.4)
        let sv = try #require(findScrollView(window.contentView!))
        let tv = try #require(sv.nativeTextView)
        return (tv, try #require(tv.delegate as? NativeTextViewCoordinator))
    }

    /// Where the storage differs from a restyle of the whole document, nil when it does not.
    /// Leaves the fully restyled storage behind, so each edit is judged on its own.
    /// Differences inside `ignoring` are passed over.
    static func staleStyling(_ tv: NativeTextView, _ c: NativeTextViewCoordinator, ignoring: [NSRange] = []) -> String? {
        guard let storage = tv.textStorage else { return "no storage" }
        let scoped = NSAttributedString(attributedString: storage)
        c.restyleParagraphs([NSRange(location: 0, length: storage.length)], in: tv)
        let full = NSAttributedString(attributedString: storage)
        guard !scoped.isEqual(to: full) else { return nil }
        guard scoped.length == full.length else { return "lengths differ" }
        let ns = full.string as NSString
        for i in 0..<full.length where !ignoring.contains(where: { NSLocationInRange(i, $0) }) {
            let a = scoped.attributes(at: i, effectiveRange: nil), b = full.attributes(at: i, effectiveRange: nil)
            guard !NSDictionary(dictionary: a).isEqual(to: b) else { continue }
            let keys = Set(a.keys).union(b.keys).filter { key in
                !((a[key] as AnyObject?)?.isEqual(b[key]) ?? (b[key] == nil))
            }
            let line = ns.substring(with: ns.lineRange(for: NSRange(location: i, length: 0)))
            return "at \(i) in \(line.debugDescription): \(keys.map(\.rawValue).sorted())"
        }
        return nil
    }

    /// The blocks an edit touched, in the text after it: what ordinary typing may leave stale when an
    /// inline span crosses real line breaks (as it always could). Fenced blocks are never passed over.
    static func touchedBlocks(before: NSString, after: NSString, at: Int, remove: Int) -> [NSRange] {
        let old = BlockParser.computeBlocks(before as String)
        let lo = old.last { $0.range.location <= at }?.range.location ?? 0
        let hi = (old.first { NSMaxRange($0.range) >= at + remove }.map { NSMaxRange($0.range) } ?? before.length)
            + after.length - before.length
        return BlockParser.computeBlocks(after as String)
            .filter { $0.kind != .fencedCode && $0.range.location <= hi && NSMaxRange($0.range) >= lo }
            .map(\.range)
    }

    /// Puts the caret where the next edit goes, as when typing, and restyles everything, so that what a
    /// caret move leaves behind is not counted against the edit.
    static func placeCaret(_ tv: NativeTextView, _ c: NativeTextViewCoordinator, _ range: NSRange) {
        tv.setSelectedRange(range)
        c.restyleParagraphs([NSRange(location: 0, length: (tv.string as NSString).length)], in: tv)
    }

    /// Replaces `remove` characters at `at` with `insert`, as typing does. Returns whether the edit
    /// restyled the whole document; records an issue when the scoped restyle left stale styling.
    @discardableResult
    static func edit(_ tv: NativeTextView, _ c: NativeTextViewCoordinator, at: Int, remove: Int = 0, insert: String,
                     _ comment: String = "", sourceLocation: SourceLocation = #_sourceLocation) -> Bool {
        // The caret is where the edit is, as when typing.
        placeCaret(tv, c, NSRange(location: at, length: remove))
        tv.insertText(insert, replacementRange: NSRange(location: at, length: remove))
        let full = c.lastRestyleWasFullDocument
        let stale = staleStyling(tv, c)
        #expect(stale == nil, "\(comment) at \(at) -\(remove) +\(insert.debugDescription) (full restyle: \(full))",
                sourceLocation: sourceLocation)
        return full
    }

    /// Types `text` one character at a time starting at `at`; whether each keystroke restyled everything.
    static func type(_ text: String, _ tv: NativeTextView, _ c: NativeTextViewCoordinator, at: Int,
                     sourceLocation: SourceLocation = #_sourceLocation) -> [Bool] {
        var at = at
        return text.map { ch in
            let full = edit(tv, c, at: at, insert: String(ch), sourceLocation: sourceLocation)
            at += String(ch).utf16.count
            return full
        }
    }

    static func location(of needle: String, in tv: NativeTextView, end: Bool = false) -> Int {
        let r = (tv.string as NSString).range(of: needle)
        return end ? NSMaxRange(r) : r.location
    }

    /// The substring triggers this work replaced: whether the line(s) of `range` would have forced a full restyle.
    static func legacyTrigger(_ text: NSString, _ range: NSRange) -> Bool {
        guard NSMaxRange(range) <= text.length else { return false }
        let window = text.lineRange(for: range)
        let s = text.substring(with: window)
        if s.contains("```") || s.contains("~~~") { return true }
        var rule = false
        s.enumerateLines { line, stop in if BlockParser.isSetextUnderline(line) { rule = true; stop = true } }
        let lowered = s.lowercased()
        if rule || ["<!--", "-->", "<p", "<div", "</p", "</div"].contains(where: { lowered.contains($0) }) { return true }
        var loc = window.location
        while loc < NSMaxRange(window) {
            let line = text.lineRange(for: NSRange(location: loc, length: 0))
            if ReferenceTable.linkDefinition(in: text, line: line) != nil || ReferenceTable.footnoteMarker(in: text, line: line) != nil { return true }
            loc = NSMaxRange(line)
        }
        return false
    }
}
