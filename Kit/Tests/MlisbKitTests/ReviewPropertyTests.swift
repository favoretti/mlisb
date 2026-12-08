import Foundation
import Testing
@testable import MlisbKit

/// Seeded Markdown-ish documents and agent-like rewrites of them.
struct DocGenerator {
    var rng: SeededRNG
    typealias Line = (text: String, end: String)

    static let words = ["plan", "review", "agent", "the", "of", "and", "naïve", "über", "cafe\u{301}", "😀", "👩‍👧", "日本語",
                        "step", "owner", "x", "a", "rollout", "flag", "*bold*", "`code`", "[link](u)", "2026-12-08", "42", "snake_case"]

    mutating func int(_ r: ClosedRange<Int>) -> Int { Int.random(in: r, using: &rng) }
    mutating func chance(_ percent: Int) -> Bool { int(1...100) <= percent }
    mutating func word() -> String { Self.words.randomElement(using: &rng)! }
    mutating func phrase(_ r: ClosedRange<Int>) -> String { (0..<int(r)).map { _ in word() }.joined(separator: " ") }

    mutating func content() -> String {
        switch int(0...19) {
        case 0...3: return ""
        case 4: return ["---", "}", "|", "  ", "```", "| --- | --- |"].randomElement(using: &rng)!
        case 5, 6: return String(repeating: "#", count: int(1...3)) + " " + phrase(1...4)
        case 7...9: return "| " + (0..<int(2...4)).map { _ in phrase(1...2) }.joined(separator: " | ") + " |"
        case 10, 11: return "- " + phrase(2...8)
        case 12: return chance(20) ? phrase(300...500) : phrase(20...40)
        default: return phrase(3...12) + "."
        }
    }

    mutating func document(lines: ClosedRange<Int>) -> [Line] {
        let end = chance(25) ? "\r\n" : "\n"
        var out: [Line] = (0..<int(lines)).map { _ in (content(), chance(4) ? (end == "\n" ? "\r\n" : "\n") : end) }
        if !out.isEmpty, chance(30) { out[out.count - 1].end = "" }
        return out
    }

    mutating func reworded(_ s: String) -> String {
        var parts = s.components(separatedBy: " ")
        for _ in 0..<int(1...3) {
            let i = int(0...parts.count - 1)
            switch int(0...2) {
            case 0: parts[i] = word()
            case 1: parts.insert(word(), at: i)
            default: if parts.count > 1 { parts.remove(at: i) }
            }
        }
        return parts.joined(separator: " ")
    }

    mutating func rewrite(_ old: [Line]) -> [Line] {
        var out: [Line] = []
        let end = old.first?.end.isEmpty == false ? old[0].end : "\n"
        for line in old {
            switch int(0...99) {
            case 0..<55: out.append(line)
            case 55..<68: out.append((reworded(line.text), line.end))
            case 68..<76: break
            case 76..<86: out += (0..<int(1...5)).map { _ in (content(), end) } + [line]
            case 86..<91: out.append((content(), line.end))
            case 91..<94: out.append((line.text, line.end == "\n" ? "\r\n" : "\n"))
            case 94..<97: out += (0..<int(10...30)).map { _ in (content(), end) } + [(reworded(line.text), line.end)]
            default: out += [line, line]
            }
        }
        if out.count > 4, chance(15) {
            let from = int(0...out.count - 3), moved = Array(out[from..<from + 2])
            out.removeSubrange(from..<from + 2)
            out.insert(contentsOf: moved, at: int(0...out.count))
        }
        // A line without an ending anywhere but last would join the next one.
        for i in out.indices.dropLast() where out[i].end.isEmpty { out[i].end = end }
        return out
    }

    static func text(_ lines: [Line]) -> String { lines.map { $0.text + $0.end }.joined() }

    mutating func pair(lines: ClosedRange<Int> = 0...60) -> (old: String, new: String) {
        let old = document(lines: lines)
        return (Self.text(old), Self.text(chance(5) ? document(lines: lines) : rewrite(old)))
    }
}

enum Invariant {
    static func splits(_ u: [UInt16], _ at: Int) -> Bool {
        guard at > 0, at < u.count else { return false }
        return (UTF16.isLeadSurrogate(u[at - 1]) && UTF16.isTrailSurrogate(u[at])) || (u[at - 1] == 13 && u[at] == 10)
    }

    /// The new text with every change's range put back to its old text.
    static func reconstruct(_ current: [UInt16], _ changes: [TextChange]) -> [UInt16] {
        var out = current
        for c in changes.reversed() {
            out.replaceSubrange(c.range.location..<NSMaxRange(c.range), with: Array(c.oldText.utf16))
        }
        return out
    }

