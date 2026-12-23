//
//  WideTableOverlay.swift
//  MarkdownEngine
//
//  NSScrollView subview of NativeTextView hosting a wide-table image with
//  native horizontal scrolling. Sidesteps TextKit 2's fragment surface
//  cache that defeats in-fragment custom scrolling.
//

import AppKit

// MARK: - Faint scroller

/// Legacy scroller with a fainter knob.
final class SubtleScroller: NSScroller {
    override func drawKnobSlot(in slot: NSRect, highlight: Bool) {
        // Transparent track — only the knob is drawn.
    }

    override func drawKnob() {
        let knob = rect(for: .knob)
        guard knob.width > 1, knob.height > 1 else { return }
        let thickness: CGFloat = 5
        let pill = knob.insetBy(dx: 2, dy: max(0, (knob.height - thickness) / 2))
        NSColor.secondaryLabelColor.withAlphaComponent(0.3).setFill()   // ← faintness; tweak here
        NSBezierPath(roundedRect: pill, xRadius: pill.height / 2, yRadius: pill.height / 2).fill()
    }
}

// MARK: - Overlay view

final class WideTableOverlay: NSScrollView {

    /// Hash of table source; key for offset persistence + reconcile lookup.
    let sourceID: Int

    /// Document index of the table anchor; click on image moves caret here.
    var anchorTextLocation: Int {
        didSet { cellsView.anchorTextLocation = anchorTextLocation }  // mlisb
    }

    /// Weak parent ref for offset persistence + caret forwarding.
    weak var ownerTextView: NativeTextView?

    /// Table's left-edge offset (breakout: text-column left); scrollable space.
    var leftContentInset: CGFloat = 0 {
        didSet {
            guard abs(contentInsets.left - leftContentInset) > 0.5 else { return }
            contentInsets = NSEdgeInsets(top: 0, left: leftContentInset, bottom: 0, right: 0)
        }
    }

    private let tableImageView: WideTableImageView
    /// mlisb: makes the cells selectable; over the image, so it takes the clicks.
    let cellsView: TableCellsView

    init(sourceID: Int, image: NSImage, ownerTextView: NativeTextView, anchorLocation: Int) {
        self.sourceID = sourceID
        self.anchorTextLocation = anchorLocation
        self.ownerTextView = ownerTextView
        self.tableImageView = WideTableImageView(frame: CGRect(origin: .zero, size: image.size))
        self.cellsView = TableCellsView(tableID: sourceID, image: image, ownerTextView: ownerTextView,
                                        anchorLocation: anchorLocation)
        tableImageView.image = image
        tableImageView.imageScaling = .scaleNone
        tableImageView.imageAlignment = .alignTopLeft
        cellsView.frame = tableImageView.bounds
        cellsView.autoresizingMask = [.width, .height]
        tableImageView.addSubview(cellsView)

        super.init(frame: .zero)

        hasHorizontalScroller = true
        hasVerticalScroller = false
        // Auto-hide: only show the scroller when the table actually overflows.
        autohidesScrollers = true
        borderType = .noBorder
        drawsBackground = false
        // Legacy scroller, fainter knob (see SubtleScroller).
        scrollerStyle = .legacy
        let subtleScroller = SubtleScroller()
        subtleScroller.scrollerStyle = .legacy
        horizontalScroller = subtleScroller
        horizontalScrollElasticity = .allowed
        verticalScrollElasticity = .none
        usesPredominantAxisScrolling = true
        horizontalScroller?.controlSize = .small
        automaticallyAdjustsContentInsets = false

        documentView = tableImageView
        tableImageView.ownerOverlay = self

        NotificationCenter.default.addObserver(
            self, selector: #selector(scrollOffsetDidChange),
            name: NSScrollView.didLiveScrollNotification, object: self
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(scrollOffsetDidChange),
            name: NSScrollView.didEndLiveScrollNotification, object: self
        )
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    deinit { NotificationCenter.default.removeObserver(self) }

    /// mlisb: after an edit TextKit only estimates the heights below it, and moves lines as it
    /// lays them out for real, in the text view's layout pass. This runs right after, so the
    /// overlay follows its table's line in the same frame.
    override func layout() {
        super.layout()
        ownerTextView?.alignWideTableOverlay(self)
    }

    /// Clamp vertical scroll to 0 on every layout — kills sub-pixel wobble.
    override func tile() {
        super.tile()
        let origin = contentView.bounds.origin
        if origin.y != 0 {
            contentView.scroll(to: NSPoint(x: origin.x, y: 0))
            reflectScrolledClipView(contentView)
        }
    }

    /// Forward everything except clearly-horizontal events to the outer
    /// document scroll. Zero-delta phase/momentum lifecycle events count
    /// as "not horizontal" so the outer scroll view still receives the
    /// gesture-ended notifications it needs to stop cleanly.
    override func scrollWheel(with event: NSEvent) {
        if abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) {
            super.scrollWheel(with: event)
        } else {
            nextResponder?.scrollWheel(with: event)
        }
    }


