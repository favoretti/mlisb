//
//  MlisbLayoutWorkTests.swift
//  MarkdownEngineTests
//
//  How much whole-document work an open, an external reload and a scroll cost,
//  counted through seams on the text view and the coordinator.
//

import AppKit
import SwiftUI
import Testing
@testable import MarkdownEngine

@MainActor
enum LayoutWorkHost {
    final class Model: ObservableObject {
        @Published var text: String
        init(_ text: String) { self.text = text }
    }

    struct Host: View {
        @ObservedObject var model: Model
        var body: some View {
            // The app's shape: side insets, room beside the column, no reading width.
            var config = MarkdownEditorConfiguration.default
            config.textInsets = TextInsets(horizontal: 60, vertical: 12)
            config.wideTableOverflow = 40
            config.services.syntaxHighlighter = NotifyingHighlighter()
            return NativeTextViewWrapper(text: $model.text, configuration: config)
        }
    }

    /// Like the app's highlighter, it has an appearance notification, which the text view posts
    /// when SwiftUI adopts it.
    struct NotifyingHighlighter: SyntaxHighlighter {
        static let appearance = Notification.Name("mlisb.layoutwork.appearance")
        func codeFont(size: CGFloat) -> NSFont { NSFont.monospacedSystemFont(ofSize: size, weight: .regular) }
        func backgroundColor() -> NSColor { NSColor.textBackgroundColor.withAlphaComponent(0) }
        func highlight(code: String, language: String?) -> NSAttributedString? { nil }
        var appearanceDidChangeNotification: Notification.Name? { Self.appearance }
    }

    static var windows: [NSWindow] = []

    static func findScrollView(_ root: NSView) -> NSScrollView? {
        if let sv = root as? NSScrollView, sv.nativeTextView != nil { return sv }
        for sub in root.subviews { if let found = findScrollView(sub) { return found } }
        return nil
    }

    static func spin(_ seconds: TimeInterval) async {
        let deadline = Date(timeIntervalSinceNow: seconds)
        while Date() < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
    }

    static func stage(_ model: Model) async throws -> (NSWindow, ClampedScrollView, NativeTextView, NativeTextViewCoordinator) {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: 900, height: 600),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Host(model: model))
        window.orderFrontRegardless()
        windows.append(window)
        await spin(0.5)
        let sv = try #require(findScrollView(window.contentView!) as? ClampedScrollView)
        let tv = try #require(sv.nativeTextView)
        return (window, sv, tv, try #require(tv.delegate as? NativeTextViewCoordinator))
    }

    /// Headings, prose, lists, a fence and a table now and then.
    static func document(sections: Int) -> String {
        var out = ""
        for i in 0..<sections {
            out += "## Section \(i)\n\nParagraph \(i) with *some emphasis*, a `code span` and **bold words** that runs on for a while so it wraps across a couple of lines in the editor window.\n\n"
            out += "- item one \(i)\n- item two with [a link](https://example.com/\(i))\n- item three\n\n"
            if i % 4 == 0 { out += "```swift\nlet x = \(i)\nprint(x)\n```\n\n" }
            if i % 6 == 0 { out += "| a | b | c |\n|---|---|---|\n| \(i) | two | three |\n| four | five | six |\n\n" }
        }
        return out
    }

    /// The height a full layout of the whole document measures now.
    static func fullMeasure(_ tv: NativeTextView) -> CGFloat {
        let lineHeight = layoutBridgeDefaultLineHeight(for: tv.baseFont, using: tv.layoutBridge)
        return tv.measuredBaseContentHeight(minimumHeight: lineHeight, forceFullLayout: true)
    }
}

@MainActor
@Suite("mlisb layout work: external reload", .serialized)
struct MlisbReloadLayoutWorkTests {
    @Test("a reload lays the document out for the rebuild and its measure, and no more")
    func reloadLayoutCount() async throws {
        let doc = LayoutWorkHost.document(sections: 120)
        let model = LayoutWorkHost.Model(doc)
        let (window, sv, tv, _) = try await LayoutWorkHost.stage(model)
        #expect(sv.contentView.bounds.width > 0)

        // Taller: the frame height changes, and its echo must not lay out again.
        var before = tv.fullLayoutPassCount
        let heightBefore = tv.baseContentHeight
        model.text = String(repeating: "added line\n\n", count: 40) + doc
        await LayoutWorkHost.spin(0.4)
        window.displayIfNeeded()
        await LayoutWorkHost.spin(0.2)
        #expect(tv.string.hasPrefix("added line"))
        #expect(tv.fullLayoutPassCount - before == 2)
        #expect(tv.baseContentHeight > heightBefore + 100)
        #expect(abs(tv.baseContentHeight - LayoutWorkHost.fullMeasure(tv)) <= 0.5)

        // Same height.
        before = tv.fullLayoutPassCount
        model.text = String(repeating: "ADDED line\n\n", count: 40) + doc
        await LayoutWorkHost.spin(0.4)
        window.displayIfNeeded()
        await LayoutWorkHost.spin(0.2)
        #expect(tv.string.hasPrefix("ADDED line"))
        #expect(tv.fullLayoutPassCount - before == 2)
        #expect(abs(tv.baseContentHeight - LayoutWorkHost.fullMeasure(tv)) <= 0.5)

        // Shorter.
        before = tv.fullLayoutPassCount
        model.text = doc
        await LayoutWorkHost.spin(0.4)
        window.displayIfNeeded()
        await LayoutWorkHost.spin(0.2)
        #expect(tv.fullLayoutPassCount - before == 2)
        #expect(abs(tv.baseContentHeight - LayoutWorkHost.fullMeasure(tv)) <= 0.5)
        window.close()
    }
}