    /// Sorted, disjoint, within bounds, well-formed per kind.
    static func wellFormed(_ changes: [TextChange], _ current: [UInt16], _ note: String) {
        var end = 0
        for c in changes {
            #expect(c.range.location >= end && NSMaxRange(c.range) <= current.count, "\(note): \(c.range) after \(end)")
            end = NSMaxRange(c.range)
            switch c.kind {
            case .added: #expect(c.range.length > 0 && c.oldText.isEmpty && c.wordRanges.isEmpty, "\(note)")
            case .removed: #expect(c.range.length == 0 && !c.oldText.isEmpty && c.wordRanges.isEmpty, "\(note)")
            case .modified: #expect(c.range.length > 0 && !c.oldText.isEmpty, "\(note)")
            }
        }
    }

    /// Everything a fresh diff promises.
    static func diff(_ changes: [TextChange], old: String, new: String, _ note: String) {
        let a = Array(old.utf16), b = Array(new.utf16)
        wellFormed(changes, b, note)
        #expect(reconstruct(b, changes) == a, "\(note): old text not reproduced")
        var last = -1
        for c in changes {
            // No two changes at one location: the reader steps by location.
            #expect(c.range.location > last, "\(note): shared location \(c.range.location)")
            last = c.range.location
            #expect(!splits(b, c.range.location) && !splits(b, NSMaxRange(c.range)), "\(note): split at \(c.range)")
            var at = c.range.location
            for w in c.wordRanges {
                #expect(w.length > 0 && w.location >= at && NSMaxRange(w) <= NSMaxRange(c.range), "\(note): word \(w) in \(c.range)")
                #expect(!(w.location > 0 && UTF16.isTrailSurrogate(b[w.location]) && UTF16.isLeadSurrogate(b[w.location - 1])))
                at = NSMaxRange(w)
            }
        }
    }
}

struct ReviewPropertyTests {
    static let small = TextDiff.Limits(edits: 6, cells: 40, budget: 400, tokens: 30)

    @Test func diffInvariantsOnRandomRewrites() {
        var gen = DocGenerator(rng: SeededRNG(state: 2026))
        for n in 0..<400 {
            let (old, new) = gen.pair()
            let changes = TextDiff.changes(from: old, to: new)
            Invariant.diff(changes, old: old, new: new, "case \(n)")
            #expect(TextDiff.changes(from: old, to: new) == changes, "case \(n): not deterministic")
            #expect(TextDiff.changes(from: new, to: new).isEmpty)
            let review = ChangeReview(baseline: old, current: new)
            #expect(review.changes == changes)
            #expect(review.baseline.utf16.elementsEqual(old.utf16))
        }
    }

    /// Small limits push ordinary texts through every fallback.
    @Test func diffInvariantsWhenTheSearchesGiveUp() {
        var gen = DocGenerator(rng: SeededRNG(state: 77))
        for n in 0..<400 {
            let (old, new) = gen.pair()
            for limits in [Self.small, TextDiff.Limits(edits: 2, cells: 4, budget: 16, tokens: 4)] {
                let changes = TextDiff.changes(from: old, to: new, limits: limits)
                Invariant.diff(changes, old: old, new: new, "case \(n)")
                #expect(TextDiff.changes(from: old, to: new, limits: limits) == changes, "case \(n): not deterministic")
            }
        }
    }

    @Test func steppingReachesEveryChange() {
        var gen = DocGenerator(rng: SeededRNG(state: 5))
        for n in 0..<150 {
            let (old, new) = gen.pair()
            let review = ChangeReview(baseline: old, current: new)
            var at = -1, forward: [TextChange] = []
            for _ in review.changes {
                let c = review.next(after: at)!
                forward.append(c)
                at = c.range.location
                #expect(review.change(at: at, in: new) == c, "case \(n): caret at \(at)")
            }
            #expect(forward == review.changes, "case \(n)")
            var backward: [TextChange] = []
            at = .max
            for _ in review.changes {
                backward.append(review.previous(before: at)!)
                at = backward.last!.range.location
            }
            #expect(backward == review.changes.reversed(), "case \(n)")
        }
    }

    @Test func markingReviewedOneByOneInAnyOrder() {
        var gen = DocGenerator(rng: SeededRNG(state: 11))
        for n in 0..<200 {
            let (old, new) = gen.pair()
            var review = ChangeReview(baseline: old, current: new)
            let current = Array(new.utf16)
            while !review.changes.isEmpty {
                let before = review.changes.count
                review.markReviewed(review.changes.randomElement(using: &gen.rng)!, current: new)
                #expect(review.changes.count == before - 1)
                Invariant.wellFormed(review.changes, current, "case \(n)")
                #expect(Invariant.reconstruct(current, review.changes) == Array(review.baseline.utf16), "case \(n)")
            }
            #expect(review.baseline.utf16.elementsEqual(new.utf16), "case \(n)")
        }
    }

