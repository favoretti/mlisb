//
//  NativeTextView+FrameAndOverscroll.swift
//  MarkdownEngine
//
//  Created by Luca Chen on 16.03.26.
//
//  Frame-size management, content-height measurement (TextKit-2 last-fragment
//  + end-segment pattern), bottom-overscroll application, and transient-shrink
//  scroll-position restoration.
//

import AppKit

extension NativeTextView {
    /// Real content height including overscroll, excluding the click-below-text inflation.
    var scrollableContentHeight: CGFloat {
        max(ceil(baseContentHeight + activeBottomOverscroll), 0)
    }

    func recalcOverscroll(
        for scrollView: NSScrollView,
        targetWidth: CGFloat? = nil,
        debugTag: String = "?"
    ) {
        let lineHeight = layoutBridgeDefaultLineHeight(for: self.baseFont, using: layoutBridge)
        // File switch/resize forces a full layout; typing stays O(edit).
        if debugTag == "?" { pendingFullLayoutMeasure = true }
        let measured = currentBaseContentHeight(minimumHeight: lineHeight)
        let visibleHeight = scrollView.contentView.bounds.height
        let resolvedOverscroll = resolvedOverscroll(
            baseContentHeight: measured,
            visibleHeight: visibleHeight,
            lineHeight: lineHeight
        )

        let baseHeightChanged = abs(measured - baseContentHeight) > 0.5
        let overscrollChanged = abs(resolvedOverscroll - activeBottomOverscroll) > 0.5
        PerfTrace.note {
            "overscroll[\(debugTag)]: measured=\(heightIsMeasured ? 1 : 0) h=\(Int(measured))\(baseHeightChanged ? " hChanged" : "")\(overscrollChanged ? " osChanged" : "")"
        }
        guard baseHeightChanged || overscrollChanged else { return }
        baseContentHeight = measured
        activeBottomOverscroll = resolvedOverscroll
        applyManagedFrameSize(width: targetWidth ?? frame.size.width)
    }

    /// mlisb: the content height, from the cheapest source that is exact.
    /// - Nothing edited since the last measure: the stored height.
    /// - Edited, and the walk from the head reached the end of the text: everything is laid
    ///   out, so the end of the text is where TextKit says. A walk that stopped a short way
    ///   before the end is finished first.
    /// - Edited above the height anchor: the anchor's new top plus the unchanged height below.
    /// - Anything else (a pending full measure, an edit at or below the anchor, no anchor): a
    ///   full layout.
    /// TextKit's estimate is used only while a full measure is pending and cannot run yet. Away
    /// from that it is off by thousands of points once layout outside the viewport has been
    /// dropped, and following it made the frame height flip between values.
    private func currentBaseContentHeight(minimumHeight: CGFloat) -> CGFloat {
        // Laying out makes TextKit propose frame sizes; those wait for this result.
        let wasDeferring = isDeferringHeightEcho
        isDeferringHeightEcho = true
        defer {
            isDeferringHeightEcho = wasDeferring
            if !wasDeferring { heightEchoWasDeferred = false }
        }
        if !pendingFullLayoutMeasure, heightIsMeasured {
            guard heightDirtyFromEnd != nil else { return baseContentHeight }
            if headWalk == nil { ensureVisibleLayout() }
            if let bottom = contentBottomAfterEdit() {
                measuredContentBottom = bottom
                heightDirtyFromEnd = nil
                anchorContentHeight()
                return contentHeight(forBottom: bottom, minimumHeight: minimumHeight)
            }
        }
        guard canMeasureFullLayout else {
            pendingFullLayoutMeasure = true
            heightIsMeasured = false
            contentHeightAnchor = nil
            return measuredBaseContentHeight(minimumHeight: minimumHeight, forceFullLayout: false)
        }
        measuredContentBottom = measuredContentBottom(forceFullLayout: true)
        let height = contentHeight(forBottom: measuredContentBottom, minimumHeight: minimumHeight)
        pendingFullLayoutMeasure = false
        heightIsMeasured = true
        heightDirtyFromEnd = nil
        // Everything is laid out: this only picks the anchor for the current viewport.
        ensureVisibleLayout()
        return height
    }