    /// Swap the rendered image after a restyle regenerated it.
    func updateImage(_ image: NSImage) {
        if tableImageView.image !== image {
            tableImageView.image?.recache()   // mlisb: see releaseImage
            tableImageView.image = image
            tableImageView.frame = CGRect(origin: .zero, size: image.size)
        }
        cellsView.update(image: image)  // mlisb
    }

    /// mlisb: an NSImage keeps the bitmap it was last drawn as (8 bytes a pixel under a
    /// layer-backed image view) for as long as it lives, and the text storage keeps the image.
    func releaseImage() {
        let image = tableImageView.image
        tableImageView.image = nil
        image?.recache()
    }

    var horizontalOffset: CGFloat {
        get { contentView.bounds.origin.x }
        set {
            contentView.scroll(to: NSPoint(x: max(0, newValue), y: 0))
            reflectScrolledClipView(contentView)
        }
    }

    @objc private func scrollOffsetDidChange() {
        ownerTextView?.tableHorizontalScrollOffsets[sourceID] = horizontalOffset
    }
}

// MARK: - Document view inside the overlay

/// Forwards mouseDown to caret-into-table (so clicking switches to edit mode).
final class WideTableImageView: NSImageView {

    weak var ownerOverlay: WideTableOverlay?

    override func mouseDown(with event: NSEvent) {
        guard let overlay = ownerOverlay,
              let textView = overlay.ownerTextView else {
            super.mouseDown(with: event)
            return
        }
        let location = overlay.anchorTextLocation
        let docLen = (textView.string as NSString).length
        guard location >= 0, location <= docLen else {
            super.mouseDown(with: event)
            return
        }
        textView.window?.makeFirstResponder(textView)
        textView.setSelectedRange(NSRange(location: location, length: 0))
    }
}

// MARK: - NativeTextView reconcile extension

/// mlisb: what the reconcile keeps between runs. Associated with the text view, whose stored
/// properties live in another file.
final class WideTableOverlayState {
    weak var observedClipView: NSClipView?
    var clipObservers: [NSObjectProtocol] = []
    /// Band the overlays were last matched to, in text view coordinates; null before the first run.
    var reconciledBand = CGRect.null
    /// The text's height at the last reconcile.
    var reconciledTextHeight: CGFloat = -1
    /// Paragraphs restyled since, when restyles are all that asked for the queued reconcile.
    var restyledRanges: [NSRange]?
    /// How many times the reconcile ran, and how many times a restyle turned out not to need it (tests).
    var reconcileCount = 0
    var skippedReconcileCount = 0
    /// The images of the tables in the band, wide or not: the ones that may have been drawn.
    var bandTableImages: [ObjectIdentifier: NSImage] = [:]

    func releaseTableBitmaps() {
        bandTableImages.values.forEach(MarkdownStyler.releaseTableBitmap(of:))
        bandTableImages = [:]
    }

    deinit {
        clipObservers.forEach(NotificationCenter.default.removeObserver)
        releaseTableBitmaps()
    }
}

private var wideTableOverlayStateKey: UInt8 = 0

extension NativeTextView {

