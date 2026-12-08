import Foundation
import Testing
@testable import MlisbKit

/// A hunk with old and new lines is split into what was added, removed and reworded.
struct ReviewSplitTests {
    private func kinds(_ old: String, _ new: String) -> [TextChange.Kind] { TextDiff.changes(from: old, to: new).map(\.kind) }
    private func text(_ c: TextChange, _ new: String) -> String { (new as NSString).substring(with: c.range) }
    private func words(_ c: TextChange, _ new: String) -> [String] { c.wordRanges.map { (new as NSString).substring(with: $0) } }

    @Test func rewrittenPlanShowsWhatWasAddedAndWhatWasReworded() {
        let (old, new) = (PlanFixture.old, PlanFixture.new)
        let changes = TextDiff.changes(from: old, to: new)
        Invariant.diff(changes, old: old, new: new, "plan")
        #expect(changes.map(\.kind) == [.modified, .added, .modified, .removed, .added, .modified])

        #expect(text(changes[0], new) == "The rollout happens in three phases, starting with the staging cluster and one canary region.\n")
        #expect(words(changes[0], new) == ["three", " and one canary region"])
        #expect(text(changes[2], new) == "- Watch the error rate for two days before each step.\n")
        #expect(words(changes[2], new) == ["two", "days before each step"])
        #expect(changes[3].oldText == "- Roll out to everyone if nothing breaks.\n")
        #expect(words(changes[5], new) == ["planning document, not in the "])

        // Every table row and new heading is inside an added change, none in a modified one.
        let ns = new as NSString
        var start = 0
        for line in new.split(separator: "\n", omittingEmptySubsequences: false) {
            defer { start += (String(line) as NSString).length + 1 }
            guard line.hasPrefix("|") || line.hasPrefix("### ") else { continue }
            let change = changes.first { NSLocationInRange(start, $0.range) }
            #expect(change?.kind == .added, "\(line)")
        }
        let added = changes.filter { $0.kind == .added }.map { text($0, new) }
        #expect(added[0].hasPrefix("### Phase 1: internal\n") && added[0].hasSuffix("| Invoice mismatches | 1 | roll back |\n\n"))
        #expect(added[1].hasPrefix("### Phase 3: everyone\n") && added[1].contains("| Friday | 100 % |"))
        #expect(ns.length == new.utf16.count)
    }

    @Test func aShortPassageReplacedByALongOneIsAddedAndRemoved() {
        let old = "intro\nold note\nend\n"
        let new = "intro\n# Heading\n\nA long paragraph that has nothing in common with it.\n\n| a | b |\n| - | - |\n| 1 | 2 |\nend\n"
        let c = TextDiff.changes(from: old, to: new)
        #expect(c.map(\.kind) == [.added, .removed])
        #expect(c[0].range == nsr(6, (new as NSString).length - 10))
        // The mark of the removal sits after the new text, not on top of its first line.
        #expect(c[1].range == nsr(NSMaxRange(c[0].range), 0) && c[1].oldText == "old note\n")
    }

    @Test func aLineReplacedByAnotherOfItsSizeStaysModified() {
        #expect(kinds("a\nd\nb\n", "a\nnew\nb\n") == [.modified])
        #expect(kinds("a\nfirst thing\nsecond thing\nb\n", "a\nunrelated words here\nand some more of them\nb\n") == [.modified])
    }

    @Test func blankLinesDoNotDecideWhichParagraphsAreCompared() {
        let old = "Apples are picked in autumn.\n\nPears keep until the winter.\n"
        let new = "Apples are picked in early autumn.\n\nQuinces need a long hot summer to ripen at all.\n\nSloes come last.\n\nPears keep until the spring.\n"
        let c = TextDiff.changes(from: old, to: new)
        #expect(c.map(\.kind) == [.modified, .added, .modified])
        #expect(words(c[0], new) == ["early "] && words(c[2], new) == ["spring"])
        #expect(text(c[1], new) == "Quinces need a long hot summer to ripen at all.\n\nSloes come last.\n\n")
    }

    @Test func wordlessLinesAreNotPairs() {
        // The rule and the fence have no words: nothing says they became the table.
        let c = TextDiff.changes(from: "a\n---\n```\nb\n", to: "a\n| x | y |\n| --- | --- |\n| one long cell | another long cell |\n| more | rows |\nb\n")
        #expect(c.map(\.kind) == [.added, .removed])
    }

    @Test func aRemovalBeforeARewordedLineJoinsIt() {
        let new = "start\nthe second line stays mostly there\nend\n"
        let c = TextDiff.changes(from: "start\nthis line goes away\nthe second line stays mostly here\nend\n", to: new)
        #expect(c.count == 1 && c[0].kind == .modified && words(c[0], new) == ["there"])
        #expect(c[0].oldText == "this line goes away\nthe second line stays mostly here\n")
    }

    @Test func aRemovalAfterARewordedLineHasItsOwnMark() {
        let new = "start\nthe first line stays mostly there\nend\n"
        let c = TextDiff.changes(from: "start\nthe first line stays mostly here\nthis line goes away\nend\n", to: new)
        #expect(c.map(\.kind) == [.modified, .removed])
        #expect(c[1].range == nsr(NSMaxRange(c[0].range), 0) && c[1].oldText == "this line goes away\n")
    }

