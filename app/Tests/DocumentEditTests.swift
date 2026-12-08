import XCTest
@testable import mlisb

final class DocumentEditTests: XCTestCase {
    /// The implementation over UTF-16 arrays that `Document.edit` replaced.
    private func reference(_ old: String, _ new: String) -> (range: NSRange, replacement: String) {
        let a = Array(old.utf16), b = Array(new.utf16)
        var p = 0
        while p < a.count, p < b.count, a[p] == b[p] { p += 1 }
        if p > 0, UTF16.isLeadSurrogate(a[p - 1]) { p -= 1 }
        var s = 0
        while s < a.count - p, s < b.count - p, a[a.count - 1 - s] == b[b.count - 1 - s] { s += 1 }
        if s > 0, UTF16.isTrailSurrogate(a[a.count - s]) { s -= 1 }
        return (NSRange(location: p, length: a.count - p - s),
                String(decoding: b[p..<b.count - s], as: UTF16.self))
    }

    private struct Generator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    private let pieces = ["a", "b", " ", "\n", "\r\n", "é", "ê", "日", "本", "😀", "😁", "👨‍👩‍👧", "e\u{301}", "\u{1F1E9}\u{1F1EA}"]

    private func check(_ old: String, _ new: String, file: StaticString = #filePath, line: UInt = #line) {
        let got = Document.edit(old, new)
        let applied = (old as NSString).replacingCharacters(in: got.range, with: got.replacement)
        XCTAssertTrue(applied.utf16.elementsEqual(new.utf16), "\(old.debugDescription) -> \(new.debugDescription)", file: file, line: line)
        let units = Array(old.utf16)
        for edge in [got.range.location, NSMaxRange(got.range)] where edge > 0 && edge < units.count {
            XCTAssertFalse(UTF16.isLeadSurrogate(units[edge - 1]) && UTF16.isTrailSurrogate(units[edge]),
                           "splits a pair: \(old.debugDescription) -> \(new.debugDescription)", file: file, line: line)
        }
        let expected = reference(old, new)
        XCTAssertLessThanOrEqual(got.range.length, expected.range.length, file: file, line: line)
        XCTAssertLessThanOrEqual(got.replacement.utf16.count, expected.replacement.utf16.count, file: file, line: line)
    }

    func testRandomSingleEditsAgreeWithTheReference() {
        var rng = Generator(state: 20_261_208)
        func text(_ count: Int) -> [String] { (0..<count).map { _ in pieces.randomElement(using: &rng)! } }
        for _ in 0..<5000 {
            let old = text(Int.random(in: 0...40, using: &rng))
            var new = old
            let at = Int.random(in: 0...old.count, using: &rng)
            switch Int.random(in: 0..<5, using: &rng) {
            case 0: new.insert(contentsOf: text(Int.random(in: 1...5, using: &rng)), at: at)
            case 1 where !old.isEmpty:
                let from = min(at, old.count - 1)
                new.removeSubrange(from..<min(old.count, from + Int.random(in: 1...5, using: &rng)))
            case 2 where !old.isEmpty:
                let from = min(at, old.count - 1)
                let to = min(old.count, from + Int.random(in: 1...5, using: &rng))
                new.replaceSubrange(from..<to, with: text(Int.random(in: 0...5, using: &rng)))
            case 3: new = old + text(Int.random(in: 0...3, using: &rng))
            default: new = text(Int.random(in: 0...3, using: &rng)) + old
            }
            check(old.joined(), new.joined())
        }
    }

    func testEmptyAndIdenticalStrings() {
        check("", "")
        check("", "abc")
        check("abc", "")
        check("same 😀 text", "same 😀 text")
        XCTAssertEqual(Document.edit("same", "same").range, NSRange(location: 4, length: 0))
    }

    func testSharedLeadByteOfDifferentScalarsIsNotSplit() {
        check("aéb", "aêb")
        check("日", "本")
        check("😀", "😁")
        let e = Document.edit("x😀y", "x😁y")
        XCTAssertEqual(e.range, NSRange(location: 1, length: 2))
    }
}