    var wideTableOverlayState: WideTableOverlayState {
        if let state = objc_getAssociatedObject(self, &wideTableOverlayStateKey) as? WideTableOverlayState {
            return state
        }
        let state = WideTableOverlayState()
        objc_setAssociatedObject(self, &wideTableOverlayStateKey, state, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return state
    }

    /// mlisb: the part of the text view its scroll view shows; nil when the view does not scroll
    /// itself, and then every wide table keeps an overlay.
    var wideTableViewport: CGRect? {
        guard configuration.heightBehavior != .fitsContent,
              let clipView = enclosingScrollView?.contentView else { return nil }
        return convert(clipView.bounds, from: clipView)
    }

    /// Coalesce overlay updates to one per runloop tick (resize fires bursts).
    /// The first run is synchronous to avoid a load flash.
    /// Width-change restyles can reconcile immediately so the visible overlay
    /// never trails the storage attributes by one resize turn.
    func updateWideTableOverlays(
        immediately: Bool = false,
        layoutAlreadySettled: Bool = false,
        knownWideTableAnchorRanges: [NSRange]? = nil
    ) {
        // mlisb: no overlay is the usual state when no wide table is near the viewport, so the
        // first run is told by the band.
        if immediately || wideTableOverlayState.reconciledBand.isNull {
            pendingWideTableOverlayUpdate = false
            performWideTableOverlayUpdate(
                layoutAlreadySettled: layoutAlreadySettled,
                knownWideTableAnchorRanges: knownWideTableAnchorRanges
            )
            return
        }
        // mlisb: asked for outright, so no restyle check may skip it.
        wideTableOverlayState.restyledRanges = nil
        queueWideTableOverlayUpdate()
    }

    /// mlisb: after a restyle of `paragraphs` (every keystroke, most caret moves). Queues a
    /// reconcile that is dropped when it finds nothing an overlay shows can have changed.
    func updateWideTableOverlays(afterRestyling paragraphs: [NSRange]) {
        let state = wideTableOverlayState
        guard !state.reconciledBand.isNull else {
            updateWideTableOverlays()
            return
        }
        realignWideTableOverlaysAfterLayout()
        if pendingWideTableOverlayUpdate {
            state.restyledRanges?.append(contentsOf: paragraphs)
        } else {
            state.restyledRanges = paragraphs
            queueWideTableOverlayUpdate()
        }
    }

    private func queueWideTableOverlayUpdate() {
        if pendingWideTableOverlayUpdate { return }
        pendingWideTableOverlayUpdate = true
        RunLoop.main.perform(inModes: [.default, .eventTracking]) { [weak self] in
            guard let self else { return }
            guard self.pendingWideTableOverlayUpdate else { return }
            self.pendingWideTableOverlayUpdate = false
            let state = self.wideTableOverlayState
            if let restyled = state.restyledRanges, self.wideTableOverlaysStand(afterRestyling: restyled) {
                state.restyledRanges = nil
                state.skippedReconcileCount += 1
                return
            }
            self.performWideTableOverlayUpdate()
        }
    }

    /// mlisb: whether a restyle left every overlay right: no rendered table in the restyled
    /// paragraphs (a narrow one has no overlay, but its image is tracked), every overlay's anchor
    /// where it was, and the text as tall as before (so nothing moved, and no table came into
    /// the band).
    private func wideTableOverlaysStand(afterRestyling restyled: [NSRange]) -> Bool {
        guard let storage = textStorage, let tlm = textLayoutManager,
              let content = tlm.textContentManager else { return false }
        let state = wideTableOverlayState
        let length = storage.length
        // A restyle of the whole document is rare; the reconcile costs less than laying it out here.
        guard restyled.reduce(0, { $0 + $1.length }) <= 20_000 else { return false }
        for range in restyled {
            let clamped = NSIntersectionRange(range, NSRange(location: 0, length: length))
            guard clamped.length > 0 else { continue }
            var hasTable = false
            storage.enumerateAttribute(.scrollableBlockFullRange, in: clamped, options: []) { value, _, stop in
                if value != nil {
                    hasTable = true
                    stop.pointee = true
                }
            }
            if hasTable { return false }
        }
        for (sourceID, overlay) in wideTableOverlays {
            let location = overlay.anchorTextLocation
            guard location >= 0, location < length,
                  storage.attribute(.scrollableBlockSourceID, at: location, effectiveRange: nil) as? Int == sourceID
            else { return false }
        }
        for (id, view) in tableCellOverlays {  // mlisb
            let location = view.anchorTextLocation
            guard location >= 0, location < length,
                  storage.attribute(.renderedTableID, at: location, effectiveRange: nil) as? Int == id
            else { return false }
        }
        for range in restyled {
            let clamped = NSIntersectionRange(range, NSRange(location: 0, length: length))
            guard let start = content.location(content.documentRange.location, offsetBy: clamped.location),
                  let end = content.location(start, offsetBy: clamped.length),
                  let textRange = NSTextRange(location: start, end: end) else { return false }
            tlm.ensureLayout(for: textRange)
        }
        return tlm.usageBoundsForTextContainer.height == state.reconciledTextHeight
    }

    /// Cheap per-frame overlay reposition on width change (no layout) — keeps tables glued to the text during resize.
    func repositionWideTableOverlaysForWidthChange(insetDelta: CGFloat) {
        guard configuration.readingWidth != nil, !wideTableOverlays.isEmpty else { return }
        // Overlays live in the full-width reading-column container; span its visible width.
        let hostBounds = (superview ?? self).bounds
        for (_, overlay) in wideTableOverlays {
            var f = overlay.frame
            f.origin.x = hostBounds.minX
            f.size.width = hostBounds.width
            overlay.frame = f
            overlay.leftContentInset = max(0, overlay.leftContentInset + insetDelta)
        }
    }

    /// mlisb: overlays exist only near the viewport, so scrolling has to bring them in. The scroll
    /// view's other observers live elsewhere; this one belongs to the overlays.
    private func observeWideTableViewport() {
        let state = wideTableOverlayState
        let clipView = enclosingScrollView?.contentView
        guard state.observedClipView !== clipView else { return }
        state.clipObservers.forEach(NotificationCenter.default.removeObserver)
        state.clipObservers = []
        state.observedClipView = clipView
        guard let clipView else { return }
        clipView.postsBoundsChangedNotifications = true
        clipView.postsFrameChangedNotifications = true
        for name in [NSView.boundsDidChangeNotification, NSView.frameDidChangeNotification] {
            state.clipObservers.append(NotificationCenter.default.addObserver(
                forName: name, object: clipView, queue: nil
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.wideTableViewportDidChange() }
            })
        }
    }