    @Test func typingKeepsTheBaselineConsistent() {
        var gen = DocGenerator(rng: SeededRNG(state: 314))
        let typed = ["", "", "x", " ", "wörd 😀", "\n", "\r\n", "a line\nand another\n", "| cell |"]
        for n in 0..<250 {
            let (old, new) = gen.pair(lines: 0...40)
            var review = ChangeReview(baseline: old, current: new)
            var text = Array(new.utf16)
            func snap(_ i: Int) -> Int {
                let i = max(0, min(text.count, i))
                return i > 0 && i < text.count && UTF16.isTrailSurrogate(text[i]) && UTF16.isLeadSurrogate(text[i - 1]) ? i - 1 : i
            }
            for step in 0..<40 {
                var from = gen.int(0...text.count), to = from + (gen.chance(50) ? 0 : gen.int(0...12))
                if let c = review.changes.randomElement(using: &gen.rng), gen.chance(70) {
                    let (s, e) = (c.range.location, NSMaxRange(c.range))
                    switch gen.int(0...7) {
                    case 0: (from, to) = (s, s)
                    case 1: (from, to) = (e, e)
                    case 2: (from, to) = (s, e)
                    case 3: (from, to) = (gen.int(s...e), gen.int(s...e))
                    case 4: (from, to) = (s - gen.int(0...3), s + gen.int(0...3))
                    case 5: (from, to) = (e - gen.int(0...3), e + gen.int(0...3))
                    case 6:
                        // From inside this change to inside a later one.
                        let later = review.changes.last { $0.range.location >= e } ?? c
                        (from, to) = (gen.int(s...e), gen.int(later.range.location...NSMaxRange(later.range)))
                    default: (from, to) = (s, e + gen.int(0...40))
                    }
                }
                (from, to) = (snap(min(from, to)), snap(max(from, to)))
                let replacement = typed.randomElement(using: &gen.rng)!
                review.localEdit(range: NSRange(location: from, length: to - from), replacement: replacement)
                text.replaceSubrange(from..<to, with: Array(replacement.utf16))

                Invariant.wellFormed(review.changes, text, "case \(n) step \(step)")
                #expect(Invariant.reconstruct(text, review.changes) == Array(review.baseline.utf16), "case \(n) step \(step)")
                if gen.chance(8), let c = review.changes.randomElement(using: &gen.rng) {
                    review.markReviewed(c, current: String(decoding: text, as: UTF16.self))
                    #expect(Invariant.reconstruct(text, review.changes) == Array(review.baseline.utf16), "case \(n) step \(step) marked")
                }
            }
            let current = String(decoding: text, as: UTF16.self)
            while let c = review.changes.randomElement(using: &gen.rng) {
                review.markReviewed(c, current: current)
                #expect(Invariant.reconstruct(text, review.changes) == Array(review.baseline.utf16), "case \(n) marking")
            }
            #expect(review.baseline.utf16.elementsEqual(current.utf16), "case \(n)")
        }
    }

    /// The searches over the sorted changes against plain scans, also where typing left changes sharing a location.
    @Test func lookupsAgreeWithAScanOfTheChanges() {
        var gen = DocGenerator(rng: SeededRNG(state: 99))
        for n in 0..<120 {
            let (old, new) = gen.pair(lines: 0...25)
            var review = ChangeReview(baseline: old, current: new)
            var text = Array(new.utf16)
            for _ in 0..<gen.int(0...6) {
                guard let c = review.changes.randomElement(using: &gen.rng) else { break }
                // Emptying a change leaves a removal's mark where the next change starts.
                review.localEdit(range: c.range, replacement: "")
                text.removeSubrange(c.range.location..<NSMaxRange(c.range))
            }
            let current = String(decoding: text, as: UTF16.self), changes = review.changes
            for at in -1...text.count + 1 {
                let scanned = changes.first { $0.range.location <= at && at < NSMaxRange($0.range) }
                    ?? changes.first { $0.range.length == 0 && $0.range.location == at }
                    ?? changes.first { NSMaxRange($0.range) == at && at <= text.count && ![10, 13].contains(text[at - 1]) }
                #expect(review.change(at: at, in: current) == scanned, "case \(n) at \(at)")
                #expect(review.change(at: at) { at > 0 && at <= text.count ? text[at - 1] : nil } == scanned, "case \(n) at \(at)")
                #expect(review.next(after: at) == changes.first { $0.range.location > at } ?? changes.first, "case \(n) at \(at)")
                #expect(review.previous(before: at) == changes.last { $0.range.location < at } ?? changes.last, "case \(n) at \(at)")
            }
        }
    }
}
