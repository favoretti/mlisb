//
//  NativeTextView+RenderedBlocks.swift
//  MarkdownEngine
//

import AppKit

public extension NSTextView {
    /// mlisb: the tables, formulas and images drawn in place of their source inside `range`:
    /// each one's whole source and the frame of its picture, in text view coordinates.
    /// A block whose line is not laid out is left out.
    func renderedBlockFrames(in range: NSRange) -> [(source: NSRange, frame: CGRect)] {
        guard let storage = textStorage, let layout = textLayoutManager,
              let content = layout.textContentManager else { return [] }
        let clamped = NSIntersectionRange(range, NSRange(location: 0, length: storage.length))
        guard clamped.length > 0 else { return [] }
        let origin = textContainerOrigin
        var out: [(source: NSRange, frame: CGRect)] = []
        var seen = -1
        storage.enumerateAttribute(.renderedBlockRange, in: clamped, options: []) { value, _, _ in
            guard let source = (value as? NSValue)?.rangeValue, source.location != seen,
                  NSMaxRange(source) <= storage.length else { return }
            seen = source.location
            storage.enumerateAttribute(.latexImage, in: source, options: []) { image, anchor, stop in
                guard let image = image as? NSImage else { return }
                stop.pointee = true
                // An image drawn below its visible source keeps that source's own rects.
                guard storage.attribute(.latexBlockOffsetY, at: anchor.location, effectiveRange: nil) == nil,
                      let start = content.location(content.documentRange.location, offsetBy: anchor.location),
                      let end = content.location(start, offsetBy: 1),
                      let textRange = NSTextRange(location: start, end: end) else { return }
                var line = CGRect.null
                layout.enumerateTextSegments(in: textRange, type: .standard, options: []) { _, frame, _, _ in
                    line = frame
                    return false
                }
                guard !line.isNull else { return }
                let bounds = (storage.attribute(.latexBounds, at: anchor.location, effectiveRange: nil) as? NSValue)?
                    .rectValue ?? CGRect(origin: .zero, size: image.size)
                var x = origin.x + line.minX
                // mlisb: a wide table may start left of the column, as its overlay places it.
                if let native = self as? NativeTextView,
                   storage.attribute(.scrollableBlockNaturalWidth, at: anchor.location, effectiveRange: nil) != nil {
                    let room = MarkdownStyler.wideTableRoom(native.configuration)
                    let column = native.pinnedTextWidth ?? native.textContainer?.size.width ?? bounds.width
                    x += MarkdownStyler.wideTableLeftInset(width: bounds.width, column: column,
                                                           leading: room.leading, total: room.total) - room.leading
                }
                var frame = CGRect(x: x, y: origin.y + line.minY + (line.height - bounds.height) / 2,
                                   width: bounds.width, height: bounds.height)
                if storage.attribute(.scrollableBlockNaturalWidth, at: anchor.location, effectiveRange: nil) != nil {
                    // A wide table sits at the top of its line, above the scroller strip, and is cut at the view's edge.
                    frame.origin.y = origin.y + line.minY
                    frame.size.width = max(0, min(bounds.width, self.visibleRect.maxX - x))
                }
                out.append((source, frame))
            }
        }
        return out
    }
}

extension NativeTextView {
    /// mlisb: with `revealsRenderedBlocksOnDoubleClick`, a single click on a diagram, formula or
    /// image drawn in place of its source leaves the caret where it is, and a double click puts it
    /// at the start of the source, which shows it. Returns whether the click was handled.
    func revealRenderedBlockOnDoubleClick(event: NSEvent) -> Bool {
        guard configuration.revealsRenderedBlocksOnDoubleClick,
              event.modifierFlags.intersection([.shift, .command, .option, .control]).isEmpty,
              let block = renderedBlock(at: convert(event.locationInWindow, from: nil)) else { return false }
        window?.makeFirstResponder(self)
        if event.clickCount >= 2 {
            setSelectedRange(NSRange(location: block.location, length: 0))
        }
        return true
    }

    /// The source of the diagram, formula or image drawn under `point`; tables are left out.
    func renderedBlock(at point: CGPoint) -> NSRange? {
        guard let storage = textStorage, storage.length > 0 else { return nil }
        let index = min(max(0, characterIndexForInsertion(at: point)), storage.length - 1)
        let near = (storage.string as NSString).paragraphRange(for: NSRange(location: index, length: 0))
        let window = NSUnionRange(
            NSRange(location: max(0, near.location - 1), length: 0),
            NSRange(location: min(storage.length, NSMaxRange(near) + 1), length: 0)
        )
        for block in renderedBlockFrames(in: window) where block.frame.contains(point) {
            var isTable = false
            storage.enumerateAttribute(.renderedTableID, in: block.source, options: []) { value, _, stop in
                if value != nil { isTable = true; stop.pointee = true }
            }
            if !isTable { return block.source }
        }
        return nil
    }
}
