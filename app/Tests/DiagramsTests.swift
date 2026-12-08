import XCTest
@testable import mlisb

@MainActor final class DiagramsTests: XCTestCase {
    private struct Fail: Error {}

    /// A store whose renders fail at once (an error image), so no WebKit is involved.
    private func fixture() -> (DiagramStore, Diagrams, Diagrams) {
        let store = DiagramStore { _, _, _ in throw Fail() }
        return (store, Diagrams(store: store), Diagrams(store: store))
    }

    private func settle() async throws { try await Task.sleep(for: .milliseconds(100)) }

    func testEachDocumentChangesForItsOwnDiagram() async throws {
        let (_, first, second) = fixture()
        _ = first.image(language: "mermaid", source: "graph TD\n A-->B")
        _ = second.image(language: "d2", source: "x -> y")
        let before = (first.fingerprint(), second.fingerprint())
        try await settle()
        XCTAssertNotEqual(first.fingerprint(), before.0)
        XCTAssertNotEqual(second.fingerprint(), before.1)
    }

    func testAFinishedRenderLeavesOtherDocumentsAlone() async throws {
        let (_, first, second) = fixture()
        _ = first.image(language: "mermaid", source: "graph TD\n A-->B")
        let before = second.fingerprint()
        try await settle()
        XCTAssertEqual(second.fingerprint(), before)
        XCTAssertEqual(first.epoch, 1)
    }

    func testSharedDiagramRefreshesBoth() async throws {
        let (_, first, second) = fixture()
        _ = first.image(language: "d2", source: "x -> y")
        _ = second.image(language: "d2", source: "x -> y")
        try await settle()
        XCTAssertEqual(first.epoch, 1)
        XCTAssertEqual(second.epoch, 1)
    }

    func testCachedImageDoesNotChangeTheFingerprint() async throws {
        let (_, first, second) = fixture()
        _ = first.image(language: "d2", source: "x -> y")
        try await settle()
        let before = second.fingerprint()
        XCTAssertNotNil(second.image(language: "d2", source: "x -> y"))
        XCTAssertEqual(second.fingerprint(), before)
    }
}