    /// mlisb: has each overlay check its place in the coming layout pass (`WideTableOverlay.layout`).
    private func realignWideTableOverlaysAfterLayout() {
        for (_, overlay) in wideTableOverlays { overlay.needsLayout = true }
        for (_, view) in tableCellOverlays { view.needsLayout = true }  // mlisb
    }

    /// mlisb: puts `overlay` on the line its anchor is laid out at now. Only the vertical
    /// position: the rest changes with a width or a restyle, which the reconcile handles.
    func alignWideTableOverlay(_ overlay: WideTableOverlay) {
        guard let storage = textStorage, let bridge = layoutBridge,
              let container = bridge.firstTextContainer, let host = overlay.superview else { return }
        let location = overlay.anchorTextLocation
        guard location >= 0, location < storage.length,
              storage.attribute(.scrollableBlockSourceID, at: location, effectiveRange: nil) as? Int
                == overlay.sourceID else { return }
        let anchorRect = bridge.boundingRect(
            forCharacterRange: NSRange(location: location, length: 1), in: container
        )
        guard !anchorRect.isEmpty else { return }
        let y = convert(NSPoint(x: 0, y: textContainerOrigin.y + anchorRect.minY), to: host).y
        guard abs(overlay.frame.minY - y) > 0.01 else { return }
        host.setNeedsDisplay(overlay.frame)
        overlay.setFrameOrigin(NSPoint(x: overlay.frame.minX, y: y))
        host.setNeedsDisplay(overlay.frame)
    }

    private func wideTableViewportDidChange() {
        guard let viewport = wideTableViewport, viewport.height > 0 else { return }
        realignWideTableOverlaysAfterLayout()
        let band = wideTableOverlayState.reconciledBand
        // Half a viewport of overlays is still ahead in both directions: nothing to do.
        if !band.isNull,
           band.minY <= viewport.minY - viewport.height / 2,
           band.maxY >= viewport.maxY + viewport.height / 2 {
            return
        }
        // Queued run-loop blocks run before the next display, so a jump past the band (find, an
        // outline click) gets its overlays in the frame that shows it.
        updateWideTableOverlays()
    }

