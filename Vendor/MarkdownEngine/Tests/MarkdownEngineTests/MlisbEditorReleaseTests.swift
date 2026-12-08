//
//  MlisbEditorReleaseTests.swift
//  MarkdownEngineTests
//
//  A removed editor (no `parkingKey`) must be released: its clip-view observers
//  once held the scroll view, text view and coordinator for the life of the process.
//

import AppKit
import SwiftUI
import Testing
@testable import MarkdownEngine

@MainActor
@Suite("Editor release", .serialized)
struct MlisbEditorReleaseTests {

    private struct Editor: View {
        @State var text = "# Title\n\nSome **text** to format.\n"
        var body: some View {
            NativeTextViewWrapper(text: $text, documentId: "release")
        }
    }

    private static func spin(_ seconds: TimeInterval) async {
        let deadline = Date(timeIntervalSinceNow: seconds)
        while Date() < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
    }

    private static func findScrollView(_ root: NSView) -> NSScrollView? {
        if let sv = root as? NSScrollView, sv.nativeTextView != nil { return sv }
        for sub in root.subviews { if let found = findScrollView(sub) { return found } }
        return nil
    }

    private struct Refs {
        weak var scrollView: NSScrollView?
        weak var coordinator: NativeTextViewCoordinator?
    }

    private static func mount(in window: NSWindow) async -> Refs {
        let hosting = NSHostingView(rootView: AnyView(Editor()))
        window.contentView = hosting
        window.orderFrontRegardless()
        await spin(0.5)
        guard let scrollView = findScrollView(hosting), let textView = scrollView.nativeTextView else { return Refs() }
        return Refs(scrollView: scrollView, coordinator: textView.delegate as? NativeTextViewCoordinator)
    }

    @Test("a removed editor releases its scroll view and coordinator")
    func removedEditorIsReleased() async throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: 700, height: 400),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let refs = await Self.mount(in: window)
        #expect(refs.scrollView != nil)
        #expect(refs.coordinator != nil)

        (window.contentView as? NSHostingView<AnyView>)?.rootView = AnyView(Color.gray)
        await Self.spin(0.3)
        window.contentView = NSView()
        window.close()
        for _ in 0..<10 {
            autoreleasepool { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) }
            if refs.scrollView == nil && refs.coordinator == nil { break }
        }
        #expect(refs.scrollView == nil, "scroll view still alive")
        #expect(refs.coordinator == nil, "coordinator still alive")
    }
}