@MainActor
@Suite("mlisb layout work: open", .serialized)
struct MlisbOpenLayoutWorkTests {
    @Test("an open styles the document once and lays it out at its real width only")
    func openWork() async throws {
        let doc = LayoutWorkHost.document(sections: 120)
        let (window, sv, tv, c) = try await LayoutWorkHost.stage(LayoutWorkHost.Model(doc))
        window.displayIfNeeded()
        await LayoutWorkHost.spin(0.2)
        #expect(sv.contentView.bounds.width > 0)
        #expect(tv.string.hasPrefix("## Section 0"))
        #expect(c.didInitialFormatting)
        #expect(tv.fullStylePassCount == 1)
        // The viewport resize, the frame echo, the table pass and a settling width may each ask
        // once, depending on how the first layout passes fall. Before, an open asked seven to
        // nine times, twice of them for a view with no width.
        #expect(tv.fullLayoutPassCount >= 1)
        #expect(tv.fullLayoutPassCount <= 5, "asked \(tv.fullLayoutPassCount) times")
        #expect(tv.pendingFullLayoutMeasure == false)
        #expect(abs(tv.baseContentHeight - LayoutWorkHost.fullMeasure(tv)) <= 0.5)
        // Styled, not just loaded.
        let headingFont = tv.textStorage?.attribute(.font, at: 3, effectiveRange: nil) as? NSFont
        #expect((headingFont?.pointSize ?? 0) > tv.baseFont.pointSize)
        window.close()
    }

    @Test("an appearance change after the open restyles once")
    func appearanceAfterOpen() async throws {
        let model = LayoutWorkHost.Model(LayoutWorkHost.document(sections: 20))
        let (window, _, tv, _) = try await LayoutWorkHost.stage(model)
        let before = tv.fullStylePassCount
        NotificationCenter.default.post(name: LayoutWorkHost.NotifyingHighlighter.appearance, object: tv)
        #expect(tv.fullStylePassCount == before + 1)
        window.close()
    }
}

@MainActor
@Suite("mlisb layout work: scrolling and the measured height", .serialized)
struct MlisbMeasuredHeightTests {
    /// One scroll step the way a wheel event lands: move the clip, then display.
    private func step(_ window: NSWindow, _ sv: NSScrollView, to y: CGFloat) {
        sv.contentView.scroll(to: NSPoint(x: 0, y: y))
        sv.reflectScrolledClipView(sv.contentView)
        window.displayIfNeeded()
    }

    private func staged(sections: Int = 260) async throws -> (NSWindow, ClampedScrollView, NativeTextView, CGFloat) {
        let model = LayoutWorkHost.Model(LayoutWorkHost.document(sections: sections))
        let (window, sv, tv, _) = try await LayoutWorkHost.stage(model)
        window.displayIfNeeded()
        await LayoutWorkHost.spin(0.3)
        #expect(tv.heightIsCurrent)
        return (window, sv, tv, tv.scrollableContentHeight - sv.contentView.bounds.height)
    }

    /// Where a full layout puts each paragraph, by its offset in the text.
    private func paragraphTops(_ tv: NativeTextView) throws -> [Int: CGFloat] {
        let tlm = try #require(tv.textLayoutManager)
        tlm.ensureLayout(for: tlm.documentRange)
        var tops: [Int: CGFloat] = [:]
        tlm.enumerateTextLayoutFragments(from: tlm.documentRange.location, options: [.ensuresLayout]) { fragment in
            tops[tlm.offset(from: tlm.documentRange.location, to: fragment.rangeInElement.location)] = fragment.layoutFragmentFrame.minY
            return true
        }
        return tops
    }

