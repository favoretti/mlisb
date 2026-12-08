import Foundation

public struct TextChange: Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case added, modified, removed }
    public let kind: Kind
    /// UTF-16 range in the NEW text. For `.removed`, a zero-length range where the text used to be.
    public var range: NSRange
    /// For `.modified`: UTF-16 ranges in the new text of the words that differ. Empty otherwise.
    public var wordRanges: [NSRange]
    /// For `.modified` and `.removed`: the old text that was replaced or removed. Empty for `.added`.
    public let oldText: String
}

public enum TextDiff {
    /// Where the exact searches stop; smaller in tests, to reach the fallbacks with small texts.
    struct Limits {
        /// Line or token edits one minimal-script search may need.
        var edits = 1000
        /// Old × new lines one pairing may compare, and all pairings of a diff together.
        var cells = 250_000
        var budget = 3_000_000
        /// Tokens a side past which a modified passage gets no word ranges.
        var tokens = 2000
    }

    public static func changes(from old: String, to new: String) -> [TextChange] {
        changes(from: old, to: new, limits: Limits())
    }

    static func changes(from old: String, to new: String, limits: Limits) -> [TextChange] {
        let a = Array(old.utf16), b = Array(new.utf16)
        let aStarts = lineStarts(a), bStarts = lineStarts(b)
        var ids: [ArraySlice<UInt16>: Int] = [:]
        func lineIDs(_ u: [UInt16], _ s: [Int]) -> [Int] {
            (0..<s.count - 1).map { i in
                let key = u[s[i]..<s[i + 1]]
                if let id = ids[key] { return id }
                ids[key] = ids.count
                return ids.count - 1
            }
        }
        let x = lineIDs(a, aStarts), y = lineIDs(b, bStarts)

        var p = 0
        while p < x.count, p < y.count, x[p] == y[p] { p += 1 }
        var q = 0
        while q < x.count - p, q < y.count - p, x[x.count - 1 - q] == y[y.count - 1 - q] { q += 1 }
        var script = Script(a: x, b: y, ids: ids.count, cap: limits.edits)
        script.diff(p..<x.count - q, p..<y.count - q)

        var hunks: [Hunk] = []
        var ai = p, bi = p
        for (i, j) in script.matches + [(x.count - q, y.count - q)] {
            if i > ai || j > bi { hunks.append(Hunk(a: ai..<i, b: bi..<j)) }
            ai = i + 1
            bi = j + 1
        }

        let splitter = Splitter(old: Side(u: a, starts: aStarts, ids: x), new: Side(u: b, starts: bStarts, ids: y), limits: limits)
        return splitter.changes(hunks)
    }

    /// Offsets where each line starts (terminator attached to its line), plus the end offset.
    private static func lineStarts(_ u: [UInt16]) -> [Int] {
        var s = [0]
        for (i, c) in u.enumerated() where c == 10 { s.append(i + 1) }
        if s.last! != u.count { s.append(u.count) }
        return s
    }

    /// Matched index pairs (in a, in b) of a minimal edit script, or nil if it needs more than `cap` edits.
    fileprivate static func myers(_ a: [Int], _ b: [Int], cap: Int) -> [(Int, Int)]? {
        let n = a.count, m = b.count, maxD = min(n + m, cap), off = maxD + 1
        var v = [Int](repeating: 0, count: 2 * maxD + 3)
        var trace: [[Int]] = []
        for d in 0...maxD {
            // Only the diagonals a round can reach: half the memory of whole rows.
            trace.append(Array(v[off - d - 1...off + d + 1]))
            for k in stride(from: -d, through: d, by: 2) {
                var x = (k == -d || (k != d && v[off + k - 1] < v[off + k + 1])) ? v[off + k + 1] : v[off + k - 1] + 1
                var y = x - k
                while x < n, y < m, a[x] == b[y] { x += 1; y += 1 }
                v[off + k] = x
                if x >= n && y >= m {
                    var out: [(Int, Int)] = []
                    x = n
                    y = m
                    for dd in stride(from: d, through: 0, by: -1) {
                        let pv = trace[dd], pk0 = x - y, mid = dd + 1
                        let pk = (pk0 == -dd || (pk0 != dd && pv[mid + pk0 - 1] < pv[mid + pk0 + 1])) ? pk0 + 1 : pk0 - 1
                        let px = pv[mid + pk], py = px - pk
                        while x > px && y > py { x -= 1; y -= 1; out.append((x, y)) }
                        x = px
                        y = py
                    }
                    return Array(out.reversed())
                }
            }
        }
        return nil
    }
}