    /// mlisb: the characters whose layout fragments reach into `band` (text container
    /// coordinates). Lays out those fragments only, never the document.
    private func characterRange(
        coveringBand band: CGRect,
        in tlm: NSTextLayoutManager
    ) -> NSRange {
        let document = tlm.documentRange
        let start: NSTextLocation = tlm.textLayoutFragment(for: CGPoint(x: 1, y: band.midY))?
            .rangeInElement.location
            ?? tlm.textViewportLayoutController.viewportRange?.location
            ?? (band.midY <= 0 ? document.location : document.endLocation)
        var lower = start
        var upper = start
        tlm.enumerateTextLayoutFragments(from: start, options: [.reverse, .ensuresLayout]) { fragment in
            lower = fragment.rangeInElement.location
            return fragment.layoutFragmentFrame.minY > band.minY
        }
        tlm.enumerateTextLayoutFragments(from: start, options: [.ensuresLayout]) { fragment in
            upper = fragment.rangeInElement.endLocation
            return fragment.layoutFragmentFrame.maxY < band.maxY
        }
        let location = tlm.offset(from: document.location, to: lower)
        let end = tlm.offset(from: document.location, to: upper)
        return NSRange(location: location, length: max(0, end - location))
    }

    /// Walk storage; create / position / destroy overlays to match attrs.
    func performWideTableOverlayUpdate(
        layoutAlreadySettled: Bool = false,
        knownWideTableAnchorRanges: [NSRange]? = nil
    ) {
        guard let storage = textStorage,
              let bridge = layoutBridge,
              let container = bridge.firstTextContainer,
              let tlm = textLayoutManager else {
            removeAllWideTableOverlays()
            return
        }

        let containerWidth = container.size.width
        guard containerWidth.isFinite, containerWidth > 0 else { return }
        // Breakout: tables span full width, flush with the text column's left.
        let breakout = configuration.readingWidth != nil
        // Breakout host: the full-width reading-column container, else the text view itself.
        let host: NSView = breakout ? (superview ?? self) : self
        let hostBounds = host.bounds

        let state = wideTableOverlayState
        observeWideTableViewport()
        state.reconcileCount += 1
        state.restyledRanges = nil
        defer { state.reconciledTextHeight = tlm.usageBoundsForTextContainer.height }

        // mlisb: only anchors within one viewport height of the viewport get an overlay: each one
        // is a scroll view and, once shown, the table's pixels.
        let overlayT0 = DispatchTime.now().uptimeNanoseconds
        var searchRange = NSRange(location: 0, length: storage.length)
        if let viewport = wideTableViewport {
            state.reconciledBand = viewport.insetBy(dx: 0, dy: -viewport.height)
            guard viewport.height > 0 else {
                removeWideTableOverlays(keeping: [], from: host)
                return
            }
            let bandRange = characterRange(
                coveringBand: state.reconciledBand.offsetBy(dx: 0, dy: -textContainerOrigin.y),
                in: tlm
            )
            searchRange = NSIntersectionRange(searchRange, bandRange)
            noteTableImages(in: searchRange, of: storage)
        } else {
            state.reconciledBand = .infinite
            // Settle layout before measuring — stale fragments would yield wrong anchor Ys.
            if !layoutAlreadySettled {
                tlm.ensureLayout(for: tlm.documentRange)
            }
        }
        PerfTrace.stamp("wideTableOverlay.ensureLayout(band)",
                        Double(DispatchTime.now().uptimeNanoseconds - overlayT0) / 1_000_000,
                        "band=\(searchRange.length) docLen=\(storage.length)")

        let anchorRanges: [NSRange]
        if let knownWideTableAnchorRanges {
            anchorRanges = knownWideTableAnchorRanges.filter {
                $0.location >= searchRange.location && $0.location < NSMaxRange(searchRange)
            }
        } else {
            // Ordinary edits do not carry table results, so discover the
            // anchors. Width restyles pass their exact new anchor set.
            var discovered: [NSRange] = []
            storage.enumerateAttribute(
                .scrollableBlockSourceID,
                in: searchRange,
                options: []
            ) { value, attrRange, _ in
                if value is Int { discovered.append(attrRange) }
            }
            anchorRanges = discovered
        }

        var seenSourceIDs: Set<Int> = []

        for attrRange in anchorRanges {
            guard attrRange.location != NSNotFound,
                  attrRange.location >= 0,
                  attrRange.length > 0,
                  attrRange.length <= storage.length,
                  attrRange.location <= storage.length - attrRange.length,
                  let sourceID = storage.attribute(
                    .scrollableBlockSourceID,
                    at: attrRange.location,
                    effectiveRange: nil
                  ) as? Int,
                  let image = storage.attribute(
                    .latexImage,
                    at: attrRange.location,
                    effectiveRange: nil
                  ) as? NSImage else { continue }
            seenSourceIDs.insert(sourceID)

            let anchorRect = bridge.boundingRect(forCharacterRange: attrRange, in: container)
            guard !anchorRect.isEmpty else { continue }

            let totalHeight = (storage.attribute(.scrollableBlockTotalHeight, at: attrRange.location, effectiveRange: nil) as? CGFloat) ?? image.size.height
            // In breakout the overlay lives in the container and spans its visible width,
            // so the column's left edge is measured from the container's visible left.
            let anchorTopLeft = NSPoint(x: textContainerOrigin.x + anchorRect.minX,
                                        y: textContainerOrigin.y + anchorRect.minY)
            let anchorInHost = convert(anchorTopLeft, to: host)
            let columnLeft = breakout ? anchorInHost.x - hostBounds.minX : anchorTopLeft.x
            // mlisb: the room beside the column, on both sides, and the table centred in it when it fits.
            let column = pinnedTextWidth ?? containerWidth
            let room = MarkdownStyler.wideTableRoom(configuration)
            let overlayFrame: NSRect = breakout
                ? NSRect(x: hostBounds.minX, y: anchorInHost.y, width: hostBounds.width, height: totalHeight)
                : NSRect(x: columnLeft - room.leading, y: anchorTopLeft.y, width: column + room.total, height: totalHeight)
            // Breakout: table starts at the text column's left edge; the left margin is scrollable space.
            let leftContentInset: CGFloat = breakout
                ? max(0, columnLeft)
                : MarkdownStyler.wideTableLeftInset(width: image.size.width, column: column,
                                                    leading: room.leading, total: room.total)

            if let existing = wideTableOverlays[sourceID] {
                if !existing.frame.equalTo(overlayFrame) {
                    // Invalidate both old + new region so the vacated area redraws.
                    host.setNeedsDisplay(existing.frame)
                    existing.frame = overlayFrame
                    host.setNeedsDisplay(overlayFrame)
                }
                existing.leftContentInset = leftContentInset
                existing.updateImage(image)
                existing.anchorTextLocation = attrRange.location
            } else {
                let overlay = WideTableOverlay(
                    sourceID: sourceID, image: image,
                    ownerTextView: self, anchorLocation: attrRange.location
                )
                overlay.frame = overlayFrame
                overlay.leftContentInset = leftContentInset
                host.addSubview(overlay)
                wideTableOverlays[sourceID] = overlay
                let savedOffset = tableHorizontalScrollOffsets[sourceID] ?? 0
                if savedOffset > 0 { overlay.horizontalOffset = savedOffset }
            }
        }

        removeWideTableOverlays(keeping: seenSourceIDs, from: host)
        updateTableCellOverlays(in: searchRange, column: pinnedTextWidth ?? containerWidth)
        // mlisb: the layout pass that follows may still move the lines.
        realignWideTableOverlaysAfterLayout()
    }

