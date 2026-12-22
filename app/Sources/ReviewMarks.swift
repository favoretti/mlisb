import MarkdownEngine
import MlisbKit
import SwiftUI

extension View {
    /// Change marks over the editor and the history sheet.
    func reviewUI(_ document: Document) -> some View { modifier(ReviewModifier(document: document)) }
}

private struct ReviewModifier: ViewModifier {
    @Bindable var document: Document

    func body(content: Content) -> some View {
        content
            .background(ReviewHost(document: document, changes: document.review.changes))
            .sheet(isPresented: $document.showingHistory) { HistoryView(document: document) }
    }
}

extension Document {
    /// Selects the next or previous change in the focused editor and scrolls it into view, wrapping around.
    func step(forward: Bool) {
        guard let textView = NSApp.keyWindow?.contentView?.editorTextView() else { return }
        let location = textView.selectedRange().location
        guard let change = forward ? review.next(after: location) : review.previous(before: location) else { return }
        let range = change.range.clamped(to: (textView.string as NSString).length)
        textView.reveal(range)
        current = change
    }
}

private extension NSRange {
    func clamped(to length: Int) -> NSRange {
        let l = min(location, length)
        return NSRange(location: l, length: min(self.length, length - l))
    }
}

/// Version History in the toolbar; the review controls are in `ReviewBar`.
struct ReviewToolbar: ToolbarContent {
    let document: Document

    var body: some ToolbarContent {
        if !document.isBundled {
            ToolbarItem {
                Button { document.showingHistory = true } label: { Label("Version History", systemImage: "clock.arrow.circlepath") }
                    .help("Version History (⌃⌘H)")
            }
        }
    }
}

extension TextChange.Kind {
    static let allKinds: [TextChange.Kind] = [.added, .modified, .removed]

    var word: String {
        switch self {
        case .added: "added"
        case .modified: "changed"
        case .removed: "removed"
        }
    }

    var color: Color {
        switch self {
        case .added: .green
        case .modified: .orange
        case .removed: .red
        }
    }
}

private extension String {
    /// The leading Characters that fit in `units` UTF-16 units, whole Characters only.
    func prefix(bound units: Int) -> Substring {
        var count = 0, end = startIndex
        while end < endIndex, count < units {
            count += self[end].utf16.count
            end = index(after: end)
        }
        return self[..<end]
    }
}

/// What the bar says: where the reader is among the changes, or how many there are, and what the
/// selected change replaced.
struct ReviewBarText: Equatable {
    var position: String
    var detail: String?

    init(changes: [TextChange], current: TextChange?) {
        guard let current, let i = changes.firstIndex(of: current) else {
            let counts = TextChange.Kind.allKinds.map { kind in (kind, changes.filter { $0.kind == kind }.count) }
            position = counts.filter { $0.1 > 0 }.map { "\($0.1) \($0.0.word)" }.joined(separator: " · ")
            detail = nil
            return
        }
        position = "Change \(i + 1) of \(changes.count) · \(current.kind.word)"
        // Only the start of a long old text can show.
        let old = current.oldText.prefix(bound: 1000).split(whereSeparator: \.isNewline).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        switch current.kind {
        case .added: detail = nil
        case .modified: detail = old.isEmpty ? nil : "Was: “\(old.prefix(300))”"
        case .removed: detail = "Removed: “\(old.prefix(300))”"
        }
    }
}

/// A strip like a status bar across the top of the editor while the file has unreviewed changes.
/// Always the same height, so stepping through changes doesn't move the text.
struct ReviewBar: View {
    let document: Document

    var body: some View {
        let changes = document.review.changes
        if !changes.isEmpty {
            let current = document.currentChange
            let text = ReviewBarText(changes: changes, current: current)
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    HStack(spacing: 2) {
                        Button { document.step(forward: false) } label: { Label("Previous Change", systemImage: "chevron.up").frame(width: 14) }
                            .help("Previous Change (⌥⌘↑)")
                        Button { document.step(forward: true) } label: { Label("Next Change", systemImage: "chevron.down").frame(width: 14) }
                            .help("Next Change (⌥⌘↓)")
                    }
                    Circle().fill(current?.kind.color ?? .secondary).frame(width: 7, height: 7)
                        .accessibilityHidden(true)
                    Text(text.position).monospacedDigit().lineLimit(1).layoutPriority(1)
                    if let detail = text.detail {
                        Text(detail).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                    }
                    Spacer(minLength: 8)
                    Button("Mark Reviewed") { document.markCurrentReviewed() }
                        .fixedSize()
                        .disabled(current == nil)
                        .help(current == nil ? "Click in a change or step to one (⌥⌘↓)" : "Mark this change reviewed and go to the next (⌥⌘R)")
                    Button("Mark All Reviewed") { document.markReviewed() }
                        .fixedSize()
                        .help("Mark every change reviewed (⇧⌥⌘R)")
                }
                .labelStyle(.iconOnly)
                .controlSize(.small)
                .buttonStyle(.bordered)
                .buttonBorderShape(.roundedRectangle(radius: 4))
                .padding(.horizontal, 10)
                .frame(height: 30)
                Divider()
            }
            .background(.bar)
        }
    }
}