/// The lines two texts have in common, in order: what an edit script keeps.
private struct Script {
    let a: [Int]
    let b: [Int]
    let cap: Int
    var matches: [(Int, Int)] = []
    // Per line id, for the ranges being anchored; zeroed again after each use.
    private var inA: [Int32]
    private var inB: [Int32]
    private var whereInB: [Int]

    init(a: [Int], b: [Int], ids: Int, cap: Int) {
        (self.a, self.b, self.cap) = (a, b, cap)
        inA = [Int32](repeating: 0, count: ids)
        inB = inA
        whereInB = [Int](repeating: 0, count: ids)
    }

    /// A minimal script where one is found within `cap` edits. Otherwise the lines that occur once on
    /// each side, in their longest common order, are kept and the ranges between them diffed in turn.
    mutating func diff(_ ar: Range<Int>, _ br: Range<Int>) {
        var (a0, a1, b0, b1) = (ar.lowerBound, ar.upperBound, br.lowerBound, br.upperBound)
        while a0 < a1, b0 < b1, a[a0] == b[b0] {
            matches.append((a0, b0))
            a0 += 1
            b0 += 1
        }
        while a0 < a1, b0 < b1, a[a1 - 1] == b[b1 - 1] {
            a1 -= 1
            b1 -= 1
        }
        if a0 < a1, b0 < b1 {
            // More lines on one side than edits allowed: the search can only fail.
            if abs((a1 - a0) - (b1 - b0)) <= cap, let m = TextDiff.myers(Array(a[a0..<a1]), Array(b[b0..<b1]), cap: cap) {
                matches += m.map { (a0 + $0.0, b0 + $0.1) }
            } else {
                var (i0, j0) = (a0, b0)
                for (i, j) in anchors(a0..<a1, b0..<b1) {
                    diff(i0..<i, j0..<j)
                    matches.append((i, j))
                    (i0, j0) = (i + 1, j + 1)
                }
                if i0 > a0 { diff(i0..<a1, j0..<b1) }
            }
        }
        for k in 0..<ar.upperBound - a1 { matches.append((a1 + k, b1 + k)) }
    }

    /// Lines occurring exactly once in each range, as the longest run of them that is in the same order in both.
    private mutating func anchors(_ ar: Range<Int>, _ br: Range<Int>) -> [(Int, Int)] {
        for i in ar { inA[a[i]] += 1 }
        for j in br {
            inB[b[j]] += 1
            whereInB[b[j]] = j
        }
        // Patience sorting: tails[k] is the candidate ending the best run of length k + 1.
        var candidates: [(i: Int, j: Int, previous: Int)] = []
        var tails: [Int] = []
        for i in ar where inA[a[i]] == 1 && inB[a[i]] == 1 {
            let j = whereInB[a[i]]
            var (lo, hi) = (0, tails.count)
            while lo < hi {
                let mid = (lo + hi) / 2
                if candidates[tails[mid]].j < j { lo = mid + 1 } else { hi = mid }
            }
            candidates.append((i, j, lo > 0 ? tails[lo - 1] : -1))
            if lo == tails.count { tails.append(candidates.count - 1) } else { tails[lo] = candidates.count - 1 }
        }
        for i in ar { inA[a[i]] = 0 }
        for j in br { inB[b[j]] = 0 }
        var out: [(Int, Int)] = []
        var c = tails.last ?? -1
        while c >= 0 {
            out.append((candidates[c].i, candidates[c].j))
            c = candidates[c].previous
        }
        return out.reversed()
    }
}

