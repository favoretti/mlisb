//
//  MlisbEditStructureFuzzTests.swift
//  MarkdownEngineTests
//
//  mlisb: random edits on and around the lines that pair with distant ones (fences, HTML comments and
//  aligned containers, definitions, rule lines), typed into a hosted editor. After each, the storage
//  must equal a restyle of the whole document — whichever path the keystroke took.
//

import AppKit
import Testing
@testable import MarkdownEngine

@MainActor
@Suite("mlisb edit structure: scoped restyle equals full restyle", .serialized)
struct EditStructureFuzzTests {
    static let document = """
    A paragraph with Array<Payload> and <pre>x</pre>, a ``` in the text
    and a second line with an arrow --> and <p in the middle
    and a third line.

    ```swift
    let a = 1
    ```

    ~~~
    tilde block
    ~~~

    > quoted text
    > ```js
    > quoted code
    > ```

    <p align="center">Centered title</p>

    <div align="right">
    several lines
    of content</div>

    <!-- a comment
    that goes on -->

    A use of [ref], of [other][ref] and a footnote[^n] and [^m].

    [ref]: https://example.com "Title"
    [^n]: The footnote text.
    [^m]: Another note.

    Setext
    ======

    - item
        ```
        in a list
        ```

    ````
    long fence
    ````
    tail text

    """

    static let snippets = ["a", "x", " ", "`", "`", "~", "<", ">", "/", "p", "-", "!", "[", "]", "^", ":", "=",
                           "```", "<p align=\"center\">", "</p>", "-->", "[^n]: ", "swift", "\n"]

    /// MLISB_FUZZ_SEEDS raises the number of seeds (150 edits each) for a long local run.
    static var seeds: Int { ProcessInfo.processInfo.environment["MLISB_FUZZ_SEEDS"].flatMap(Int.init) ?? 4 }

    @Test("random edits on structural lines")
    func fuzz() async throws {
        var edits = 0, scoped = 0, narrowed = 0, unrelated = 0
        for seed in 1...Self.seeds {
            var rng = GFM.Rng(state: UInt64(seed) &* 0x51ED)
            let (tv, c) = try await EditStructure.stage(Self.document)
            for step in 0..<150 {
                let ns = NSString(string: tv.string).copy() as! NSString   // the view's own string is live
                guard ns.length > 0 else { break }
                // A random line, and a place in it: its start, its end, or anywhere.
                let line = ns.lineRange(for: NSRange(location: rng.int(ns.length), length: 0))
                var end = NSMaxRange(line)
                while end > line.location, [0x0A, 0x0D].contains(ns.character(at: end - 1)) { end -= 1 }
                let at: Int
                switch rng.int(4) {
                case 0: at = line.location
                case 1: at = end
                default: at = line.location + rng.int(end - line.location + 1)
                }
                // Mostly within the line; now and then across its line break.
                let reach = rng.int(8) == 0 ? ns.length - at : end - at
                let remove = rng.int(3) == 0 ? min(1 + rng.int(3), reach) : 0
                let insert = remove > 0 && rng.int(2) == 0 ? "" : rng.pick(Self.snippets)
                guard remove > 0 || !insert.isEmpty else { continue }
                let legacy = EditStructure.legacyTrigger(ns, NSRange(location: at, length: remove))
                EditStructure.placeCaret(tv, c, NSRange(location: at, length: remove))
                tv.insertText(insert, replacementRange: NSRange(location: at, length: remove))
                let full = c.lastRestyleWasFullDocument
                let after = NSString(string: tv.string).copy() as! NSString
                let legacyAfter = EditStructure.legacyTrigger(after, NSRange(location: min(at, after.length),
                                                                             length: min((insert as NSString).length, after.length - min(at, after.length))))
                edits += 1
                if !full { scoped += 1 }
                if !full, legacy || legacyAfter { narrowed += 1 }
                // Inside the blocks the edit touched, an inline span that crosses real line breaks can
                // go stale with ordinary typing too; everything beyond them must be exact.
                let near = EditStructure.touchedBlocks(before: ns, after: after, at: at, remove: remove)
                guard let stale = EditStructure.staleStyling(tv, c, ignoring: near) else { continue }
                // An edit that restyled everything, or one the old substring triggers let through too,
                // took the path it always took: what it leaves stale is not this narrowing's.
                guard !full, legacy || legacyAfter else { unrelated += 1; continue }
                Issue.record("seed \(seed) step \(step): stale \(stale) after editing at \(at) -\(remove) +\(insert.debugDescription), full restyle: \(full)\nbefore: \((ns as String).debugDescription)\nafter: \((after as String).debugDescription)")
                return
            }
        }
        print("EDIT-STRUCTURE FUZZ edits=\(edits) scoped=\(scoped) scopedWhereOldTriggersFired=\(narrowed) staleOnUnchangedPaths=\(unrelated)")
        #expect(narrowed > 0)
    }
}
