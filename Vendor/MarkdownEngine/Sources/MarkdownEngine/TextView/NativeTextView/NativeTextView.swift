//
//  NativeTextView.swift
//  MarkdownEngine
//
//  Created by Luca Chen on 18.02.26.
//
//  AppKit `NSTextView` subclass used by the markdown editor. Stored state
//  lives here; behavior is split across `NativeTextView+<Feature>.swift`
//  files in this folder (frame & overscroll, caret workarounds, click remap,
//  paste handling, drag-select boost, task checkbox, spelling policy, Writing
//  Tools).
//
//  Bottom-overscroll math lives in `BottomOverscrollPolicy.swift`.
//  Pasteboard image inspection lives in `PasteboardImageReader.swift`.
//

import AppKit
import UniformTypeIdentifiers

final class NativeTextView: NSTextView {
    // MARK: Frame & overscroll state
    var baseContentHeight: CGFloat = 0
    var activeBottomOverscroll: CGFloat = 0
    var isApplyingManagedFrameSize = false
    /// Set on switch/resize: the next height measure lays the whole document out.
    var pendingFullLayoutMeasure = false
    /// mlisb: `baseContentHeight` comes from a full layout (or from one plus the edits since), not
    /// from TextKit's estimate. While it does, TextKit's own frame proposals are not measured.
    var heightIsMeasured = false
    /// mlisb: the unrounded bottom of the content that `baseContentHeight` was derived from.
    var measuredContentBottom: CGFloat = 0
    /// mlisb: a paragraph below the viewport, by its distance from the end of the text, and the
    /// height from its top to the content bottom. Edits above it leave both unchanged, so the
    /// new height is its new top plus `tail`, with nothing below the viewport laid out.
    var contentHeightAnchor: (distanceFromEnd: Int, tail: CGFloat)?
    /// mlisb: the lowest character edited since the height was measured, counted from the end
    /// of the text; nil when nothing was.
    var heightDirtyFromEnd: Int?
    /// mlisb: the last walk from the head (`ensureVisibleLayout`), while no edit has come since:
    /// the paragraph it stopped at, by distance from the end of the text, and that paragraph's
    /// top. `through` 0 with no top: it reached the end.
    var headWalk: (through: Int, stopMinY: CGFloat?)?
    var heightMeasureScheduled = false
    /// mlisb: a layout pass of ours is running; TextKit's frame proposals during it are not
    /// measured on the spot (`heightEchoWasDeferred` notes one that came after an edit).
    var isDeferringHeightEcho = false
    var heightEchoWasDeferred = false
    /// mlisb: test seam. Whole-document layouts asked for by height measures and rebuilds.
    var fullLayoutPassCount = 0
    /// mlisb: test seam. Style passes over the whole document (rebuilds and full restyles).
    var fullStylePassCount = 0
    /// Coalesces wide-table overlay updates to once per runloop (resize fires many per frame).
    var pendingWideTableOverlayUpdate = false
    /// Coalesces table restyles to the latest width once per run-loop turn.
    var pendingTableWidthChangeUpdate = false
    /// mlisb: when the last programmatic width change came or its table update ended, to spot an
    /// animated resize.
    var lastProgrammaticWidthChange: TimeInterval = 0
    var widthChangeNotedThisTurn = false
    var widthSettleTimer: Timer?
    /// mlisb: an animated resize is under way; full-layout height measures wait for it to end.
    var isSettlingWidth = false
    var suppressAutoRevealOnce: Bool = false
    // Set by clickedOnLink during a mouseDown: did the delegate fire (so
    // mouseDown can re-dispatch a click AppKit dropped), and did it navigate
    // (so the pre-click caret is restored — a link click isn't caret placement).
    var linkClickDidFire = false
    var linkClickDidNavigate = false

    /// mlisb: set by the first rebuild. `makeNSView` loads no text; the first update pass does.
    var hasLoadedDocument = false

    /// mlisb: the text shows paragraph lines joined (`SoftBreaks`); what leaves the view is converted back.
    var joinsLines = false

    /// mlisb: the width ordinary text keeps when the view reaches past the text column into the
    /// room on its right (`wideTableOverflow`), which code blocks use; nil when there is none.
    var pinnedTextWidth: CGFloat?
    /// mlisb: the pinned width the paragraphs were last handed to layout with.
    private var layoutPinnedTextWidth: CGFloat?

    /// mlisb: how far the view reaches past the right edge of the text column.
    var extraRoom: CGFloat { pinnedTextWidth == nil ? 0 : max(0, configuration.wideTableOverflow) }