/// Old and new line ranges that replace each other.
private struct Hunk {
    var a: Range<Int>
    var b: Range<Int>
}

private struct Side {
    let u: [UInt16]
    let starts: [Int]
    let ids: [Int]

    func units(_ lines: Range<Int>) -> Range<Int> { starts[lines.lowerBound]..<starts[lines.upperBound] }
}

/// Words (runs of letters, digits, marks and `_`) and single other characters, as code-unit ranges.
private struct Tokens {
    var start: [Int] = []
    var length: [Int] = []
    /// FNV-1a of the token's code units; stands in for the token when comparing.
    var hash: [Int] = []
    var isWord: [Bool] = []
    var count: Int { start.count }

    init(_ u: [UInt16], _ range: Range<Int>) {
        var i = range.lowerBound, inWord = false
        while i < range.upperBound {
            let c = u[i]
            var n = 1, word: Bool
            if c < 0x80 {
                word = (c >= 0x61 && c <= 0x7A) || (c >= 0x41 && c <= 0x5A) || (c >= 0x30 && c <= 0x39) || c == 0x5F
            } else {
                var value = UInt32(c)
                if UTF16.isLeadSurrogate(c), i + 1 < range.upperBound, UTF16.isTrailSurrogate(u[i + 1]) {
                    value = 0x10000 + ((value - 0xD800) << 10) + (UInt32(u[i + 1]) - 0xDC00)
                    n = 2
                }
                word = Unicode.Scalar(value).map(Self.isWord) ?? false
            }
            if !(word && inWord) {
                start.append(i)
                length.append(0)
                hash.append(Int(bitPattern: 0xCBF2_9CE4_8422_2325))
                isWord.append(word)
            }
            let last = start.count - 1
            length[last] += n
            for k in 0..<n { hash[last] = (hash[last] ^ Int(u[i + k])) &* 0x100_0000_01B3 }
            inWord = word
            i += n
        }
    }

    private static func isWord(_ s: Unicode.Scalar) -> Bool {
        if s.properties.isAlphabetic || s.properties.numericType != nil { return true }
        switch s.properties.generalCategory {
        case .nonspacingMark, .spacingMark, .enclosingMark: return true
        default: return false
        }
    }
}

/// Splits hunks into added, removed and modified changes by pairing each old line with the new line it became.
private final class Splitter {
    let old: Side
    let new: Side
    var limits: TextDiff.Limits
    init(old: Side, new: Side, limits: TextDiff.Limits) { (self.old, self.new, self.limits) = (old, new, limits) }

    private enum Kind { case same, added, removed, modified }
    private struct Piece {
        var kind: Kind
        var a: Range<Int>
        var b: Range<Int>
    }

    func changes(_ hunks: [Hunk]) -> [TextChange] {
        var out: [TextChange] = []
        for region in regions(hunks) { emit(pieces(region), into: &out) }
        return out
    }

    /// Joins hunks that only blank or wordless lines keep apart, so that such a line doesn't
    /// decide on its own which old paragraph a new one is compared with.
    private func regions(_ hunks: [Hunk]) -> [Hunk] {
        var out: [Hunk] = []
        for h in hunks {
            if let l = out.last, h.a.lowerBound - l.a.upperBound <= 8,
               !(l.a.isEmpty && h.a.isEmpty), !(l.b.isEmpty && h.b.isEmpty),
               (h.a.upperBound - l.a.lowerBound) * (h.b.upperBound - l.b.lowerBound) <= limits.cells,
               (l.a.upperBound..<h.a.lowerBound).allSatisfy({ !hasWord(old, $0) }) {
                out[out.count - 1] = Hunk(a: l.a.lowerBound..<h.a.upperBound, b: l.b.lowerBound..<h.b.upperBound)
            } else {
                out.append(h)
            }
        }
        return out
    }

    private func hasWord(_ side: Side, _ line: Int) -> Bool {
        Tokens(side.u, side.units(line..<line + 1)).isWord.contains(true)
    }

    // MARK: Pieces

