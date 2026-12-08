//
//  MlisbWideTableOverlayTests.swift
//  MarkdownEngineTests
//
//  mlisb: wide-table overlays exist only near the viewport and follow scrolling.
//

import AppKit
import SwiftUI
import Testing
@testable import MarkdownEngine

@MainActor
@Suite("Wide-table overlays near the viewport", .serialized)
struct MlisbWideTableOverlayTests {

    private final class Model: ObservableObject {
        @Published var text: String
        init(_ text: String) { self.text = text }
    }

    private struct Host: View {
        @ObservedObject var model: Model
        var body: some View {
            // As the app sets it up: a column with margins, and tables may use the right one.
            var config = MarkdownEditorConfiguration.default
            config.textInsets = TextInsets(horizontal: 100, vertical: 12)
            config.wideTableOverflow = 72
            config.rendersTablesDuringLiveResize = false
            return NativeTextViewWrapper(text: $model.text, configuration: config)
        }
    }

    /// Too wide even with the margin, so it scrolls sideways.
    private static func wideTable(_ index: Int) -> String {
        """
        | PositionIdentifierThatCannotBreak\(index) | MarketViewIdentifierThatCannotBreak | MaximumLossAtExpiryIdentifierThatCannotBreak | UpsideAtExpiryIdentifierThatCannotBreak |
        |---|---|---|---|
        | LongCallIdentifierThatCannotBreak | BullishWithLimitedDownsideIdentifier | PremiumPaidIdentifierThatCannotBreak | TheoreticallyUnlimitedIdentifier |
        """
    }

    private static let prose = (0..<6).map { "Paragraph \($0) of plain prose between the tables, long enough to wrap." }
        .joined(separator: "\n\n")

    /// `count` wide tables, each followed by prose about one viewport tall in total per pair.
    private static func document(tables count: Int) -> String {
        "Opening paragraph.\n\n" + (0..<count).map { "\(wideTable($0))\n\n\(prose)" }.joined(separator: "\n\n")
            + "\n\nClosing paragraph."
    }

    @MainActor
    private struct Stage {
        let window: NSWindow
        let scrollView: NSScrollView
        let textView: NativeTextView

        func close() { window.orderOut(nil) }

        func scroll(to y: CGFloat, settling seconds: TimeInterval = 0.05) {
            let clip = scrollView.contentView
            clip.scroll(to: NSPoint(x: 0, y: y))
            scrollView.reflectScrolledClipView(clip)
            MlisbWideTableOverlayTests.drain(seconds)
        }

        var maxScrollY: CGFloat {
            max(0, (scrollView.documentView?.frame.height ?? 0) - scrollView.contentView.bounds.height)
        }

        /// Every wide table's source id and where its overlay belongs, from a full layout.
        func wideTableFrames() -> [(sourceID: Int, frame: CGRect)] {
            guard let storage = textView.textStorage, let tlm = textView.textLayoutManager,
                  let bridge = textView.layoutBridge, let container = textView.textContainer else { return [] }
            tlm.ensureLayout(for: tlm.documentRange)
            var result: [(Int, CGRect)] = []
            storage.enumerateAttribute(.scrollableBlockSourceID, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
                guard let id = value as? Int,
                      let height = storage.attribute(.scrollableBlockTotalHeight, at: range.location, effectiveRange: nil) as? CGFloat
                else { return }
                let rect = bridge.boundingRect(forCharacterRange: range, in: container)
                let origin = textView.textContainerOrigin
                result.append((id, CGRect(x: origin.x + rect.minX, y: origin.y + rect.minY, width: 1, height: height)))
            }
            return result
        }

        var viewport: CGRect { textView.convert(scrollView.contentView.bounds, from: scrollView.contentView) }

