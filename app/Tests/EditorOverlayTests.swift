import AppKit
import XCTest
@testable import mlisb

@MainActor final class EditorOverlayTests: XCTestCase {
    private func overlayInWindow() -> (ReviewOverlay, NSWindow) {
        let window = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: 300, height: 200),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSView(frame: window.contentLayoutRect)
        window.contentView = host
        let overlay = ReviewOverlay()
        host.addSubview(overlay)
        return (overlay, window)
    }

    func testDoesNotPollInAWindowThatIsNotVisible() {
        let (overlay, window) = overlayInWindow()
        defer { window.close() }
        XCTAssertNil(overlay.pollTask)
    }

    func testPollingEndsOnDetach() {
        let (overlay, window) = overlayInWindow()
        defer { window.close() }
        window.orderFrontRegardless()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
        // A window that never becomes visible (headless run) has nothing to stop.
        if window.occlusionState.contains(.visible) { XCTAssertNotNil(overlay.pollTask) }
        overlay.detach()
        XCTAssertNil(overlay.pollTask)
    }
}