    private func pieces(_ h: Hunk) -> [Piece] {
        if h.a.isEmpty { return [Piece(kind: .added, a: h.a, b: h.b)] }
        if h.b.isEmpty { return [Piece(kind: .removed, a: h.a, b: h.b)] }
        var out: [Piece] = []
        var ai = h.a.lowerBound, bi = h.b.lowerBound
        func gap(_ a: Range<Int>, _ b: Range<Int>) {
            if a.isEmpty && b.isEmpty { return }
            if b.isEmpty { return out.append(Piece(kind: .removed, a: a, b: b)) }
            if a.isEmpty { return out.append(Piece(kind: .added, a: a, b: b)) }
            if rewritten(a, b) { return out.append(Piece(kind: .modified, a: a, b: b)) }
            // The removal's mark goes after the new text: two changes at one location couldn't both be stepped to.
            out.append(Piece(kind: .added, a: a.lowerBound..<a.lowerBound, b: b))
            out.append(Piece(kind: .removed, a: a, b: b.upperBound..<b.upperBound))
        }
        for (i, j) in pairs(h) {
            gap(ai..<i, bi..<j)
            out.append(Piece(kind: old.ids[i] == new.ids[j] ? .same : .modified, a: i..<i + 1, b: j..<j + 1))
            ai = i + 1
            bi = j + 1
        }
        gap(ai..<h.a.upperBound, bi..<h.b.upperBound)

        // A removal right before a modified line would share its location: the line takes the old text instead.
        for i in out.indices.dropLast().reversed() where out[i].kind == .removed && out[i + 1].kind == .modified {
            out[i + 1].a = out[i].a.lowerBound..<out[i + 1].a.upperBound
            out.remove(at: i)
        }
        return out
    }

    /// Unpaired old and new lines of about the same size are one rewritten passage; otherwise the
    /// old lines were removed and the new ones added.
    private func rewritten(_ a: Range<Int>, _ b: Range<Int>) -> Bool {
        func ink(_ s: Side, _ r: Range<Int>) -> Int {
            s.u[s.units(r)].reduce(0) { $0 + ($1 == 32 || $1 == 9 || $1 == 10 || $1 == 13 ? 0 : 1) }
        }
        let (o, n) = (ink(old, a), ink(new, b))
        return max(o, n) <= 2 * min(o, n) + 16
    }

    // MARK: Pairing

    /// The word tokens of each line of a range, sorted, with a weight per token.
    private struct Bags {
        var keys: [Int] = []
        var weights: [Int32] = []
        var offsets: [Int] = [0]
        var totals: [Int32] = []

        init(_ side: Side, _ lines: Range<Int>) {
            for l in lines {
                let t = Tokens(side.u, side.units(l..<l + 1))
                let words = t.hash.indices.filter { t.isWord[$0] }.sorted { t.hash[$0] < t.hash[$1] }
                var total: Int32 = 0
                for i in words {
                    keys.append(t.hash[i])
                    // Capped, so one long identifier doesn't make two lines alike.
                    weights.append(Int32(min(t.length[i], 6)))
                    total += weights.last!
                }
                offsets.append(keys.count)
                totals.append(total)
            }
        }
    }

    /// 0...1000: twice the shared word weight over the total. 0 when too little is shared for the lines to be a pair.
    private static func similarity(_ x: Bags, _ i: Int, _ y: Bags, _ j: Int) -> Int32 {
        let (tx, ty) = (x.totals[i], y.totals[j])
        if min(tx, ty) < 3 || max(tx, ty) > 3 * min(tx, ty) { return 0 }
        var p = x.offsets[i], q = y.offsets[j], common: Int32 = 0
        let (pe, qe) = (x.offsets[i + 1], y.offsets[j + 1])
        while p < pe, q < qe {
            if x.keys[p] == y.keys[q] {
                common += min(x.weights[p], y.weights[q])
                p += 1
                q += 1
            } else if x.keys[p] < y.keys[q] {
                p += 1
            } else {
                q += 1
            }
        }
        let score = 2000 * common / (tx + ty)
        return common >= 3 && score >= 500 ? score : 0
    }

