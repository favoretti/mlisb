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
