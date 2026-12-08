@testable import MlisbKit
import XCTest
@testable import mlisb

final class ReviewOverlayTests: XCTestCase {
    private func change(_ kind: TextChange.Kind, _ location: Int, _ length: Int, words: [NSRange] = []) -> TextChange {
        TextChange(kind: kind, range: NSRange(location: location, length: length), wordRanges: words, oldText: "")
    }

    private func parts(_ changes: [TextChange], _ location: Int, _ length: Int) -> [ReviewOverlay.Part] {
        ReviewOverlay.visibleParts(of: changes, in: NSRange(location: location, length: length))
    }

    func testOnlyChangesTouchingTheSpanAreKept() {
        let changes = [change(.added, 0, 10), change(.modified, 20, 10), change(.added, 40, 10), change(.added, 60, 10)]
        let got = parts(changes, 25, 20)
        XCTAssertEqual(got.map(\.change), [changes[1], changes[2]])
        XCTAssertEqual(got.map(\.range), [NSRange(location: 25, length: 5), NSRange(location: 40, length: 5)])
    }

    func testSpanInsideOneHugeChangeIsClippedToTheSpan() {
        let changes = [change(.added, 0, 1_000_000)]
        XCTAssertEqual(parts(changes, 5000, 300).map(\.range), [NSRange(location: 5000, length: 300)])
    }

    func testChangesEndingOrStartingExactlyAtTheSpanEdgeDrawNothing() {
        let changes = [change(.added, 0, 10), change(.added, 30, 10)]
        XCTAssertTrue(parts(changes, 10, 20).isEmpty)
    }

    func testRemovalsAtTheSpanEdgesAndDocumentEndAreKept() {
        let changes = [change(.removed, 9, 0), change(.removed, 10, 0), change(.removed, 30, 0), change(.removed, 31, 0)]
        XCTAssertEqual(parts(changes, 10, 20).map(\.change.range.location), [10, 30])
        let end = [change(.removed, 100, 0)]
        XCTAssertEqual(parts(end, 80, 20).count, 1)
    }

    func testZeroLengthChangeSharingALocationWithTheNextChange() {
        let changes = [change(.removed, 10, 0), change(.added, 10, 5), change(.removed, 20, 0), change(.modified, 20, 4)]
        XCTAssertEqual(parts(changes, 10, 10).map(\.change), Array(changes[...2]))
        XCTAssertEqual(parts(changes, 20, 10).map(\.change), Array(changes[2...]))
        XCTAssertEqual(parts(changes, 12, 3).map(\.change), [changes[1]])
        XCTAssertEqual(parts([change(.removed, 10, 0), change(.removed, 10, 0)], 0, 10).count, 2)
    }

    func testWordRangesAreClippedToTheSpan() {
        let words = (0..<1000).map { NSRange(location: $0 * 10, length: 4) }
        let changes = [change(.modified, 0, 10_000, words: words)]
        let got = parts(changes, 102, 30)
        XCTAssertEqual(got.count, 1)
        XCTAssertEqual(got[0].words, [NSRange(location: 102, length: 2), NSRange(location: 110, length: 4),
                                      NSRange(location: 120, length: 4), NSRange(location: 130, length: 2)])
        XCTAssertEqual(parts(changes, 106, 4)[0].words, [])
        XCTAssertNil(parts([change(.modified, 0, 50)], 0, 10)[0].words)
    }

    func testTrimmingAppliesBeforeClipping() {
        let changes = [change(.added, 0, 20)]
        let got = ReviewOverlay.visibleParts(of: changes, in: NSRange(location: 0, length: 50)) {
            NSRange(location: $0.location, length: $0.length - 1)
        }
        XCTAssertEqual(got.map(\.range), [NSRange(location: 0, length: 19)])
    }
}