    /// mlisb: the content bottom after edits, when the last walk from the head can answer.
    private func contentBottomAfterEdit() -> CGFloat? {
        guard let walk = headWalk, let dirty = heightDirtyFromEnd else { return nil }
        if walk.through == 0 { return measuredContentBottom(forceFullLayout: false) }
        // The walk stopped a short way before the end: lay out the rest.
        if walk.through <= 16_384, let tlm = textLayoutManager, let length = textStorage?.length,
           let stop = tlm.location(tlm.documentRange.location, offsetBy: max(length - walk.through, 0)),
           let rest = NSTextRange(location: stop, end: tlm.documentRange.endLocation) {
            tlm.ensureLayout(for: rest)
            headWalk = (0, nil)
            return measuredContentBottom(forceFullLayout: false)
        }
        guard let anchor = contentHeightAnchor, dirty > anchor.distanceFromEnd,
              let tlm = textLayoutManager, let length = textStorage?.length, length >= anchor.distanceFromEnd,
              let location = tlm.location(tlm.documentRange.location, offsetBy: length - anchor.distanceFromEnd)
        else { return nil }
        // The edit pushed the anchor below where the walk stopped: lay out what lies between.
        if walk.through > anchor.distanceFromEnd,
           let stop = tlm.location(tlm.documentRange.location, offsetBy: length - walk.through),
           let between = NSTextRange(location: stop, end: location) {
            tlm.ensureLayout(for: between)
        }
        // Enumerating alone hands back the position from before the edit; `ensureLayout` on
        // the paragraph moves it.
        var top: CGFloat?
        for pass in 0..<2 {
            var range: NSTextRange?
            tlm.enumerateTextLayoutFragments(from: location, options: [.ensuresLayout]) { fragment in
                if fragment.rangeInElement.location.compare(location) == .orderedSame {
                    range = fragment.rangeInElement
                    top = fragment.layoutFragmentFrame.minY
                }
                return false
            }
            guard let range else { return nil }
            if pass == 0 { tlm.ensureLayout(for: range) }
        }
        guard let top else { return nil }
        headWalk = (anchor.distanceFromEnd, top)
        return top + anchor.tail
    }

    /// mlisb: anchors the current height at the paragraph the last walk from the head stopped at.
    private func anchorContentHeight() {
        guard heightIsCurrent, let walk = headWalk else { return }
        contentHeightAnchor = walk.stopMinY.map { (walk.through, measuredContentBottom - $0) }
    }

    private func contentHeight(forBottom bottom: CGFloat, minimumHeight: CGFloat) -> CGFloat {
        let minimumContentHeight = ceil(max(minimumHeight, 0) + (textContainerInset.height * 2))
        return max(ceil(bottom + (textContainerInset.height * 2)), minimumContentHeight)
    }

