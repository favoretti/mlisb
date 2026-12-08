import Foundation
import Testing
@testable import MlisbKit

/// Rewrites needing more line edits than the minimal-script search allows.
struct ReviewScaleTests {
    private func lines(_ n: Int) -> [String] { (0..<n).map { "Line \($0) of the plan, as first written\n" } }

    @Test func manyScatteredEditsStaySeparateChanges() {
        let old = lines(6000)
        var new = old
        for i in stride(from: 0, to: 6000, by: 4) { new[i] = "Line \(i) of the plan, as now written\n" }
        let (a, b) = (old.joined(), new.joined())
        let c = TextDiff.changes(from: a, to: b)
        Invariant.diff(c, old: a, new: b, "scattered")
        #expect(c.count == 1500)
        #expect(c.allSatisfy { $0.kind == .modified && $0.wordRanges.count == 1 && $0.wordRanges[0].length == 3 })
    }

    @Test func aMovedSectionIsARemovalAndAnAddition() {
        let old = lines(4000)
        let new = Array(old[700..<2500] + old[..<700] + old[2500...])
        let (a, b) = (old.joined(), new.joined())
        let c = TextDiff.changes(from: a, to: b)
        Invariant.diff(c, old: a, new: b, "moved")
        #expect(c.map(\.kind) == [.removed, .added])
        #expect(c[0].range.location == 0 && c[0].oldText == old[..<700].joined())
        #expect((b as NSString).substring(with: c[1].range) == old[..<700].joined())
    }

    @Test func changedLineEndingsMarkOnlyTheEndings() {
        let a = lines(3000).joined(), b = a.replacingOccurrences(of: "\n", with: "\r\n")
        let c = TextDiff.changes(from: a, to: b)
        Invariant.diff(c, old: a, new: b, "crlf")
        #expect(c.count == 1 && c[0].kind == .modified && c[0].range == nsr(0, (b as NSString).length))
        #expect(c[0].wordRanges.count == 3000 && c[0].wordRanges.allSatisfy { $0.length == 1 })
    }

    @Test func rewritesBetweenTheKeptLinesAreStillFound() {
        // No line of the first half is unique, so only the second half anchors.
        let repeated = (0..<3000).map { "row \($0 % 7)\n" }
        let old = repeated + lines(3000)
        var new = (0..<3000).map { "row \($0 % 5)\n" } + lines(3000)
        new[4000] = "Line 1000 of the plan, as now written\n"
        new.remove(at: 5000)
        let (a, b) = (old.joined(), new.joined())
        let c = TextDiff.changes(from: a, to: b)
        Invariant.diff(c, old: a, new: b, "half")
        #expect(c.suffix(2).map(\.kind) == [.modified, .removed])
        #expect(c.suffix(2).map(\.oldText) == [old[4000], old[5000]])
        #expect(c.dropLast(2).allSatisfy { NSMaxRange($0.range) <= 3000 * 6 })
    }
}