    /// mlisb: with room beside the column, the view reaches into it (code blocks use it) and ordinary
    /// text is held to the column's width. In a wide window that width stays put while it resizes, so
    /// the paragraphs are only laid out again when the column itself changes. Returns whether it did.
    func updatePinnedTextWidth(clipWidth: CGFloat) -> Bool {
        let column = clipWidth - 2 * textContainerInset.width
        let pinned: CGFloat? = configuration.readingWidth == nil && configuration.wideTableOverflow > 0.5 && column > 0
            ? column : nil
        let changed = switch (pinned, pinnedTextWidth) {
        case (nil, nil): false
        case let (new?, old?): abs(new - old) > 0.5
        default: true
        }
        guard changed else { return false }
        pinnedTextWidth = pinned
        // The paragraphs are handed to layout again (see +LayoutParagraphs); their styling stands.
        DispatchQueue.main.async { [weak self] in
            guard let self, let storage = textStorage, storage.length > 0 else { return }
            // The inset and the clip width arrive one after the other, so the width can change
            // and change back within one turn.
            guard pinnedTextWidth != layoutPinnedTextWidth else { return }
            layoutPinnedTextWidth = pinnedTextWidth
            storage.beginEditing()
            storage.edited(.editedAttributes, range: NSRange(location: 0, length: storage.length), changeInLength: 0)
            storage.endEditing()
            // Measure the new height now: left to lazy layout it changes on every scroll step, and
            // each change hides the overlay scroller.
            if let scrollView = enclosingScrollView { recalcOverscroll(for: scrollView, debugTag: "?") }
        }
        return true
    }

    // MARK: Configuration
    var configuration: MarkdownEditorConfiguration = .default {
        didSet {
            overscrollPercent = configuration.overscroll.percent
            maxOverscrollPoints = configuration.overscroll.maxPoints
            minOverscrollPoints = configuration.overscroll.minPoints
        }
    }
    var overscrollPercent: CGFloat = MarkdownEditorConfiguration.default.overscroll.percent
    var maxOverscrollPoints: CGFloat = MarkdownEditorConfiguration.default.overscroll.maxPoints
    var minOverscrollPoints: CGFloat = MarkdownEditorConfiguration.default.overscroll.minPoints

    // MARK: Editor wiring
    var onPasteImage: ((NSPasteboard) -> String?)?
    /// Files dropped onto the text (`NativeTextView+FileDrop`). Only whether one is
    /// set changes the registered drag types.
    var fileDrop: EditorFileDrop? {
        didSet {
            guard (oldValue == nil) != (fileDrop == nil) else { return }
            updateDragTypeRegistration()
            (superview as? NativeTextViewContainer)?.updateFileDropRegistration()
        }
    }
    /// The files of the drag in progress, read once per drag (`draggedFiles(for:)`).
    var draggedFilesCache: (key: String, files: DraggedFiles?)?
    var onFocusChange: ((Bool) -> Void)?
    private var reportedFocus = false
    /// `nil` preserves AppKit-owned focus. A value represents the latest
    /// explicit host request and stays pending until the view has a window.
    var requestedFocus: Bool? {
        didSet {
            guard requestedFocus != oldValue else { return }
            hasPendingFocusRequest = requestedFocus != nil
        }
    }
    private var hasPendingFocusRequest = false
    weak var layoutBridge: LayoutBridge?
    var baseFont: NSFont = NSFont.systemFont(ofSize: NSFont.systemFontSize)

    // MARK: Caret-workaround state
    var caretIndicatorObservation: NSKeyValueObservation?
    weak var observedCaretIndicator: NSView?
    var isApplyingCaretShift: Bool = false
    /// From a drag entering the text until it leaves, drops or ends. AppKit shows the
    /// drop point with the caret's own indicator, so the caret workarounds, which place
    /// it by the SELECTION, stay out: they pinned the drop point to the selection's line.
    var isTrackingDrag = false

    // MARK: Drag-select state
    var dragStartMouseScreenLoc: NSPoint?

    // MARK: Placeholder state
    /// Click-through ghost-text label shown while the document is empty;
    /// managed by `NativeTextView+Placeholder.swift`.
    weak var placeholderView: PlaceholderLabelView?

    // MARK: Cursor exclusion
    /// Embedder-supplied predicate that suppresses the I-beam cursor in edit mode.
    /// Called on every mouse-move with the event location in window coordinates.
    /// Return `true` to show the arrow cursor instead of the edit-mode I-beam.
    var isCursorExcluded: ((CGPoint) -> Bool)?

    // MARK: Wide-table overlay state
    /// Live NSScrollView per wide table; keyed by source-ID hash.
    var wideTableOverlays: [Int: WideTableOverlay] = [:]
    /// Persisted horizontal scroll offset per wide table; survives restyles.
    var tableHorizontalScrollOffsets: [Int: CGFloat] = [:]
    /// mlisb: the view over each table drawn by its line, near the viewport; keyed by table id.
    var tableCellOverlays: [Int: TableCellsView] = [:]