    /// mlisb: text or attributes changed from `distance` characters before the end of the text
    /// on. The height is measured again in this turn of the run loop at the latest.
    func noteContentHeightChanged(fromEnd distance: Int) {
        heightDirtyFromEnd = min(heightDirtyFromEnd ?? .max, distance)
        headWalk = nil
        guard !heightMeasureScheduled else { return }
        heightMeasureScheduled = true
        RunLoop.main.perform(inModes: [.default, .eventTracking]) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.heightMeasureScheduled = false
                guard self.heightDirtyFromEnd != nil, let scrollView = self.enclosingScrollView else { return }
                self.recalcOverscroll(for: scrollView, debugTag: "contentChanged")
                (scrollView as? ClampedScrollView)?.clampToInsets()
            }
        }
    }

    @objc func storageDidProcessEditing(_ notification: Notification) {
        guard let storage = notification.object as? NSTextStorage, storage === textStorage else { return }
        noteContentHeightChanged(fromEnd: storage.length - NSMaxRange(storage.editedRange))
    }

    /// mlisb: whether the stored height needs no new measure.
    var heightIsCurrent: Bool { heightIsMeasured && heightDirtyFromEnd == nil && !pendingFullLayoutMeasure }

    /// mlisb: whether a pending full measure can run now. During an animated resize it waits for
    /// the width to settle, and a view with no width yet has nothing worth laying out.
    var canMeasureFullLayout: Bool { !isSettlingWidth && frame.width > 0 }

    /// Re-run the policy with the CURRENT base content height — no TextKit
    /// re-measure. For header-band changes (runs per animation frame).
    func reapplyOverscrollPolicy(for scrollView: NSScrollView) {
        let lineHeight = layoutBridgeDefaultLineHeight(for: self.baseFont, using: layoutBridge)
        let resolved = resolvedOverscroll(
            baseContentHeight: baseContentHeight,
            visibleHeight: scrollView.contentView.bounds.height,
            lineHeight: lineHeight
        )
        guard abs(resolved - activeBottomOverscroll) > 0.5 else { return }
        activeBottomOverscroll = resolved
        applyManagedFrameSize(width: frame.size.width)
    }

    /// Shared policy evaluation, including the header band stacked above the text —
    /// without it, a short text under an expanded band gets no slack.
    private func resolvedOverscroll(
        baseContentHeight: CGFloat,
        visibleHeight: CGFloat,
        lineHeight: CGFloat
    ) -> CGFloat {
        // Overscroll is a scroll-comfort affordance; meaningless without internal scrolling.
        guard configuration.heightBehavior == .scrolls else { return 0 }
        let headerHeight = (superview as? NativeTextViewContainer)?.headerHeight ?? 0
        let policy = BottomOverscrollPolicy(
            overscrollPercent: overscrollPercent,
            minOverscrollPoints: minOverscrollPoints,
            maxOverscrollPoints: maxOverscrollPoints,
            activationStartFraction: configuration.overscroll.activationStartFraction,
            activationRangeFraction: configuration.overscroll.activationRangeFraction
        )
        return policy.activeOverscroll(
            baseContentHeight: baseContentHeight,
            headerHeight: headerHeight,
            visibleHeight: visibleHeight,
            lineHeight: lineHeight
        )
    }

    func measuredBaseContentHeight(minimumHeight: CGFloat, forceFullLayout: Bool = false) -> CGFloat {
        contentHeight(forBottom: measuredContentBottom(forceFullLayout: forceFullLayout), minimumHeight: minimumHeight)
    }

    /// The unrounded bottom of the content, without the insets.
    private func measuredContentBottom(forceFullLayout: Bool) -> CGFloat {
        guard let textLayoutManager else { return 0 }

        // Partial TextKit-2 layout under-measures and oscillates; force full layout only on switch/resize.
        if forceFullLayout {
            fullLayoutPassCount += 1
            textLayoutManager.ensureLayout(for: textLayoutManager.documentRange)
        }

        let documentEnd = textLayoutManager.documentRange.endLocation

        // Lay out the last fragment; gives a max-Y fallback if enumerateTextSegments misses it.
        var fragmentMaxY: CGFloat = 0
        var visited = 0
        // Geometry of the fragment containing the document end — the extra line
        // fragment normalization below needs its frame and line boxes.
        var lastFragmentFrame: NSRect = .zero
        var lastFragmentLineBoxes: [CGRect] = []
        textLayoutManager.enumerateTextLayoutFragments(
            from: documentEnd,
            options: [.reverse, .ensuresLayout, .ensuresExtraLineFragment]
        ) { fragment in
            let frame = fragment.layoutFragmentFrame
            if visited == 0 {
                lastFragmentFrame = frame
                lastFragmentLineBoxes = fragment.textLineFragments.map { $0.typographicBounds }
            }
            fragmentMaxY = max(fragmentMaxY, frame.maxY)
            // Trailing block image draws below TextKit's height; count its surface extent so it scrolls.
            let surfaceMaxY = frame.origin.y + fragment.renderingSurfaceBounds.maxY
            if surfaceMaxY > frame.maxY + 8 { fragmentMaxY = max(fragmentMaxY, surfaceMaxY) }
            visited += 1
            return visited < 3
        }

        // End-segment maxY = authoritative document height in TextKit 2.
        let segmentRange = NSTextRange(location: documentEnd)
        textLayoutManager.ensureLayout(for: segmentRange)
        var segmentMaxY: CGFloat = 0
        var segmentMinY: CGFloat = 0
        textLayoutManager.enumerateTextSegments(
            in: segmentRange,
            type: .standard,
            options: .middleFragmentsExcluded
        ) { _, rect, _, _ in
            if rect.maxY >= segmentMaxY {
                segmentMaxY = rect.maxY
                segmentMinY = rect.minY
            }
            return true
        }

        var rawHeight = max(segmentMaxY, fragmentMaxY)

        // With a trailing "\n", the last line is TextKit's extra line fragment.
        // Its metrics follow the final newline's attributes — not the body style a
        // typed line would get — so the measured height would jump on the first
        // typed character. Normalize the empty last line to body metrics.
        if segmentMaxY > 0, let storage = textStorage, storage.mutableString.hasSuffix("\n") {
            let bodyLineHeight = ceil(layoutBridgeDefaultLineHeight(for: baseFont, using: layoutBridge))
                + configuration.paragraph.lineHeightExtraSpacing

            // TextKit omits the final paragraph's paragraphSpacing above the extra
            // line fragment but inserts it once a real character follows — add the
            // missing gap so typing stays height-neutral.
            let ns = storage.mutableString
            let lastParaRange = ns.paragraphRange(for: NSRange(location: ns.length - 1, length: 0))
            let lastParaStyle = storage.attribute(
                .paragraphStyle, at: lastParaRange.location, effectiveRange: nil
            ) as? NSParagraphStyle
            let paragraphSpacing = lastParaStyle?.paragraphSpacing ?? 0
            let prevLineBottom: CGFloat
            if lastFragmentLineBoxes.count >= 2 {
                let secondToLast = lastFragmentLineBoxes[lastFragmentLineBoxes.count - 2]
                prevLineBottom = lastFragmentFrame.minY + secondToLast.maxY
            } else {
                prevLineBottom = lastFragmentFrame.minY
            }
            let appliedGap = max(segmentMinY - prevLineBottom, 0)
            let missingSpacing = max(paragraphSpacing - appliedGap, 0)
            let normalizedEnd = segmentMinY + missingSpacing + bodyLineHeight
            if abs(rawHeight - segmentMaxY) < 0.5 {
                // The extra line itself is the bottom-most content — replace it.
                rawHeight = normalizedEnd
            } else {
                // Something else (e.g. a trailing image surface) reaches lower — keep it.
                rawHeight = max(rawHeight, normalizedEnd)
            }
        }

        return rawHeight
    }

    /// Fixed reading-column width = wrap width + horizontal insets on both sides.
    var readingColumnWidth: CGFloat {
        (configuration.readingWidth ?? 0) + configuration.textInsets.horizontal * 2
    }

    func applyManagedFrameSize(width: CGFloat) {
        let contentHeight = max(ceil(baseContentHeight + activeBottomOverscroll), 0)
        let height: CGFloat
        switch configuration.heightBehavior {
        case .scrolls:
            // The container stacks a header band ABOVE this text view, so the text view only
            // needs to fill the viewport MINUS that band for the whole document view to fill
            // the viewport on short docs (header + textView ≥ viewport).
            let headerH = (superview as? NativeTextViewContainer)?.headerHeight ?? 0
            let scrollViewHeight = max((enclosingScrollView?.contentView.bounds.height ?? 0) - headerH, 0)
            height = max(contentHeight, scrollViewHeight)
        case .fitsContent:
            height = contentHeight
        }
        // Reading column: the column keeps its fixed wrap width; its centered X is
        // owned by `centerReadingColumn` (driven from the container's restack).
        let targetWidth = configuration.readingWidth != nil ? readingColumnWidth : max(width, 0)
        let targetSize = NSSize(
            width: targetWidth,
            height: height
        )
        guard abs(targetSize.width - frame.size.width) > 0.5 || abs(targetSize.height - frame.size.height) > 0.5 else {
            return
        }
        isApplyingManagedFrameSize = true
        super.setFrameSize(targetSize)
        isApplyingManagedFrameSize = false
        // Tell the container our height changed so it can re-stack and size itself.
        // Re-entrancy is guarded inside the container.
        (superview as? NativeTextViewContainer)?.textViewDidResize()

        // Nudge SwiftUI to re-query sizeThatFits when content height changes outside
        // the text binding (e.g. image/LaTeX load, font-size change, header band).
        if configuration.heightBehavior == .fitsContent {
            enclosingScrollView?.invalidateIntrinsicContentSize()
        }
    }

    /// Re-center the column by moving its X (not resizing it) so it stays smooth during live resize.
    func centerReadingColumn(forClipWidth clipWidth: CGFloat) {
        guard configuration.readingWidth != nil,
              let container = superview as? NativeTextViewContainer else { return }
        if container.frame.size.width != clipWidth {
            var f = container.frame
            f.size.width = max(clipWidth, 0)
            container.frame = f
        }
        let originX = floor(max(0, (clipWidth - readingColumnWidth) / 2))
        let delta = originX - container.columnOriginX
        container.setColumnOriginX(originX)
        // The breakout host keeps changing width after a narrow viewport has
        // pinned the reading column to x = 0. Resize overlays on every host
        // width change, even when the column itself no longer moves.
        repositionWideTableOverlaysForWidthChange(insetDelta: delta)
        (enclosingScrollView as? ClampedScrollView)?
            .acknowledgePostLiveResizeWidthUpdate()
    }

    override func setFrameSize(_ newSize: NSSize) {
        if isApplyingManagedFrameSize {
            super.setFrameSize(newSize)
            return
        }

        guard let scrollView = enclosingScrollView else {
            baseContentHeight = max(newSize.height, 0)
            super.setFrameSize(newSize)
            return
        }

        // Fractional split-view and SwiftUI layouts are real render inputs.
        // Dropping sub-point changes leaves both the text container and a
        // width-adaptive table at the previous width.
        let widthChanged = newSize.width != frame.size.width
        if widthChanged {
            pendingFullLayoutMeasure = true   // re-wrap → re-measure height against a full layout
            // mlisb: before the re-wrap, which measures the height from inside this call.
            if (scrollView as? ClampedScrollView)?.isLiveResizeActive != true { noteProgrammaticWidthChange() }
            isApplyingManagedFrameSize = true
            super.setFrameSize(NSSize(width: newSize.width, height: frame.size.height))
            isApplyingManagedFrameSize = false
        }

        if widthChanged {
            if defersTableWidthChangeUpdate {
                pendingTableWidthChangeUpdate = true
            } else if let clampedScrollView = scrollView as? ClampedScrollView,
               clampedScrollView.requiresSynchronousTableWidthUpdate {
                // A physical AppKit resize may remain inside its nested event
                // tracking loop until mouse-up. Deferred blocks are therefore
                // not a reliable paint boundary: finish the width-dependent
                // table transaction before this resize frame returns.
                pendingTableWidthChangeUpdate = true
                flushPendingTableWidthChangeUpdate()
                clampedScrollView.acknowledgePostLiveResizeWidthUpdate()
            } else {
                // Outside live resize, collapse same-turn programmatic writes
                // into one transaction that reads the latest width.
                scheduleTableWidthChangeUpdate()
            }
        } else if heightIsCurrent || isDeferringHeightEcho {
            // mlisb: TextKit proposes its estimate of the height, which moves as it lays out and
            // drops fragments while scrolling. The measured height stands; after an edit the
            // new one is measured once the layout pass that sent this is through.
            if !heightIsCurrent { heightEchoWasDeferred = true }
            applyManagedFrameSize(width: newSize.width)
        } else {
            recalcOverscroll(
                for: scrollView,
                targetWidth: newSize.width,
                debugTag: "setFrameSize"
            )
        }
    }

    /// Schedules against both modes AppKit uses while resizing so table
    /// rendering runs at the next run-loop opportunity without a fixed delay.
    /// Width writes in the same turn collapse into one restyle that reads the
    /// latest container width.
    /// mlisb: the margin beside the text column changed while the column kept its width.
    func wideTableOverflowDidChange() {
        noteProgrammaticWidthChange()
        scheduleTableWidthChangeUpdate()
    }

    private func scheduleTableWidthChangeUpdate() {
        guard !pendingTableWidthChangeUpdate else { return }
        pendingTableWidthChangeUpdate = true
        RunLoop.main.perform(inModes: [.default, .eventTracking]) {
            [weak self] in
            MainActor.assumeIsolated {
                self?.flushPendingTableWidthChangeUpdate()
            }
        }
    }

    /// mlisb: an animated width change (a sidebar opening) comes once per frame, and measuring the
    /// height lays out the whole document. From the second turn of such a run, measures skip the
    /// full layout until no width change has come for `widthChangeSettleDelay`.
    func noteProgrammaticWidthChange() {
        guard !widthChangeNotedThisTurn else { return }
        widthChangeNotedThisTurn = true
        RunLoop.main.perform(inModes: [.default, .eventTracking]) { [weak self] in
            MainActor.assumeIsolated { self?.widthChangeNotedThisTurn = false }
        }
        let now = ProcessInfo.processInfo.systemUptime
        defer { lastProgrammaticWidthChange = now }
        guard now - lastProgrammaticWidthChange < Self.widthChangeSettleDelay else { return }
        isSettlingWidth = true
        widthSettleTimer?.invalidate()
        let timer = Timer(timeInterval: Self.widthChangeSettleDelay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.isSettlingWidth = false
                if self.pendingFullLayoutMeasure, let scrollView = self.enclosingScrollView {
                    self.recalcOverscroll(for: scrollView, debugTag: "widthSettled")
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        widthSettleTimer = timer
    }

    static let widthChangeSettleDelay: TimeInterval = 0.12

    private var defersTableWidthChangeUpdate: Bool {
        !configuration.rendersTablesDuringLiveResize
            && (enclosingScrollView as? ClampedScrollView)?.isLiveResizeActive == true
    }

    /// Applies the latest width immediately. The scroll view calls this when a
    /// live resize ends so mouse-up cannot leave a scheduled final-width tail.
    func flushPendingTableWidthChangeUpdate() {
        guard pendingTableWidthChangeUpdate, !defersTableWidthChangeUpdate else { return }
        pendingTableWidthChangeUpdate = false
        performTableWidthChangeUpdate()
        // mlisb: the next width change is part of the same run if it comes soon after this ends.
        lastProgrammaticWidthChange = ProcessInfo.processInfo.systemUptime
    }

    private func performTableWidthChangeUpdate() {
        var layoutAlreadySettled = false
        var wideTableAnchorRanges: [NSRange]?
        if configuration.readingWidth == nil {
            wideTableAnchorRanges = (delegate as? NativeTextViewCoordinator)?
                .restyleTablesForWidthChange(in: self)
            if let scrollView = enclosingScrollView {
                pendingFullLayoutMeasure = true
                recalcOverscroll(
                    for: scrollView,
                    targetWidth: frame.width,
                    debugTag: "tableWidthChange"
                )
                layoutAlreadySettled = true
            }
        }
        updateWideTableOverlays(
            immediately: true,
            layoutAlreadySettled: layoutAlreadySettled,
            knownWideTableAnchorRanges: wideTableAnchorRanges
        )
    }

    override func scrollRangeToVisible(_ range: NSRange) {
        // Runs from inside AppKit's post-edit processing — outside every
        // sequential span; accumulate so the frame stops hiding it.
        PerfTrace.accumulate("reveal") { revealRangeIfNeeded(range) }
    }

    private func revealRangeIfNeeded(_ range: NSRange) {
        if suppressAutoRevealOnce {
            suppressAutoRevealOnce = false
            return
        }
        if configuration.heightBehavior == .fitsContent {
            // The inner scroll view has no scrollable range, so the default
            // scrollRangeToVisible does nothing useful. Propagate the caret rect
            // to the enclosing (page-level) scroll view so it keeps the caret
            // on-screen. AppKit's scrollRectToVisible propagation can stall at
            // a nested NSScrollView boundary, so we walk up explicitly.
            super.scrollRangeToVisible(range)
            propagateCaretRevealToEnclosingScroller(range: range)
            return
        }
        // Only the reading column needs manual reveal; default keeps AppKit's native implementation.
        guard configuration.readingWidth != nil else {
            super.scrollRangeToVisible(range)
            return
        }
        // Explicit reveal: native scrollRangeToVisible can't position the container's centered subview.
        // A caret at the document end has no fragment at its location; step back one
        // char there so the last line's fragment is found (else nothing reveals).
        let docLength = (self.string as NSString).length
        let revealOffset = min(range.location, max(0, docLength - 1))
        guard let tlm = textLayoutManager,
              let scrollView = enclosingScrollView,
              let start = tlm.textContentManager?.location(tlm.documentRange.location, offsetBy: revealOffset) else {
            super.scrollRangeToVisible(range)
            return
        }
        tlm.enumerateTextLayoutFragments(from: start, options: [.ensuresLayout]) { fragment in
            let cv = scrollView.contentView
            let insetsTop = scrollView.contentInsets.top
            // Reveal the CARET's line, not the whole layout fragment. An active image/latex embed
            // renders its block below the source line via paragraphSpacing, so layoutFragmentFrame is
            // as tall as the image; revealing its maxY would scroll the viewport down by the block
            // height even though the caret sits on the source line at the top. Frames are text-view-
            // local; `rectInClipView` takes them into the scroll offset's space.
            var revealRect = fragment.layoutFragmentFrame
            // Reveal the ACTUAL caret location's segment (not the stepped-back revealOffset), so a
            // freshly soft-wrapped last line at the document end still scrolls into view; fall back to
            // the stepped-back offset only when the true end-of-document has no segment of its own.
            func caretSegmentRect(fallback: CGRect) -> CGRect {
                var rect = fallback
                for segOffset in [min(range.location, docLength), revealOffset] {
                    guard let segLoc = tlm.textContentManager?.location(tlm.documentRange.location, offsetBy: segOffset) else { continue }
                    var found = false
                    tlm.enumerateTextSegments(in: NSTextRange(location: segLoc), type: .standard, options: []) { _, segFrame, _, _ in
                        if segFrame.height > 0 { rect = segFrame; found = true }   // caret rect = its line, not the block
                        return false
                    }
                    if found { break }
                }
                return rect
            }
            revealRect = caretSegmentRect(fallback: revealRect)
            var frame = rectInClipView(revealRect)
            let visibleTop = cv.bounds.origin.y + insetsTop
            let visibleBottom = cv.bounds.origin.y + cv.bounds.height
            let margin: CGFloat = 24
            if frame.minY < visibleTop || frame.maxY > visibleBottom {
                // The caret's Y is the sum of the fragment heights above it;
                // while any of those are estimate-only (a table image estimates
                // as one text line, ~250pt short), the caret reads far too high
                // and typing "reveals" upward. Settle layout up to the caret
                // before trusting an out-of-view verdict — spurious ones then
                // dissolve, genuine jumps get the correct target. Free when the
                // caret is already visible (the common per-keystroke case).
                if let end = tlm.textContentManager?.location(tlm.documentRange.location, offsetBy: min(range.location + 1, docLength)),
                   let settleRange = NSTextRange(location: tlm.documentRange.location, end: end) {
                    // O(doc-start → caret) real layout — the prime suspect
                    // whenever `+reveal` dominates a frame.
                    PerfTrace.accumulate("revealSettle") { tlm.ensureLayout(for: settleRange) }
                }
                revealRect = caretSegmentRect(fallback: revealRect)
                frame = rectInClipView(revealRect)
            }
            let targetY: CGFloat
            if frame.minY < visibleTop {
                targetY = frame.minY - insetsTop - margin
            } else if frame.maxY > visibleBottom {
                targetY = frame.maxY - cv.bounds.height + margin
            } else {
                return false   // already visible (or a spurious verdict, corrected)
            }
            (scrollView as? ClampedScrollView)?.cancelPendingScrollRestore()
            cv.scroll(to: NSPoint(x: cv.bounds.origin.x, y: targetY))
            scrollView.reflectScrolledClipView(cv)
            (scrollView as? ClampedScrollView)?.clampToInsets()
            return false
        }
    }

    /// Walk the view hierarchy above the inner scroll view to find the
    /// enclosing (page-level) scroller and ask it to reveal the caret rect.
    /// Used in `.fitsContent` where the inner scroll view cannot scroll.
    private func propagateCaretRevealToEnclosingScroller(range: NSRange) {
        guard let innerScrollView = enclosingScrollView,
              let tlm = textLayoutManager,
              let start = tlm.textContentManager?.location(
                  tlm.documentRange.location, offsetBy: range.location
              ) else { return }
        // Compute the caret rect in window coordinates so we can convert it
        // into whichever enclosing scroller we find.
        var caretRect: CGRect?
        tlm.enumerateTextLayoutFragments(from: start, options: [.ensuresLayout]) { fragment in
            caretRect = fragment.layoutFragmentFrame
            return false
        }
        guard let rect = caretRect else { return }
        // To window space, so we can convert into any ancestor we find.
        let rectInWindow = convert(rect, to: nil)
        // Walk up past the inner scroll view looking for a parent NSScrollView.
        var view: NSView? = innerScrollView.superview
        while let v = view {
            if let outerScrollView = v as? NSScrollView, outerScrollView !== innerScrollView {
                guard let outerDocView = outerScrollView.documentView else { return }
                let rectInOuter = outerDocView.convert(rectInWindow, from: nil)
                outerDocView.scrollToVisible(rectInOuter)
                return
            }
            view = v.superview
        }
    }

    /// Force TextKit 2 to lay out all fragments within the current visible rect.
    /// Walks from the document head, not the viewport: a fragment's Y is the
    /// sum of the heights above it, so leaving anything above merely estimated
    /// shifts the visible content when it later settles. A viewport-scoped walk
    /// (tried as a perf win) caused content shifts, spurious caret reveals, and
    /// a bistable frame height; steady-state cost here is an enumeration over
    /// already-laid-out fragments.
    /// mlisb: it goes one viewport further down and notes the paragraph it stops at, which
    /// the height is anchored to (`contentHeightAnchor`).
    func ensureVisibleLayout() {
        guard let tlm = textLayoutManager else { return }
        let wasDeferring = isDeferringHeightEcho
        isDeferringHeightEcho = true
        let limit = visibleRect.maxY + visibleRect.height
        var stop: NSTextLayoutFragment?
        tlm.enumerateTextLayoutFragments(from: tlm.documentRange.location, options: [.ensuresLayout]) { fragment in
            if fragment.layoutFragmentFrame.minY <= limit { return true }
            stop = fragment
            return false
        }
        isDeferringHeightEcho = wasDeferring

        if let stop, let length = textStorage?.length {
            let distance = length - tlm.offset(from: tlm.documentRange.location, to: stop.rangeInElement.location)
            headWalk = (distance, stop.layoutFragmentFrame.minY)
        } else {
            headWalk = (0, nil)
        }
        anchorContentHeight()

        // A frame proposal that came during the walk, after an edit: measure now.
        if !wasDeferring, heightEchoWasDeferred {
            heightEchoWasDeferred = false
            if !heightIsCurrent, let scrollView = enclosingScrollView {
                recalcOverscroll(for: scrollView, debugTag: "setFrameSize")
            }
        }
    }
}