struct ReviewCommands: Commands {
    @FocusedValue(\.document) private var document

    var body: some Commands {
        CommandGroup(after: .toolbar) {
            Menu("Review") {
                Group {
                    Button("Next Change") { document?.step(forward: true) }
                        .keyboardShortcut(.downArrow, modifiers: [.command, .option])
                    Button("Previous Change") { document?.step(forward: false) }
                        .keyboardShortcut(.upArrow, modifiers: [.command, .option])
                    Button("Mark Reviewed") { document?.markCurrentReviewed() }
                        .keyboardShortcut("r", modifiers: [.command, .option])
                        .disabled(document?.currentChange == nil)
                    Button("Mark All Reviewed") { document?.markReviewed() }
                        .keyboardShortcut("r", modifiers: [.command, .option, .shift])
                }
                .disabled(document?.review.changes.isEmpty != false)
                Button("Version History…") { document?.showingHistory = true }
                    .keyboardShortcut("h", modifiers: [.control, .command])
                    .disabled(document == nil || document?.isBundled == true)
            }
        }
    }
}

// MARK: Overlay

/// Finds the editor's text view and keeps a pass-through overlay on it.
private struct ReviewHost: NSViewRepresentable {
    let document: Document
    let changes: [TextChange]

    func makeNSView(context: Context) -> NSView { NSView() }
    func makeCoordinator() -> ReviewOverlay { ReviewOverlay() }
    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.changes = changes
        context.coordinator.document = document
        context.coordinator.attach(from: view)
    }

    static func dismantleNSView(_ view: NSView, coordinator: ReviewOverlay) { coordinator.detach() }
}

final class ReviewOverlay: EditorOverlay {
    var changes: [TextChange] = [] { didSet { needsDisplay = true } }
    weak var document: Document?

    /// The change under the caret becomes the one the bar acts on.
    override func selectionDidChange() {
        // While typing, the document's text and changes catch up after the selection moves.
        DispatchQueue.main.async { [weak self] in
            guard let self, let textView = self.textView, let document = self.document else { return }
            document.current = document.review.change(at: textView.selectedRange().location, in: document.text)
        }
    }

    /// Left edge of the change bars, just left of the text.
    static func barX(_ textOrigin: NSPoint) -> CGFloat { max(2, textOrigin.x - 8) }

    /// What to draw of one change inside a character span.
    struct Part: Equatable {
        let change: TextChange
        /// The change's range, trimmed and clipped to the span; zero-length for a removal.
        let range: NSRange
        /// The changed words inside the span, or nil to tint the whole `range`.
        let words: [NSRange]?
    }

    /// The parts of `changes` (sorted, disjoint) that touch `span`. `trim` shortens a change's range before it is clipped.
    static func visibleParts(of changes: [TextChange], in span: NSRange,
                             trimming trim: (NSRange) -> NSRange = { $0 }) -> [Part] {
        var low = 0, high = changes.count
        while low < high {
            let mid = (low + high) / 2
            if NSMaxRange(changes[mid].range) >= span.location { high = mid } else { low = mid + 1 }
        }
        var out: [Part] = []
        for change in changes[low...] {
            if change.range.location > NSMaxRange(span) { break }
            switch change.kind {
            case .removed:
                out.append(Part(change: change, range: NSRange(location: change.range.location, length: 0), words: nil))
            case .added, .modified:
                let range = NSIntersectionRange(trim(change.range), span)
                guard range.length > 0 else { continue }
                let words = change.kind == .modified && !change.wordRanges.isEmpty ? clip(change.wordRanges, to: span) : nil
                out.append(Part(change: change, range: range, words: words))
            }
        }
        return out
    }

    /// The parts of sorted, disjoint `ranges` inside `span`.
    private static func clip(_ ranges: [NSRange], to span: NSRange) -> [NSRange] {
        var low = 0, high = ranges.count
        while low < high {
            let mid = (low + high) / 2
            if NSMaxRange(ranges[mid]) > span.location { high = mid } else { low = mid + 1 }
        }
        var out: [NSRange] = []
        for range in ranges[low...] {
            if range.location >= NSMaxRange(span) { break }
            let part = NSIntersectionRange(range, span)
            if part.length > 0 { out.append(part) }
        }
        return out
    }