    /// How far the first laid-out paragraph of the viewport is from where a full layout put it.
    private func viewportOffsetFromFullLayout(_ tv: NativeTextView, _ tops: [Int: CGFloat]) -> CGFloat? {
        guard let tlm = tv.textLayoutManager, let viewport = tlm.textViewportLayoutController.viewportRange else { return nil }
        var result: CGFloat?
        var seen = 0
        tlm.enumerateTextLayoutFragments(from: viewport.location, options: []) { fragment in
            seen += 1
            let offset = tlm.offset(from: tlm.documentRange.location, to: fragment.rangeInElement.location)
            if fragment.state == .layoutAvailable, let top = tops[offset] {
                result = fragment.layoutFragmentFrame.minY - top
                return false
            }
            return seen < 5
        }
        return result
    }

    @Test("scrolling to the bottom and back keeps the height and moves the clip by the step only")
    func scrollKeepsHeight() async throws {
        let (window, sv, tv, maxY) = try await staged()
        let height = tv.baseContentHeight
        let fullLayouts = tv.fullLayoutPassCount
        #expect(maxY > 20_000)

        var targets: [CGFloat] = []
        var y: CGFloat = 0
        while y + 700 < maxY - 1500 { y += 700; targets.append(y) }
        // The last stretch in small steps, where TextKit's estimate of the height used to be
        // taken for the height, then the bottom itself and the way back.
        while y + 37 < maxY { y += 37; targets.append(y) }
        targets.append(maxY)
        while y - 450 > 0 { y -= 450; targets.append(y) }

        var heightChanges = 0
        var misplaced = 0
        for target in targets {
            step(window, sv, to: target)
            if abs(tv.baseContentHeight - height) > 0.5 { heightChanges += 1 }
            if abs(sv.contentView.bounds.origin.y - target) > 1 { misplaced += 1 }
        }
        #expect(heightChanges == 0)
        #expect(misplaced == 0)
        // No step laid the whole document out to measure it.
        #expect(tv.fullLayoutPassCount == fullLayouts)
        await LayoutWorkHost.spin(0.2)
        #expect(abs(tv.baseContentHeight - height) <= 0.5)
        #expect(abs(tv.baseContentHeight - LayoutWorkHost.fullMeasure(tv)) <= 0.5)
        window.close()
    }

    @Test("TextKit's own proposal for the frame height is not taken for the height")
    func frameProposalIgnored() async throws {
        let (window, sv, tv, maxY) = try await staged(sections: 80)
        step(window, sv, to: maxY * 0.5)
        let height = tv.baseContentHeight
        let frameHeight = tv.frame.height
        tv.setFrameSize(NSSize(width: tv.frame.width, height: frameHeight - 4000))
        #expect(abs(tv.baseContentHeight - height) <= 0.5)
        #expect(abs(tv.frame.height - frameHeight) <= 0.5)
        tv.setFrameSize(NSSize(width: tv.frame.width, height: frameHeight + 9000))
        #expect(abs(tv.baseContentHeight - height) <= 0.5)
        #expect(abs(tv.frame.height - frameHeight) <= 0.5)
        window.close()
    }

    @Test("paragraphs sit where a full layout puts them at every scroll step")
    func scrollKeepsPositions() async throws {
        let (window, sv, tv, maxY) = try await staged()
        let tops = try paragraphTops(tv)
        var worst: CGFloat = 0
        var checked = 0
        var y: CGFloat = 0
        // Down in steps shorter than the viewport, then back up from the middle.
        for _ in 0..<60 {
            y = min(y + 180, maxY * 0.6)
            step(window, sv, to: y)
            if let offset = viewportOffsetFromFullLayout(tv, tops) { worst = max(worst, abs(offset)); checked += 1 }
        }
        for _ in 0..<30 {
            y = max(y - 180, 0)
            step(window, sv, to: y)
            if let offset = viewportOffsetFromFullLayout(tv, tops) { worst = max(worst, abs(offset)); checked += 1 }
        }
        #expect(checked > 60)
        #expect(worst <= 0.5)
        window.close()
    }

