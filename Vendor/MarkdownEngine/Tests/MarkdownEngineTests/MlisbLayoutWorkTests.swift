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