    /// While Writing Tools slide the text below an edit into place: the rest of the
    /// edited paragraph; fragments from its end on are not drawn (`NativeTextView+WritingTools`).
    var writingToolsHiddenRemainder: NSTextRange?
    /// Where each Writing Tools context starts in the document: its ranges are
    /// relative to it (a proofread's context is one paragraph, a rewrite's the document).
    var writingToolsContextStarts: [UUID: Int] = [:]

    /// Set by a layout fragment while it draws selected text that sits on an
    /// opaque fill: the fill hides the selection highlight, so the glyphs keep
    /// their own colour instead of `selectedTextColor` (#215). TextKit reads the
    /// getter below while it draws.
    var drawsSelectedTextInOwnColors = false

    override var selectedTextAttributes: [NSAttributedString.Key: Any] {
        get {
            var attributes = super.selectedTextAttributes
            if drawsSelectedTextInOwnColors { attributes[.foregroundColor] = nil }
            return attributes
        }
        set { super.selectedTextAttributes = newValue }
    }

    /// Whether the view held the keyboard when it last left a window.
    private var heldFocusOnRemoval = false
    /// Set when a parked editor is handed out again (`parkingKey`): the view
    /// takes the keyboard back if it had it, or ⌘Z after the way back goes to
    /// the window and does nothing.
    var returnsFocusAfterParking = false

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if let window, window !== newWindow {
            heldFocusOnRemoval = window.firstResponder === self
            NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: window)
            reportFocusLossOnRemoval()
        }
        super.viewWillMove(toWindow: newWindow)
    }

    // mlisb: every storage edit marks the height for a new measure (`NativeTextView+FrameAndOverscroll`).
    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        guard let textStorage else { return }
        let name = NSTextStorage.didProcessEditingNotification
        NotificationCenter.default.removeObserver(self, name: name, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(storageDidProcessEditing(_:)), name: name, object: textStorage)
    }

    // mlisb: the inset moves the wrap width and is part of the height.
    override var textContainerInset: NSSize {
        didSet {
            guard textContainerInset != oldValue else { return }
            noteContentHeightChanged(fromEnd: 0)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window {
            NotificationCenter.default.addObserver(
                self, selector: #selector(focusWindowWillClose(_:)),
                name: NSWindow.willCloseNotification, object: window
            )
        }
        reconcileRequestedFocus()
        if window != nil, returnsFocusAfterParking {
            returnsFocusAfterParking = false
            guard heldFocusOnRemoval else { return }
            // One turn later, and only if nothing else is being typed into (a new
            // note's title field). Not "the window holds it": a SwiftUI screen that
            // took focus leaves it on the hosting view when it goes.
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window, !(window.firstResponder is NSText) else { return }
                window.makeFirstResponder(self)
            }
        }
    }

    @objc private func focusWindowWillClose(_ notification: Notification) {
        reportFocusLossOnRemoval()
    }

    private func reportFocusLossOnRemoval() {
        hasPendingFocusRequest = false
        guard reportedFocus else { return }
        reportedFocus = false
        onFocusChange?(false)
    }

    override func becomeFirstResponder() -> Bool {
        let didBecome = super.becomeFirstResponder()
        if didBecome && !reportedFocus {
            reportedFocus = true
            onFocusChange?(true)
        }
        return didBecome
    }

    override func resignFirstResponder() -> Bool {
        let didResign = super.resignFirstResponder()
        if didResign && reportedFocus {
            reportedFocus = false
            onFocusChange?(false)
        }
        return didResign
    }

    func reconcileRequestedFocus() {
        guard hasPendingFocusRequest, let requestedFocus, let window else { return }
        // Consume before calling AppKit: responder callbacks can update the host.
        hasPendingFocusRequest = false
        if requestedFocus {
            if window.firstResponder !== self {
                window.makeFirstResponder(self)
            }
        } else if window.firstResponder === self {
            window.makeFirstResponder(nil)
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        // Forward appearance changes to the embedder's highlighter via its registered notification.
        if let name = configuration.services.syntaxHighlighter.appearanceDidChangeNotification {
            NotificationCenter.default.post(name: name, object: self)
        }
    }

    // setMarkedText skips textDidChange, so restyle the marked paragraph to apply markdown attrs.
    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        guard hasMarkedText(),
              let coord = delegate as? NativeTextViewCoordinator else { return }
        let marked = markedRange()
        guard marked.location != NSNotFound, marked.length > 0 else { return }
        // The composition mutated the storage without textDidChange, and
        // shouldChangeTextIn's own parse re-cached the PRE-edit string at the
        // current generation — bump so the restyle below reparses instead of
        // serving that stale document (same-length composition updates).
        coord.parseGeneration &+= 1
        // Census bookkeeping never saw this mutation → next census full-scans.
        coord.backtickCensusNeedsRescan = true
        let nsText = self.string as NSString
        let paragraph = nsText.paragraphRange(for: marked)
        coord.restyleParagraphs([paragraph], in: self)
    }

    deinit { caretIndicatorObservation?.invalidate() }
}