        /// As the reader sees it, without settling the layout first: every overlay sits where its
        /// table's line is laid out now, and every wide table TextKit has in its viewport has one.
        func expectOverlaysSitOnTheirTables(sourceLocation: SourceLocation = #_sourceLocation) {
            guard let storage = textView.textStorage, let tlm = textView.textLayoutManager,
                  let bridge = textView.layoutBridge, let container = textView.textContainer else { return }
            var anchors: [Int: NSRange] = [:]
            storage.enumerateAttribute(.scrollableBlockSourceID, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
                if let id = value as? Int { anchors[id] = range }
            }
            for (id, overlay) in textView.wideTableOverlays {
                guard let range = anchors[id] else {
                    Issue.record("an overlay without a table", sourceLocation: sourceLocation)
                    continue
                }
                let rect = bridge.boundingRect(forCharacterRange: range, in: container)
                #expect(abs(overlay.frame.minY - (textView.textContainerOrigin.y + rect.minY)) <= 0.5,
                        "an overlay off its table's line", sourceLocation: sourceLocation)
            }
            guard let shown = tlm.textViewportLayoutController.viewportRange else { return }
            let start = tlm.offset(from: tlm.documentRange.location, to: shown.location)
            let end = tlm.offset(from: tlm.documentRange.location, to: shown.endLocation)
            for (id, range) in anchors where range.location >= start && range.location < end {
                #expect(textView.wideTableOverlays[id] != nil, "a table in view has no overlay",
                        sourceLocation: sourceLocation)
            }
        }

        /// Overlays sit on the tables in view, and none is kept far from it.
        func expectOverlaysMatchViewport(sourceLocation: SourceLocation = #_sourceLocation) {
            let viewport = viewport
            let band = viewport.insetBy(dx: 0, dy: -viewport.height * 1.5 - 1)
            let frames = wideTableFrames()
            let inView = frames.filter { $0.frame.intersects(viewport) }
            for table in inView {
                let overlay = textView.wideTableOverlays[table.sourceID]
                #expect(overlay != nil, "a table in view has no overlay", sourceLocation: sourceLocation)
                #expect(abs((overlay?.frame.minY ?? -1) - table.frame.minY) <= 0.5, sourceLocation: sourceLocation)
                #expect(overlay?.superview != nil, sourceLocation: sourceLocation)
            }
            let positions = Dictionary(uniqueKeysWithValues: frames.map { ($0.sourceID, $0.frame) })
            for (id, _) in textView.wideTableOverlays {
                let frame = positions[id]
                #expect(frame != nil, "an overlay without a table", sourceLocation: sourceLocation)
                #expect(frame.map { $0.intersects(band) } ?? false, "an overlay far from the viewport",
                        sourceLocation: sourceLocation)
            }
        }
    }

    private static func drain(_ seconds: TimeInterval = 0.05) {
        let deadline = Date(timeIntervalSinceNow: seconds)
        while Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.005))
        }
    }

    private static var windows: [NSWindow] = []

    private static func findScrollView(_ root: NSView) -> NSScrollView? {
        if let sv = root as? NSScrollView, sv.nativeTextView != nil { return sv }
        for sub in root.subviews { if let found = findScrollView(sub) { return found } }
        return nil
    }

    private func stage(_ text: String) throws -> Stage {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: 900, height: 600),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Host(model: Model(text)))
        window.orderFrontRegardless()
        Self.windows.append(window)
        Self.drain(0.4)
        let scrollView = try #require(Self.findScrollView(window.contentView!))
        return Stage(window: window, scrollView: scrollView, textView: try #require(scrollView.nativeTextView))
    }

    @Test("Only the tables near the viewport have an overlay, wherever it scrolls")
    func overlaysFollowScrolling() throws {
        let stage = try stage(Self.document(tables: 40))
        defer { stage.close() }
        let total = stage.wideTableFrames().count
        #expect(total == 40)

        let atTop = Set(stage.textView.wideTableOverlays.keys)
        #expect(!atTop.isEmpty)
        #expect(atTop.count < total / 2)
        stage.expectOverlaysMatchViewport()

        // Step by step, as scrolling does.
        var y: CGFloat = 0
        while y < stage.maxScrollY / 2 {
            y += 200
            stage.scroll(to: y)
        }
        let midway = Set(stage.textView.wideTableOverlays.keys)
        #expect(!midway.isEmpty)
        #expect(midway.count < total / 2)
        #expect(midway.isDisjoint(with: atTop))
        stage.expectOverlaysMatchViewport()

        // In one jump, as find or an outline click does.
        stage.scroll(to: stage.maxScrollY)
        stage.expectOverlaysMatchViewport()
        stage.scroll(to: 0)
        #expect(Set(stage.textView.wideTableOverlays.keys) == atTop)
        stage.expectOverlaysMatchViewport()
    }

    @Test("Overlays stay on their tables while scrolling back up through text laid out anew")
    func overlaysStayOnTheirTablesScrollingUp() throws {
        let stage = try stage(Self.document(tables: 160))
        defer { stage.close() }
        // A line more at the top: from here down TextKit only estimates the heights, and moves
        // the lines as it lays them out while they scroll into view.
        stage.textView.insertText("\n", replacementRange: NSRange(location: 0, length: 0))
        Self.drain()
        stage.scroll(to: stage.maxScrollY)
        stage.expectOverlaysSitOnTheirTables()
        var y = stage.maxScrollY
        var sawOverlays = 0
        while y > 0 {
            y = max(0, y - 310)
            stage.scroll(to: min(y, stage.maxScrollY), settling: 0.02)
            stage.expectOverlaysSitOnTheirTables()
            sawOverlays += stage.textView.wideTableOverlays.count
        }
        #expect(sawOverlays > 160)
        stage.expectOverlaysMatchViewport()
    }

    @Test("An overlay dropped and made again keeps its sideways scroll position")
    func recreatedOverlayRestoresItsOffset() throws {
        let stage = try stage(Self.document(tables: 40))
        defer { stage.close() }
        let first = try #require(stage.wideTableFrames().first)
        let overlay = try #require(stage.textView.wideTableOverlays[first.sourceID])
        overlay.horizontalOffset = 120
        #expect(overlay.horizontalOffset == 120)

        stage.scroll(to: stage.maxScrollY)
        #expect(stage.textView.wideTableOverlays[first.sourceID] == nil)
        #expect(overlay.superview == nil)

        stage.scroll(to: 0)
        let again = try #require(stage.textView.wideTableOverlays[first.sourceID])
        #expect(again !== overlay)
        #expect(again.horizontalOffset == 120)
    }

    @Test("A document switch drops every overlay and the next document gets its own")
    func removingAllStartsOver() throws {
        let stage = try stage(Self.document(tables: 40))
        defer { stage.close() }
        #expect(!stage.textView.wideTableOverlays.isEmpty)
        stage.textView.removeAllWideTableOverlays()
        #expect(stage.textView.wideTableOverlays.isEmpty)
        stage.textView.updateWideTableOverlays()
        stage.expectOverlaysMatchViewport()
        #expect(!stage.textView.wideTableOverlays.isEmpty)
    }

    // MARK: - Bitmaps

    @Test("Tables far from the viewport, narrow ones too, give up their bitmaps")
    func tablesOutOfTheBandReleaseTheirBitmaps() throws {
        let narrow = (0..<40).map { "| key \($0) | value |\n|---|---|\n| a | b |\n\n\(Self.prose)" }
            .joined(separator: "\n\n")
        let stage = try stage("Opening paragraph.\n\n\(narrow)\n\nClosing paragraph.")
        defer { stage.close() }
        #expect(stage.textView.wideTableOverlays.isEmpty)
        let storage = try #require(stage.textView.textStorage)
        var images: [NSImage] = []
        storage.enumerateAttribute(.scrollableBlockFullRange, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            if value != nil, let image = storage.attribute(.latexImage, at: range.location, effectiveRange: nil) as? NSImage {
                images.append(image)
            }
        }
        #expect(images.count == 40)
        let first = try #require(images.first), last = try #require(images.last)
        #expect(MarkdownStyler.countsTableBitmap(of: first))
        #expect(!MarkdownStyler.countsTableBitmap(of: last))

        stage.scroll(to: stage.maxScrollY)
        #expect(!MarkdownStyler.countsTableBitmap(of: first))
        #expect(MarkdownStyler.countsTableBitmap(of: last))

        stage.textView.removeAllWideTableOverlays()
        #expect(!MarkdownStyler.countsTableBitmap(of: last))
    }

    private func tableImage(_ source: String, width: CGFloat) throws -> NSImage {
        let font = NSFont.systemFont(ofSize: 15)
        let ctx = MarkdownStyler.StylingContext(
            nsText: source as NSString,
            tokens: [], codeTokens: [], activeTokenIndices: [],
            baseFont: font, layoutBridge: nil, baseDefaultLineHeight: 18,
            codeBackgroundColor: .windowBackgroundColor, latexMarkerFont: font,
            configuration: .default, wikiLinkIDProvider: { _ in nil }
        )
        return MarkdownStyler.tableImage(
            for: source,
            parsed: try #require(MarkdownStyler.parseTableSource(source)),
            ctx: ctx,
            appearance: try #require(NSAppearance(named: .aqua)),
            availableWidth: width
        ).image
    }

    private func sentences(_ tag: String, rows: Int) -> String {
        "| \(tag) | text |\n|---|---|\n" + (0..<rows).map {
            "| row \($0) | a sentence long enough to wrap when the table is squeezed, word after word after word after word |"
        }.joined(separator: "\n")
    }

    @Test("The bitmaps counted as held stay under the limit however many widths are shown")
    func bitmapBytesStayUnderTheLimit() throws {
        let source = sentences("bitmaps", rows: 120)
        var shown: [NSImage] = []
        for step in 0..<40 {
            let rendered = try tableImage(source, width: 300 + CGFloat(step) * 7)
            // Tens of megabytes each at 2x, were they all drawn.
            #expect(MarkdownStyler.tableBitmapByteCount(of: rendered, scale: 2) > 30 * 1024 * 1024)
            MarkdownStyler.noteTableImageShown(rendered, scale: 2)
            shown.append(rendered)
            #expect(MarkdownStyler.tableBitmapBytes <= MarkdownStyler.tableBitmapByteLimit)
        }
        let last = try #require(shown.last)
        #expect(MarkdownStyler.countsTableBitmap(of: last))
        #expect(!MarkdownStyler.countsTableBitmap(of: shown[0]))

        shown.forEach(MarkdownStyler.releaseTableBitmap(of:))
        #expect(!MarkdownStyler.countsTableBitmap(of: last))
    }

    @Test("A table image still draws after its bitmap is released")
    func releasedImageDrawsAgain() throws {
        let rendered = try tableImage(sentences("pixels", rows: 2), width: 400)
        let target = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 400, pixelsHigh: 200, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        func inked() -> Bool {
            target.bitmapData.map { memset($0, 0, target.bytesPerRow * target.pixelsHigh) }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: target)
            rendered.draw(in: NSRect(x: 0, y: 0, width: 400, height: 200))
            NSGraphicsContext.restoreGraphicsState()
            guard let data = target.bitmapData else { return false }
            return (0..<target.bytesPerRow * target.pixelsHigh).contains { data[$0] != 0 }
        }
        #expect(inked())
        MarkdownStyler.noteTableImageShown(rendered, scale: 1)
        #expect(MarkdownStyler.countsTableBitmap(of: rendered))
        MarkdownStyler.releaseTableBitmap(of: rendered)
        #expect(!MarkdownStyler.countsTableBitmap(of: rendered))
        #expect(inked())
    }

    // MARK: - After a restyle

    private func type(_ text: String, at location: Int, in stage: Stage) {
        stage.textView.setSelectedRange(NSRange(location: location, length: 0))
        Self.drain()
        stage.textView.insertText(text, replacementRange: NSRange(location: location, length: 0))
        Self.drain()
    }

    @Test("Typing where no wide table is near does not run the reconcile")
    func typingFarFromTablesSkipsTheReconcile() throws {
        let farProse = (0..<120).map { "Paragraph \($0) of plain prose, far above the only table." }
            .joined(separator: "\n\n")
        let stage = try stage("Opening paragraph.\n\n\(farProse)\n\n\(Self.wideTable(0))\n\nClosing paragraph.")
        defer { stage.close() }
        #expect(stage.textView.wideTableOverlays.isEmpty)
        let state = stage.textView.wideTableOverlayState
        Self.drain()
        let ran = state.reconcileCount
        let skipped = state.skippedReconcileCount

        for (index, character) in "typed".enumerated() {
            type(String(character), at: 7 + index, in: stage)
        }
        #expect(state.reconcileCount == ran)
        #expect(state.skippedReconcileCount >= skipped + 5)

        // The table is still found when scrolling reaches it.
        stage.scroll(to: stage.maxScrollY)
        #expect(stage.textView.wideTableOverlays.count == 1)
        stage.expectOverlaysMatchViewport()
    }

    @Test("Typing below a table in view leaves its overlay alone; above it, the overlay follows")
    func overlayFollowsEditsAboveIt() throws {
        let stage = try stage(Self.document(tables: 1))
        defer { stage.close() }
        let state = stage.textView.wideTableOverlayState
        let first = try #require(stage.wideTableFrames().first)
        let overlay = try #require(stage.textView.wideTableOverlays[first.sourceID])
        let text = stage.textView.string as NSString

        // Below the table, same height: nothing to do.
        Self.drain()
        var ran = state.reconcileCount
        type("x", at: text.range(of: "Paragraph 0").location, in: stage)
        #expect(state.reconcileCount == ran)
        stage.expectOverlaysMatchViewport()

        // Above it, same height: the anchor moved by a character.
        ran = state.reconcileCount
        type("x", at: 0, in: stage)
        #expect(state.reconcileCount > ran)
        let storage = try #require(stage.textView.textStorage)
        #expect(storage.attribute(.scrollableBlockSourceID, at: overlay.anchorTextLocation, effectiveRange: nil) as? Int
                == first.sourceID)

        // Above it, a line more: the table moved down and the overlay with it.
        let before = overlay.frame.minY
        type("\n", at: 0, in: stage)
        #expect(stage.textView.wideTableOverlays[first.sourceID] === overlay)
        #expect(overlay.frame.minY > before)
        stage.expectOverlaysMatchViewport()

        // The caret in the table shows its source; out again, the overlay is back in place.
        stage.textView.setSelectedRange(NSRange(location: overlay.anchorTextLocation, length: 0))
        Self.drain()
        #expect(stage.textView.wideTableOverlays[first.sourceID] == nil)
        stage.textView.setSelectedRange(NSRange(location: 0, length: 0))
        Self.drain()
        #expect(stage.textView.wideTableOverlays[first.sourceID] != nil)
        stage.expectOverlaysMatchViewport()
    }
}
