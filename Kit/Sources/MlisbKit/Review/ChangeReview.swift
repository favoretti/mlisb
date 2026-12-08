import Foundation

public struct ChangeReview: Sendable {
    public private(set) var baseline: String
    public private(set) var changes: [TextChange]

    public init(baseline: String, current: String) {
        self.baseline = baseline
        changes = TextDiff.changes(from: baseline, to: current)
    }

    /// The file was changed by another program: recompute against the baseline.
    public mutating func externalChange(current: String) {
        changes = TextDiff.changes(from: baseline, to: current)
    }

    /// Everything has been reviewed: the baseline becomes `current`, no changes remain.
    public mutating func markReviewed(current: String) {
        baseline = current
        changes = []
    }

    /// One change has been reviewed: the baseline takes that change's text from `current`; the other
    /// changes stay as they are. No-op if `change` isn't one of `changes`.
    public mutating func markReviewed(_ change: TextChange, current: String) {
        guard let i = changes.firstIndex(of: change) else { return }
        let net = changes[..<i].reduce(0) { $0 + $1.range.length - $1.oldText.utf16.count }
        let old = NSRange(location: change.range.location - net, length: change.oldText.utf16.count)
        let new = (current as NSString).substring(with: change.range)
        baseline = (baseline as NSString).replacingCharacters(in: old, with: new)
        changes.remove(at: i)
    }

    /// The reader typed: `range` (UTF-16, in the text before the edit) was replaced by `replacement`.
    public mutating func localEdit(range: NSRange, replacement: String) {
        let delta = replacement.utf16.count - range.length
        let end = NSMaxRange(range)
        // nets[i]: current length minus baseline length over the changes before change i.
        var nets = [0]
        for c in changes { nets.append(nets.last! + c.range.length - c.oldText.utf16.count) }
        // Touching is closed on both ends, so an adjacent edit joins the change instead of merging two blocks.
        var first = changes.firstIndex { NSMaxRange($0.range) >= range.location } ?? changes.count
        var last = changes.lastIndex { $0.range.location <= end } ?? -1
        // At the border of two changes the edit joins one of them, not both.
        while first < last, NSMaxRange(changes[first].range) == range.location { first += 1 }
        while first < last, changes[last].range.location == end { last -= 1 }

        if first > last {
            let r = NSRange(location: range.location - nets[first], length: range.length)
            baseline = (baseline as NSString).replacingCharacters(in: r, with: replacement)
            shift(from: first, by: delta)
            return
        }

        let start = min(changes[first].range.location, range.location)
        let oldEnd = max(NSMaxRange(changes[last].range), end)
        let baseStart = start - nets[first]
        let old = (baseline as NSString).substring(
            with: NSRange(location: baseStart, length: oldEnd - nets[last + 1] - baseStart))
        let merged = NSRange(location: start, length: oldEnd + delta - start)
        shift(from: last + 1, by: delta)
        let change = TextChange(kind: merged.length == 0 ? .removed : old.isEmpty ? .added : .modified,
                                range: merged, wordRanges: [], oldText: old)
        changes.replaceSubrange(first...last, with: merged.length == 0 && old.isEmpty ? [] : [change])
    }

    private mutating func shift(from i: Int, by delta: Int) {
        for j in i..<changes.count {
            changes[j].range.location += delta
            changes[j].wordRanges = changes[j].wordRanges.map { NSRange(location: $0.location + delta, length: $0.length) }
        }
    }

    /// The change a caret at `location` in `current` sits in: inside its text, at a removal's mark,
    /// or just after its last character on the same line. Nil in unchanged text.
    public func change(at location: Int, in current: String) -> TextChange? {
        if let inside = changes.first(where: { $0.range.location <= location && location < NSMaxRange($0.range) }) {
            return inside
        }
        // A removal's mark before the end of a change that stops there: stepping to the mark puts the caret here.
        if let mark = changes.first(where: { $0.range.length == 0 && $0.range.location == location }) { return mark }
        let text = current as NSString
        return changes.first { c in
            guard location == NSMaxRange(c.range), location <= text.length else { return false }
            return ![10, 13].contains(text.character(at: location - 1))
        }
    }

    public func next(after location: Int) -> TextChange? {
        changes.first { $0.range.location > location } ?? changes.first
    }

    public func previous(before location: Int) -> TextChange? {
        changes.last { $0.range.location < location } ?? changes.last
    }

    public var counts: (added: Int, modified: Int, removed: Int) {
        (changes.filter { $0.kind == .added }.count,
         changes.filter { $0.kind == .modified }.count,
         changes.filter { $0.kind == .removed }.count)
    }
}