    /// mlisb: a table drawn by its line (one that fits the column) gets a view over it that makes
    /// its cells selectable, as a wide table's overlay does. It takes clicks on the table only:
    /// a click beside it reaches the line and puts the caret in the table's source, a deliberate
    /// shortcut to the Markdown.
    private func updateTableCellOverlays(in searchRange: NSRange, column: CGFloat) {
        guard let storage = textStorage, let bridge = layoutBridge, let container = bridge.firstTextContainer else { return }
        var seen: Set<Int> = []
        storage.enumerateAttribute(.scrollableBlockFullRange, in: searchRange, options: []) { value, anchor, _ in
            guard value != nil, anchor.length > 0,
                  storage.attribute(.scrollableBlockSourceID, at: anchor.location, effectiveRange: nil) == nil,
                  let id = storage.attribute(.renderedTableID, at: anchor.location, effectiveRange: nil) as? Int,
                  let image = storage.attribute(.latexImage, at: anchor.location, effectiveRange: nil) as? NSImage,
                  let picture = renderedBlockFrames(in: NSRange(location: anchor.location, length: 1)).first?.frame
            else { return }
            let line = bridge.boundingRect(forCharacterRange: NSRange(location: anchor.location, length: 1), in: container)
            seen.insert(id)
            let frame = CGRect(x: picture.minX, y: picture.minY, width: max(picture.width, column), height: picture.height)
            let view: TableCellsView
            if let existing = tableCellOverlays[id] {
                view = existing
            } else {
                view = TableCellsView(tableID: id, image: image, ownerTextView: self, anchorLocation: anchor.location)
                addSubview(view)
                tableCellOverlays[id] = view
            }
            if !view.frame.equalTo(frame) { view.frame = frame }
            view.anchorTextLocation = anchor.location
            view.verticalOffset = picture.minY - (textContainerOrigin.y + line.minY)
            view.update(image: image)
        }
        removeTableCellOverlays(keeping: seen)
    }

