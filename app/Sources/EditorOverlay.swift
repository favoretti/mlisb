import AppKit

/// A pass-through view on the editor's text view that redraws when its text or layout changes.
class EditorOverlay: NSView {
    weak var textView: NSTextView?
    private var observers: [NSObjectProtocol] = []
    private var signature = CGPoint.zero
    private var wanted = false
    private var occlusionObserver: NSObjectProtocol?
    private(set) var pollTask: Task<Void, Never>?

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Called when the text changes, before the redraw.
    func textDidChange() {}

    /// Called when the caret or selection moves.
    func selectionDidChange() {}

    /// Adds the overlay to the editor's text view in `view`'s window, which appears a moment after the pane.
    func attach(from view: NSView, tries: Int = 0) {
        wanted = true
        guard let textView = view.window?.contentView?.editorTextView() else {
            guard tries < 30 else { return }
            Task {
                try? await Task.sleep(for: .milliseconds(100))
                if wanted { attach(from: view, tries: tries + 1) }
            }
            return
        }
        guard superview !== textView else { return }
        observers.forEach(NotificationCenter.default.removeObserver)
        self.textView = textView
        frame = textView.bounds
        autoresizingMask = [.width, .height]
        textView.addSubview(self)
        textDidChange()
        let selection = NotificationCenter.default.addObserver(
            forName: NSTextView.didChangeSelectionNotification, object: textView, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.selectionDidChange() } }
        observers = [selection] + [NSText.didChangeNotification, NSView.frameDidChangeNotification].map { name in
            NotificationCenter.default.addObserver(forName: name, object: textView, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if name == NSText.didChangeNotification { self.textDidChange() }
                    self.needsDisplay = true
                    // Layout of the edited text finishes after the notification.
                    DispatchQueue.main.async { self.needsDisplay = true }
                }
            }
        }
    }

    func detach() {
        wanted = false
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        pollTask?.cancel()
        pollTask = nil
        if let occlusionObserver { NotificationCenter.default.removeObserver(occlusionObserver) }
        occlusionObserver = nil
        removeFromSuperview()
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        updatePolling()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let occlusionObserver { NotificationCenter.default.removeObserver(occlusionObserver) }
        occlusionObserver = window.map { window in
            NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
            ) { [weak self] _ in MainActor.assumeIsolated { self?.updatePolling(redraw: true) } }
        }
        updatePolling()
    }

    /// Polls only while the overlay is in a visible window, one loop at a time.
    private func updatePolling(redraw: Bool = false) {
        pollTask?.cancel()
        pollTask = nil
        guard superview != nil, window?.occlusionState.contains(.visible) == true else { return }
        if redraw { checkLayout() }
        // The engine relays out without telling us (images, folded syntax, a new inset), so poll.
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250), tolerance: .milliseconds(100))
                guard !Task.isCancelled, let self, self.superview != nil else { return }
                self.checkLayout()
            }
        }
    }

    private func checkLayout() {
        let now = CGPoint(x: textView?.textContainerOrigin.x ?? 0,
                          y: textView?.textLayoutManager?.usageBoundsForTextContainer.height ?? 0)
        if now != signature {
            signature = now
            needsDisplay = true
        }
    }
}