    @Test("typing in the middle and at the end after a far scroll keeps the height exact, without a full layout")
    func typingAfterFarScroll() async throws {
        let (window, sv, tv, maxY) = try await staged()

        // Middle.
        step(window, sv, to: maxY * 0.6)
        for _ in 0..<5 { step(window, sv, to: sv.contentView.bounds.origin.y + 120) }
        var before = tv.baseContentHeight
        var fullLayouts = tv.fullLayoutPassCount
        var index = tv.characterIndexForInsertion(at: NSPoint(x: 200, y: tv.visibleRect.midY))
        tv.setSelectedRange(NSRange(location: index, length: 0))
        tv.insertText("x", replacementRange: tv.selectedRange())
        tv.insertText("\n\nA new paragraph in the middle.\n\nAnd one more.\n\n", replacementRange: tv.selectedRange())
        #expect(tv.fullLayoutPassCount == fullLayouts)
        #expect(tv.baseContentHeight > before + 20)
        window.displayIfNeeded()
        await LayoutWorkHost.spin(0.3)
        #expect(tv.fullLayoutPassCount == fullLayouts)
        #expect(abs(tv.baseContentHeight - LayoutWorkHost.fullMeasure(tv)) <= 0.5)

        // End.
        let bottom = tv.scrollableContentHeight - sv.contentView.bounds.height
        step(window, sv, to: bottom)
        await LayoutWorkHost.spin(0.1)
        before = tv.baseContentHeight
        fullLayouts = tv.fullLayoutPassCount
        index = (tv.string as NSString).length
        tv.setSelectedRange(NSRange(location: index, length: 0))
        tv.insertText("A line at the very end.\n\nAnd another.\n\nAnd a third one, so it grows.", replacementRange: tv.selectedRange())
        #expect(tv.fullLayoutPassCount == fullLayouts)
        #expect(tv.baseContentHeight > before + 20)
        window.displayIfNeeded()
        await LayoutWorkHost.spin(0.3)
        #expect(tv.fullLayoutPassCount == fullLayouts)
        #expect(abs(tv.baseContentHeight - LayoutWorkHost.fullMeasure(tv)) <= 0.5)
        window.close()
    }

    @Test("a height change that does not come from typing is measured within the turn")
    func attributeChangeMeasured() async throws {
        let (window, sv, tv, maxY) = try await staged(sections: 80)
        step(window, sv, to: maxY * 0.4)
        let before = tv.baseContentHeight
        let index = tv.characterIndexForInsertion(at: NSPoint(x: 200, y: tv.visibleRect.midY))
        let storage = try #require(tv.textStorage)
        let paragraph = (storage.string as NSString).paragraphRange(for: NSRange(location: index, length: 0))
        let style = NSMutableParagraphStyle()
        style.paragraphSpacingBefore = 300
        storage.beginEditing()
        storage.addAttribute(.paragraphStyle, value: style, range: paragraph)
        storage.endEditing()
        #expect(!tv.heightIsCurrent)
        window.displayIfNeeded()
        await LayoutWorkHost.spin(0.2)
        #expect(tv.heightIsCurrent)
        #expect(tv.baseContentHeight > before + 250)
        #expect(abs(tv.baseContentHeight - LayoutWorkHost.fullMeasure(tv)) <= 0.5)
        window.close()
    }

    /// A long document, with tables wider than the text column when asked.
    private func longDocument(wideTables: Bool) -> String {
        var out = ""
        var i = 0
        while out.utf8.count < 300_000 {
            out += "## Section \(i)\n\nParagraph \(i) with *some emphasis*, a `code span` and **bold words** that runs on for a while so it wraps across a couple of lines in the editor window.\n\n"
            out += "- item one \(i)\n- item two with [a link](https://example.com/\(i))\n- item three\n\n"
            if wideTables, i % 5 == 0 {
                let cells = (0..<14).map { "column \($0) of row \(i) with text" }
                out += "| " + cells.joined(separator: " | ") + " |\n"
                out += "|" + String(repeating: "---|", count: cells.count) + "\n"
                out += "| " + cells.joined(separator: " | ") + " |\n\n"
            }
            i += 1
        }
        return out
    }

    @Test("Return at the top of a long document keeps the height exact and the end reachable",
          arguments: [false, true])
    func returnAtTop(wideTables: Bool) async throws {
        let model = LayoutWorkHost.Model(longDocument(wideTables: wideTables))
        let (window, sv, tv, _) = try await LayoutWorkHost.stage(model)
        window.displayIfNeeded()
        await LayoutWorkHost.spin(0.5)
        #expect(tv.heightIsCurrent)
        let before = tv.baseContentHeight

        tv.setSelectedRange(NSRange(location: 0, length: 0))
        for _ in 0..<3 {
            tv.insertText("\n", replacementRange: tv.selectedRange())
            window.displayIfNeeded()
        }
        #expect(tv.baseContentHeight > before)
        await LayoutWorkHost.spin(0.5)
        #expect(tv.heightIsCurrent)
        #expect(abs(tv.baseContentHeight - LayoutWorkHost.fullMeasure(tv)) <= 0.5)

        // The frame holds the whole document, so the scroll view lets its end into view.
        step(window, sv, to: tv.scrollableContentHeight)
        await LayoutWorkHost.spin(0.3)
        let trueHeight = LayoutWorkHost.fullMeasure(tv)
        #expect(abs(tv.baseContentHeight - trueHeight) <= 0.5)
        #expect(tv.frame.height >= trueHeight)
        #expect(tv.visibleRect.maxY >= trueHeight - 0.5)
        #expect(model.text.hasPrefix("\n\n\n## Section 0"))
        window.close()
    }
}
