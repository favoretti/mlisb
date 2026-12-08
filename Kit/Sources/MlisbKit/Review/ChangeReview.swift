import Foundation

public struct ChangeReview: Sendable {
    /// The baseline as UTF-16, so that an edit splices it without re-encoding the whole text.
    private var units: [UInt16]
    public private(set) var changes: [TextChange]
    /// UTF-16 length of each change's old text, kept in step with `changes`: counting them on
    /// every keystroke would cost their length.
    private var oldLengths: [Int]

    /// The text the changes are against. Built on each read.
    public var baseline: String { String(decoding: units, as: UTF16.self) }

    public init(baseline: String, current: String) {
        units = TextDiff.utf16(baseline)
        changes = TextDiff.changes(from: baseline, to: current)
        oldLengths = changes.map { $0.oldText.utf16.count }
    }

    /// The file was changed by another program: recompute against the baseline.
    public mutating func externalChange(current: String) {
        changes = TextDiff.changes(from: baseline, to: current)
        oldLengths = changes.map { $0.oldText.utf16.count }
    }

    /// Everything has been reviewed: the baseline becomes `current`, no changes remain.
    public mutating func markReviewed(current: String) {
        units = TextDiff.utf16(current)
        changes = []
        oldLengths = []
    }

    /// One change has been reviewed: the baseline takes that change's text from `current`; the other
    /// changes stay as they are. No-op if `change` isn't one of `changes`.
    public mutating func markReviewed(_ change: TextChange, current: String) {
        guard let i = changes.firstIndex(of: change) else { return }
        let text = current.utf16
        guard let from = text.index(text.startIndex, offsetBy: change.range.location, limitedBy: text.endIndex),
              let to = text.index(from, offsetBy: change.range.length, limitedBy: text.endIndex) else { return }
        let start = change.range.location - net(before: i)
        units.replaceSubrange(start..<start + oldLengths[i], with: text[from..<to])
        changes.remove(at: i)
        oldLengths.remove(at: i)
    }

    /// The reader typed: `range` (UTF-16, in the text before the edit) was replaced by `replacement`.
    public mutating func localEdit(range: NSRange, replacement: String) {
        let typed = Array(replacement.utf16)
        let delta = typed.count - range.length
        let end = NSMaxRange(range)
        // Touching is closed on both ends, so an adjacent edit joins the change instead of merging two blocks.
        var first = index { NSMaxRange($0.range) >= range.location }
        var last = index { $0.range.location > end } - 1
        // At the border of two changes the edit joins one of them, not both.
        while first < last, NSMaxRange(changes[first].range) == range.location { first += 1 }
        while first < last, changes[last].range.location == end { last -= 1 }

        if first > last {
            let at = range.location - net(before: first)
            units.replaceSubrange(at..<at + range.length, with: typed)
            shift(from: first, by: delta)
            return
        }

        let start = min(changes[first].range.location, range.location)
        let oldEnd = max(NSMaxRange(changes[last].range), end)
        let before = net(before: first), through = net(before: last + 1)
        let old = units[start - before..<oldEnd - through]
        let merged = NSRange(location: start, length: oldEnd + delta - start)
        shift(from: last + 1, by: delta)
        let change = TextChange(kind: merged.length == 0 ? .removed : old.isEmpty ? .added : .modified,
                                range: merged, wordRanges: [], oldText: String(decoding: old, as: UTF16.self))
        let gone = merged.length == 0 && old.isEmpty
        changes.replaceSubrange(first...last, with: gone ? [] : [change])
        oldLengths.replaceSubrange(first...last, with: gone ? [] : [old.count])
    }

    /// Current length minus baseline length over the changes before change `i`.
    private func net(before i: Int) -> Int {
        var net = 0
        for j in 0..<i { net += changes[j].range.length - oldLengths[j] }
        return net
    }

    /// The first change `after` holds for, given that it holds for every change from there on.
    private func index(where after: (TextChange) -> Bool) -> Int {
        var (lo, hi) = (0, changes.count)
        while lo < hi {
            let mid = (lo + hi) / 2
            if after(changes[mid]) { hi = mid } else { lo = mid + 1 }
        }
        return lo
    }

    private mutating func shift(from i: Int, by delta: Int) {
        guard delta != 0 else { return }
        for j in i..<changes.count {
            changes[j].range.location += delta
            for k in changes[j].wordRanges.indices { changes[j].wordRanges[k].location += delta }
        }
    }

    /// The change a caret at `location` in `current` sits in: inside its text, at a removal's mark,
    /// or just after its last character on the same line. Nil in unchanged text.
    public func change(at location: Int, in current: String) -> TextChange? {
        change(at: location) {
            let text = current.utf16
            guard location > 0, let i = text.index(text.startIndex, offsetBy: location - 1, limitedBy: text.endIndex),
                  i < text.endIndex else { return nil }
            return text[i]
        }
    }

    /// As `change(at:in:)`, for a caller that can read the text faster than through a `String`:
    /// `unitBefore` returns the UTF-16 unit before `location`, and is asked only right after a change.
    public func change(at location: Int, unitBefore: () -> UInt16?) -> TextChange? {
        let next = index { NSMaxRange($0.range) > location }
        if next < changes.count, changes[next].range.location <= location { return changes[next] }
        var first = next
        while first > 0, NSMaxRange(changes[first - 1].range) == location { first -= 1 }
        // A removal's mark before the end of a change that stops there: stepping to the mark puts the caret here.
        if let mark = changes[first..<next].first(where: { $0.range.length == 0 }) { return mark }
        guard first < next, let unit = unitBefore(), unit != 10, unit != 13 else { return nil }
        return changes[first]
    }

    public func next(after location: Int) -> TextChange? {
        let i = index { $0.range.location > location }
        return i < changes.count ? changes[i] : changes.first
    }

    public func previous(before location: Int) -> TextChange? {
        let i = index { $0.range.location >= location }
        return i > 0 ? changes[i - 1] : changes.last
    }

    public var counts: (added: Int, modified: Int, removed: Int) {
        (changes.filter { $0.kind == .added }.count,
         changes.filter { $0.kind == .modified }.count,
         changes.filter { $0.kind == .removed }.count)
    }
}