    /// Old and new lines of the hunk that are the same line, before and after: in order, most alike in total.
    private func pairs(_ h: Hunk) -> [(Int, Int)] {
        let x = Bags(old, h.a), y = Bags(new, h.b)
        // Equal lines outrank any rewording; equal wordless lines only break ties.
        func score(_ i: Int, _ j: Int) -> Int32 {
            if old.ids[h.a.lowerBound + i] == new.ids[h.b.lowerBound + j] { return x.totals[i] == 0 ? 1 : 3000 }
            return Self.similarity(x, i, y, j)
        }
        var out: [(Int, Int)] = []
        if h.a.count * h.b.count <= limits.cells {
            dense(0..<h.a.count, 0..<h.b.count, score, &out)
        } else {
            var (ai, bi) = (0, 0)
            for (i, j) in anchors(x, y, score) + [(h.a.count, h.b.count)] {
                if (i - ai) * (j - bi) <= limits.cells { dense(ai..<i, bi..<j, score, &out) }
                if i < h.a.count { out.append((i, j)) }
                ai = i + 1
                bi = j + 1
            }
        }
        return out.map { (h.a.lowerBound + $0.0, h.b.lowerBound + $0.1) }
    }

    /// Weighted longest common subsequence over every old × new line.
    private func dense(_ a: Range<Int>, _ b: Range<Int>, _ score: (Int, Int) -> Int32, _ out: inout [(Int, Int)]) {
        let n = a.count, m = b.count
        guard n > 0, m > 0, n * m <= limits.budget else { return }
        limits.budget -= n * m
        // best[i][j]: the heaviest pairing of the lines from i and from j on. Built from the end and
        // read from the start, so that among equally good pairings a line pairs as early as it can.
        let w = m + 1
        var best = [Int32](repeating: 0, count: (n + 1) * w)
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                let s = score(a.lowerBound + i, b.lowerBound + j)
                let skip = max(best[(i + 1) * w + j], best[i * w + j + 1])
                best[i * w + j] = s > 0 ? max(skip, best[(i + 1) * w + j + 1] + s) : skip
            }
        }
        var i = 0, j = 0
        while i < n, j < m {
            let s = score(a.lowerBound + i, b.lowerBound + j)
            if s > 0, best[i * w + j] == best[(i + 1) * w + j + 1] + s {
                out.append((a.lowerBound + i, b.lowerBound + j))
                i += 1
                j += 1
            } else if best[i * w + j] == best[(i + 1) * w + j] {
                i += 1
            } else {
                j += 1
            }
        }
    }

    /// For hunks too large to compare every line with every line: pairs among the lines that share a
    /// rare word, in order, most alike in total.
    private func anchors(_ x: Bags, _ y: Bags, _ score: (Int, Int) -> Int32) -> [(Int, Int)] {
        let rare = 4
        var lines: [Int: (a: [Int], b: [Int])] = [:]
        for i in 0..<x.totals.count {
            for k in x.offsets[i]..<x.offsets[i + 1] where lines[x.keys[k], default: ([], [])].a.count <= rare {
                lines[x.keys[k], default: ([], [])].a.append(i)
            }
        }
        for j in 0..<y.totals.count {
            for k in y.offsets[j]..<y.offsets[j + 1] where lines[y.keys[k]] != nil && lines[y.keys[k]]!.b.count <= rare {
                lines[y.keys[k]]!.b.append(j)
            }
        }
        let width = y.totals.count
        var candidates = Set<Int>()
        for (_, l) in lines where l.a.count <= rare && l.b.count <= rare {
            for i in l.a { for j in l.b { candidates.insert(i * width + j) } }
        }
        // By old line, then new line descending: a tree update can't then feed a pair on the same old line.
        let scored = candidates.map { (i: $0 / width, j: $0 % width) }
            .map { (i: $0.i, j: $0.j, s: Int(score($0.i, $0.j))) }.filter { $0.s > 0 }
            .sorted { $0.i != $1.i ? $0.i < $1.i : $0.j > $1.j }

        // Heaviest chain increasing in both: a Fenwick tree over new lines holds the best chain ending before each.
        var tree = [(total: Int, pair: Int)](repeating: (0, -1), count: width + 1)
        var previous = [Int](repeating: -1, count: scored.count)
        var top = (total: 0, pair: -1)
        for (p, c) in scored.enumerated() {
            var before = (total: 0, pair: -1)
            var k = c.j
            while k > 0 {
                if tree[k].total > before.total { before = tree[k] }
                k -= k & -k
            }
            previous[p] = before.pair
            let here = (total: before.total + c.s, pair: p)
            if here.total > top.total { top = here }
            k = c.j + 1
            while k <= width {
                if here.total > tree[k].total { tree[k] = here }
                k += k & -k
            }
        }
        var out: [(Int, Int)] = []
        var p = top.pair
        while p >= 0 {
            out.append((scored[p].i, scored[p].j))
            p = previous[p]
        }
        return out.reversed()
    }

    // MARK: Changes

    private func emit(_ pieces: [Piece], into out: inout [TextChange]) {
        var i = 0
        while i < pieces.count {
            let kind = pieces[i].kind
            var j = i + 1
            while j < pieces.count, pieces[j].kind == kind { j += 1 }
            let run = pieces[i..<j]
            i = j
            guard kind != .same else { continue }
            let a = old.units(run.first!.a.lowerBound..<run.last!.a.upperBound)
            let b = new.units(run.first!.b.lowerBound..<run.last!.b.upperBound)
            let range = NSRange(location: b.lowerBound, length: b.count)
            let oldText = String(decoding: old.u[a], as: UTF16.self)
            switch kind {
            case .added: out.append(TextChange(kind: .added, range: range, wordRanges: [], oldText: ""))
            case .removed: out.append(TextChange(kind: .removed, range: range, wordRanges: [], oldText: oldText))
            default: out.append(TextChange(kind: .modified, range: range, wordRanges: words(run), oldText: oldText))
            }
        }
    }

    /// The differing words of a run of modified pieces, each compared with its own old lines. A piece
    /// that is mostly different counts whole; empty when all of them are.
    private func words(_ run: ArraySlice<Piece>) -> [NSRange] {
        var out: [NSRange] = []
        var allWhole = true
        func add(_ r: NSRange) {
            if let l = out.last, NSMaxRange(l) == r.location {
                out[out.count - 1].length += r.length
            } else {
                out.append(r)
            }
        }
        for piece in run {
            let b = new.units(piece.b)
            if let differing = differingWords(old.units(piece.a), b) {
                allWhole = false
                differing.forEach(add)
            } else {
                // Without the line ending, whose mark would reach the margin.
                var end = b.upperBound
                while end > b.lowerBound, new.u[end - 1] == 10 || new.u[end - 1] == 13 { end -= 1 }
                if end > b.lowerBound { add(NSRange(location: b.lowerBound, length: end - b.lowerBound)) }
            }
        }
        return allWhole ? [] : out
    }

    /// Ranges of the new tokens with no counterpart in the old text; nil when most of them have none.
    private func differingWords(_ a: Range<Int>, _ b: Range<Int>) -> [NSRange]? {
        let limit = limits.tokens
        guard a.count <= 16 * limit, b.count <= 16 * limit else { return nil }
        let o = Tokens(old.u, a), t = Tokens(new.u, b)
        guard o.count <= limit, t.count <= limit, let m = TextDiff.myers(o.hash, t.hash, cap: limits.edits) else { return nil }
        guard Double(t.count - m.count) <= 0.6 * Double(t.count) else { return nil }
        var out: [NSRange] = []
        var next = 0
        for (_, j) in m + [(0, t.count)] {
            for k in next..<j {
                if let l = out.last, NSMaxRange(l) == t.start[k] {
                    out[out.count - 1].length += t.length[k]
                } else {
                    out.append(NSRange(location: t.start[k], length: t.length[k]))
                }
            }
            next = j + 1
        }
        return out
    }
}