    /// The characters laid out within `rect` (text view coordinates), a fragment more on each side.
    private func characterSpan(of rect: NSRect, in layout: NSTextLayoutManager, origin: NSPoint, length: Int) -> NSRange {
        guard let content = layout.textContentManager else { return NSRange(location: 0, length: length) }
        func offset(_ location: NSTextLocation) -> Int { content.offset(from: content.documentRange.location, to: location) }
        func fragment(at y: CGFloat) -> NSTextLayoutFragment? { layout.textLayoutFragment(for: CGPoint(x: 0, y: max(0, y - origin.y))) }
        var start = 0, end = length
        if let top = fragment(at: rect.minY) {
            start = offset(top.rangeInElement.location)
            let above = top.layoutFragmentFrame.minY + origin.y - 1
            if above >= origin.y, let before = fragment(at: above) { start = offset(before.rangeInElement.location) }
        }
        if let bottom = fragment(at: rect.maxY) {
            end = offset(bottom.rangeInElement.endLocation)
            if let after = fragment(at: bottom.layoutFragmentFrame.maxY + origin.y + 1) { end = offset(after.rangeInElement.endLocation) }
        }
        start = min(max(0, start), length)
        return NSRange(location: start, length: max(start, min(end, length)) - start)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let textView, let layout = textView.textLayoutManager, let content = layout.textContentManager,
              let storage = textView.textStorage else { return }
        let string = storage.mutableString as NSString
        let length = string.length
        let origin = textView.textContainerOrigin

        func rects(_ range: NSRange) -> [CGRect] {
            guard range.length > 0,
                  let start = content.location(content.documentRange.location, offsetBy: range.location),
                  let end = content.location(start, offsetBy: range.length),
                  let textRange = NSTextRange(location: start, end: end) else { return [] }
            var out: [CGRect] = []
            layout.enumerateTextSegments(in: textRange, type: .standard, options: []) { _, frame, _, _ in
                out.append(frame.offsetBy(dx: origin.x, dy: origin.y))
                return true
            }
            return out
        }
        // A table or image drawn in place of its source is marked as its picture, not as its hidden text.
        func marks(_ ranges: [NSRange]) -> [CGRect] {
            var out: [CGRect] = [], pictures: [CGRect] = []
            func text(_ from: Int, _ to: Int) {
                var end = to
                while end > from, [10, 13].contains(string.character(at: end - 1)) { end -= 1 }
                out += rects(NSRange(location: from, length: end - from))
            }
            for range in ranges {
                var at = range.location
                for block in textView.renderedBlockFrames(in: range) {
                    if block.source.location > at { text(at, block.source.location) }
                    if !pictures.contains(block.frame) { pictures.append(block.frame) }
                    at = max(at, NSMaxRange(block.source))
                }
                if at < NSMaxRange(range) { text(at, NSMaxRange(range)) }
            }
            return out + pictures
        }
        // The segment of a trailing newline would stretch to the margin.
        func trimmed(_ range: NSRange) -> NSRange {
            var r = range.clamped(to: length)
            while r.length > 1, [10, 13].contains(string.character(at: NSMaxRange(r) - 1)) { r.length -= 1 }
            return r
        }

        var area = dirtyRect.intersection(visibleRect)
        if area.isNull || area.isEmpty { area = dirtyRect }
        let span = characterSpan(of: area, in: layout, origin: origin, length: length)
        let barX = Self.barX(origin)
        for part in Self.visibleParts(of: changes, in: span, trimming: trimmed) {
            switch part.change.kind {
            case .removed:
                let at = min(part.range.location, length)
                guard at > 0 || length > 0 else { continue }
                let y: CGFloat?
                if at < length {
                    y = rects(NSRange(location: at, length: 1)).first?.minY
                } else {
                    y = rects(NSRange(location: at - 1, length: 1)).last?.maxY
                }
                guard let y else { continue }
                NSColor.systemRed.setFill()
                NSRect(x: barX, y: y - 1, width: 8, height: 2).fill()
            case .added, .modified:
                let color = part.change.kind == .added ? NSColor.systemGreen : NSColor.systemOrange
                let block = marks([part.range])
                guard let top = block.map(\.minY).min(), let bottom = block.map(\.maxY).max() else { continue }
                color.setFill()
                // A wide table can start left of the text; the bar stays clear of it.
                let x = max(2, min(barX, (block.map(\.minX).min() ?? barX) - 8))
                NSRect(x: x, y: top, width: 3, height: bottom - top).fill()
                color.withAlphaComponent(0.18).setFill()
                let tinted = part.words.map(marks) ?? block
                tinted.forEach { $0.fill() }
            }
        }
    }
}