    private func removeTableCellOverlays(keeping kept: Set<Int>) {
        for (id, view) in tableCellOverlays where !kept.contains(id) {
            keepKeyboard(from: view)
            view.removeFromSuperview()
            tableCellOverlays.removeValue(forKey: id)
        }
    }

    /// mlisb: a table's view that goes while it has the keyboard (its table now shows its
    /// source, or left the band) hands the keyboard back to the text view.
    private func keepKeyboard(from view: NSView) {
        guard let responder = window?.firstResponder as? NSView, responder === view || responder.isDescendant(of: view)
        else { return }
        window?.makeFirstResponder(self)
    }

    /// mlisb: puts a table's cell view on the line its anchor is laid out at now.
    func alignTableCellsOverlay(_ view: TableCellsView) {
        guard let storage = textStorage, let bridge = layoutBridge,
              let container = bridge.firstTextContainer else { return }
        let location = view.anchorTextLocation
        guard location >= 0, location < storage.length,
              storage.attribute(.renderedTableID, at: location, effectiveRange: nil) as? Int == view.tableID
        else { return }
        let anchorRect = bridge.boundingRect(forCharacterRange: NSRange(location: location, length: 1), in: container)
        guard !anchorRect.isEmpty else { return }
        let y = textContainerOrigin.y + anchorRect.minY + view.verticalOffset
        guard abs(view.frame.minY - y) > 0.01 else { return }
        view.setFrameOrigin(NSPoint(x: view.frame.minX, y: y))
    }

    /// mlisb: a table drawn by its layout fragment keeps a bitmap just as one in an overlay
    /// does. The tables in the band are the ones that can have been drawn; one that left it (or
    /// was replaced by a restyle) gives its bitmap up.
    private func noteTableImages(in range: NSRange, of storage: NSTextStorage) {
        let state = wideTableOverlayState
        var inBand: [ObjectIdentifier: NSImage] = [:]
        storage.enumerateAttribute(.scrollableBlockFullRange, in: range, options: []) { value, attrRange, _ in
            guard value != nil,
                  let image = storage.attribute(.latexImage, at: attrRange.location, effectiveRange: nil) as? NSImage
            else { return }
            inBand[ObjectIdentifier(image)] = image
        }
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        for (id, image) in inBand where state.bandTableImages[id] == nil {
            MarkdownStyler.noteTableImageShown(image, scale: scale)
        }
        for (id, image) in state.bandTableImages where inBand[id] == nil {
            MarkdownStyler.releaseTableBitmap(of: image)
        }
        state.bandTableImages = inBand
    }

    /// mlisb: an overlay that goes (its table left the band, or the document) leaves its
    /// horizontal offset for the one that replaces it and gives up the table's pixels.
    private func removeWideTableOverlays(keeping kept: Set<Int>, from host: NSView?) {
        for (sourceID, overlay) in wideTableOverlays where !kept.contains(sourceID) {
            keepKeyboard(from: overlay)  // mlisb
            host?.setNeedsDisplay(overlay.frame)
            let offset = overlay.horizontalOffset
            tableHorizontalScrollOffsets[sourceID] = offset > 0 ? offset : nil
            overlay.removeFromSuperview()
            overlay.releaseImage()
            wideTableOverlays.removeValue(forKey: sourceID)
        }
    }

    /// Drop all overlays synchronously (file switch path).
    func removeAllWideTableOverlays() {
        for (_, overlay) in wideTableOverlays {
            keepKeyboard(from: overlay)  // mlisb
            overlay.removeFromSuperview()
            overlay.releaseImage()
        }
        wideTableOverlays.removeAll()
        removeTableCellOverlays(keeping: [])  // mlisb
        // mlisb: the next document's first reconcile runs at once, as on load.
        wideTableOverlayState.reconciledBand = .null
        wideTableOverlayState.releaseTableBitmaps()
    }
}