    @Test func rowsOfATableArePairedByTheirWords() {
        let old = "| Name | Role |\n| --- | --- |\n| Ada Lovelace | analyst |\n| Grace Hopper | admiral |\n"
        let new = "| Name | Role |\n| --- | --- |\n| Alan Turing | codebreaker |\n| Ada Lovelace | first analyst |\n| Grace Hopper | rear admiral |\n| Edsger Dijkstra | structured |\n"
        let c = TextDiff.changes(from: old, to: new)
        #expect(c.map(\.kind) == [.added, .modified, .added])
        #expect(words(c[1], new) == ["first ", "rear "])
    }

    @Test func aMostlyDifferentLineInAModifiedRunIsMarkedWhole() {
        let old = "s\nalpha beta gamma delta epsilon\nzeta eta theta\ne\n"
        let new = "s\nalpha beta gamma delta EPSILON\none two three four five six\ne\n"
        let c = TextDiff.changes(from: old, to: new)
        #expect(c.count == 1 && words(c[0], new) == ["EPSILON", "one two three four five six"])
    }

    /// Hunks past the pairing limit pair the lines that share a rare word, then the lines between those.
    @Test func largeHunksArePairedThroughRareWords() {
        var rng = SeededRNG(state: 3)
        let filler = ["the", "of", "and", "plan", "step", "review"]
        func line(_ i: Int, _ tail: String) -> String {
            "Item number\(i) " + (0..<6).map { _ in filler.randomElement(using: &rng)! }.joined(separator: " ") + tail + "\n"
        }
        let oldLines = (0..<80).map { line($0, "") }
        var newLines: [String] = []
        for (i, l) in oldLines.enumerated() {
            newLines.append(String(l.dropLast()) + " changed\n")
            if i % 10 == 5 { newLines += (0..<12).map { "| brand\(i) | new\($0) | row |\n" } }
        }
        let (old, new) = (oldLines.joined(), newLines.joined())
        for limits in [TextDiff.Limits(), TextDiff.Limits(cells: 200)] {
            let c = TextDiff.changes(from: old, to: new, limits: limits)
            Invariant.diff(c, old: old, new: new, "limits \(limits.cells)")
            #expect(c.filter { $0.kind == .added }.count == 8)
            #expect(c.filter { $0.kind == .added }.allSatisfy { text($0, new).hasPrefix("| brand") && text($0, new).hasSuffix("| row |\n") })
            #expect(c.filter { $0.kind == .modified }.allSatisfy { words($0, new).allSatisfy { $0 == " changed" } })
            #expect(!c.contains { $0.kind == .removed })
        }
    }

    /// No word is rare here, and the lines are too long to compare all with all: neighbouring words pair them.
    @Test func largeHunksOfCommonWordsArePairedThroughNeighbouringWords() {
        var rng = SeededRNG(state: 8)
        let vocabulary = (0..<60).map { "word\($0)" }
        func paragraph() -> [String] { (0..<120).map { _ in vocabulary.randomElement(using: &rng)! } }
        let oldParagraphs = (0..<60).map { _ in paragraph() }
        var newLines: [String] = []
        for (i, p) in oldParagraphs.enumerated() {
            var q = p
            q[40] = "CHANGED"
            newLines.append(q.joined(separator: " ") + "\n")
            if i % 6 == 2 { newLines.append(paragraph().joined(separator: " ") + "\n") }
        }
        let (old, new) = (oldParagraphs.map { $0.joined(separator: " ") + "\n" }.joined(), newLines.joined())
        let c = TextDiff.changes(from: old, to: new, limits: TextDiff.Limits(budget: 100_000))
        Invariant.diff(c, old: old, new: new, "paragraphs")
        let modified = c.filter { $0.kind == .modified }
        let changedWords: [String] = modified.flatMap { words($0, new) }
        #expect(c.filter { $0.kind == .added }.count == 10)
        #expect(!c.contains { $0.kind == .removed })
        #expect(changedWords.filter { $0 == "CHANGED" }.count == 60)
        #expect(modified.flatMap(\.wordRanges).count == 60)
    }

    @Test func typingAtTheBorderOfTwoChangesJoinsOne() {
        let old = "a\nthe first line stays mostly here\nb\n"
        let new = "a\nthe first line stays mostly there\nfresh\nb\n"
        var r = ChangeReview(baseline: old, current: new)
        #expect(r.changes.map(\.kind) == [.modified, .added])
        let border = r.changes[1].range.location
        r.localEdit(range: nsr(border, 0), replacement: "x")
        #expect(r.changes.map(\.kind) == [.modified, .added])
        #expect(r.changes[0].range.length == border - 2 && !r.changes[0].wordRanges.isEmpty)
        #expect(r.changes[1].range == nsr(border, 7) && r.baseline == old)
    }

    @Test func caretOnARemovalMarkAtTheEndOfTheText() {
        let new = "a\nthe first line stays mostly there"
        let r = ChangeReview(baseline: "a\nthe first line stays mostly here\ngone", current: new)
        #expect(r.changes.map(\.kind) == [.modified, .removed])
        #expect(r.change(at: (new as NSString).length, in: new) == r.changes[1])
        #expect(r.change(at: (new as NSString).length - 1, in: new) == r.changes[0])
    }
}
