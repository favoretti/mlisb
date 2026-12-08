//
//  EditLineStructure.swift
//  MarkdownEngine
//
//  mlisb: what one line of the text the parser is given contributes to
//  pairings that reach past it — a fence line, an HTML comment or aligned
//  container tag, a link or footnote definition. An edit that leaves this
//  unchanged cannot re-pair distant lines or change how a label's uses render,
//  so it needs no whole-document restyle.
//

import Foundation

struct EditLineStructure: Equatable {

    /// A line `FenceScanner` accepts as a fence. `head` is the line through the fence run (prefix,
    /// character and length); `bare` is whether only blanks follow, which a closer needs.
    struct Fence: Equatable {
        let head: String
        let bare: Bool
    }

    /// A `<p>` / `<div>` tag opening the line, as `GFMHTML.block` and `enclosingAlignment` read it.
    struct HTMLLead: Equatable {
        let name: String
        let closing: Bool
        let align: String?
        let blockIndent: Bool      // at most 3 spaces before it: it can open a block
        let blankAfter: Bool       // nothing but blanks after the tag
        let closedOnLine: Bool     // its first same-name closer ends the line
    }

    enum Definition: Equatable {
        case link(label: String, target: String, title: String?)
        case footnote(id: String)
    }

    /// Where a fence line sits in the parsed blocks.
    enum FenceRole: Equatable { case outside, opener, interior }

    var always = false             // a setext / rule line or an extension fence: any edit re-pairs
    var fence: Fence?
    var opensComment = false       // `<!--` after at most 3 spaces
    var closesComment = false      // `-->` anywhere
    var closesOwnComment = false   // `-->` after the line's own `<!--`
    var htmlLead: HTMLLead?
    var htmlClosers: [String] = [] // names of `</p>` / `</div>` tags that end the line
    var definition: Definition?

    var isInert: Bool { self == EditLineStructure() }

    private static func isBlank(_ c: unichar) -> Bool { c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D }

    private static func blank(_ ns: NSString, from: Int, to: Int) -> Bool {
        var i = from
        while i < to { if !isBlank(ns.character(at: i)) { return false }; i += 1 }
        return true
    }

    static func of(line: NSRange, in ns: NSString, extensionFences: [String] = []) -> EditLineStructure {
        var out = EditLineStructure()
        var end = NSMaxRange(line)
        while end > line.location, ns.character(at: end - 1) == 0x0A || ns.character(at: end - 1) == 0x0D { end -= 1 }
        guard end > line.location else { return out }

        let text = ns.substring(with: NSRange(location: line.location, length: end - line.location))
        if BlockParser.isSetextUnderline(text) || extensionFences.contains(where: { text.contains($0) }) {
            out.always = true
            return out
        }

        if let open = FenceScanner.opening(in: ns, line: line) {
            let headEnd = line.location + open.fenceStart + open.length
            out.fence = Fence(head: ns.substring(with: NSRange(location: line.location, length: headEnd - line.location)),
                              bare: blank(ns, from: headEnd, to: end))
        }

        var first = line.location
        while first < end, ns.character(at: first) == 0x20 || ns.character(at: first) == 0x09 { first += 1 }
        var spaces = line.location
        while spaces < end, spaces - line.location < 3, ns.character(at: spaces) == 0x20 { spaces += 1 }
        let blockIndent = first <= spaces

        let wholeLine = NSRange(location: line.location, length: end - line.location)
        out.closesComment = ns.range(of: "-->", options: [], range: wholeLine).location != NSNotFound
        if blockIndent, end - first >= 4, ns.substring(with: NSRange(location: first, length: 4)) == "<!--" {
            out.opensComment = true
            out.closesOwnComment = ns.range(of: "-->", options: [],
                                            range: NSRange(location: first + 4, length: end - first - 4)).location != NSNotFound
        }

        if first < end, ns.character(at: first) == 0x3C, let tag = GFMHTML.tag(ns, at: first, end: end),
           tag.name == "p" || tag.name == "div" {
            let align = tag.attribute("align")?.value.lowercased()
            if tag.closing || align != nil {
                var closed = false
                if !tag.closing, let close = GFMHTML.closingTag(for: tag, ns, end: end) {
                    closed = blank(ns, from: NSMaxRange(close.range), to: end)
                }
                out.htmlLead = HTMLLead(name: tag.name, closing: tag.closing, align: align, blockIndent: blockIndent,
                                        blankAfter: blank(ns, from: NSMaxRange(tag.range), to: end), closedOnLine: closed)
            }
        }
        var i = line.location
        while i + 3 < end {
            if ns.character(at: i) == 0x3C, ns.character(at: i + 1) == 0x2F,
               let tag = GFMHTML.tag(ns, at: i, end: end), tag.closing, tag.name == "p" || tag.name == "div",
               blank(ns, from: NSMaxRange(tag.range), to: end), !out.htmlClosers.contains(tag.name) {
                out.htmlClosers.append(tag.name)
            }
            i += 1
        }

        if let def = ReferenceTable.linkDefinition(in: ns, line: line) {
            out.definition = .link(label: ReferenceTable.normalize(def.label), target: def.target, title: def.title)
        } else if let marker = ReferenceTable.footnoteMarker(in: ns, line: line) {
            out.definition = .footnote(id: ReferenceTable.normalize(ns.substring(with: marker.id)))
        }
        return out
    }

    /// The lines an edit at `range` can change: those it covers and the one its end falls on
    /// (the text after an inserted or removed line break starts a different line).
    static func span(in ns: NSString, around range: NSRange) -> NSRange? {
        guard range.location != NSNotFound, range.location >= 0, NSMaxRange(range) <= ns.length else { return nil }
        return NSUnionRange(ns.lineRange(for: range), ns.lineRange(for: NSRange(location: NSMaxRange(range), length: 0)))
    }

    static func window(in ns: NSString, around range: NSRange, extensionFences: [String] = []) -> [EditLineStructure] {
        guard let span = span(in: ns, around: range) else { return [] }
        var out: [EditLineStructure] = []
        var at = span.location
        while at < NSMaxRange(span) {
            let line = ns.lineRange(for: NSRange(location: at, length: 0))
            out.append(of(line: line, in: ns, extensionFences: extensionFences))
            at = NSMaxRange(line)
        }
        return out
    }

    /// Whether an edit that turned the lines `before` into `after` can change blocks or styling outside
    /// the blocks it touches. Lines are compared only one for one; with a line added or removed, or
    /// `before` unknown, any structural line counts. `roles` are the edited line's place in the parsed
    /// blocks before and after, nil when unknown.
    static func changesDistantStructure(before: [EditLineStructure]?, after: [EditLineStructure],
                                        roles: (before: FenceRole?, after: FenceRole?) = (nil, nil)) -> Bool {
        guard let before, before.count == 1, after.count == 1 else {
            return (before ?? []).contains { !$0.isInert } || after.contains { !$0.isInert }
        }
        var old = before[0], new = after[0]
        if old.always || new.always { return true }
        // An info string that appears or goes changes only whether the line can CLOSE a fence. It did
        // not and does not close one when it opens the same block, or lies outside every fenced block,
        // both before and after.
        if let a = old.fence, let b = new.fence, a.head == b.head, a.bare != b.bare,
           let was = roles.before, was == roles.after, was != .interior {
            old.fence = nil
            new.fence = nil
        }
        return old != new
    }

    // MARK: - The edited line among the parsed blocks

    /// The block holding the line of `location` (blocks tile the document in order).
    static func block(atLineOf location: Int, in ns: NSString, blocks: [Block]) -> Block? {
        guard location >= 0, location <= ns.length, !blocks.isEmpty else { return nil }
        let start = ns.lineRange(for: NSRange(location: location, length: 0)).location
        var lo = 0, hi = blocks.count - 1
        while lo < hi {
            let m = (lo + hi + 1) / 2
            if blocks[m].range.location <= start { lo = m } else { hi = m - 1 }
        }
        return NSLocationInRange(start, blocks[lo].range) ? blocks[lo] : nil
    }

    /// Whether the line of `location` opens a fenced block, lies inside one, or neither.
    static func fenceRole(ofLineAt location: Int, in ns: NSString, blocks: [Block]) -> FenceRole? {
        guard let block = block(atLineOf: location, in: ns, blocks: blocks) else { return nil }
        guard block.kind == .fencedCode else { return .outside }
        return ns.lineRange(for: NSRange(location: location, length: 0)).location == block.range.location ? .opener : .interior
    }

    /// A definition-shaped line right below the edited lines. Paragraph text above absorbs such a
    /// line, so an edit there can make or unmake the definition without touching it.
    enum DefinitionBelow: Equatable { case none, definition, absorbed }

    static func definitionBelow(in ns: NSString, around range: NSRange, blocks: [Block]) -> DefinitionBelow {
        guard let span = span(in: ns, around: range), NSMaxRange(span) < ns.length else { return .none }
        let line = ns.lineRange(for: NSRange(location: NSMaxRange(span), length: 0))
        guard ReferenceTable.linkDefinition(in: ns, line: line) != nil
                || ReferenceTable.footnoteMarker(in: ns, line: line) != nil else { return .none }
        guard let block = block(atLineOf: line.location, in: ns, blocks: blocks) else { return .absorbed }
        return block.kind == .linkDefinition || block.kind == .footnoteDefinition ? .definition : .absorbed
    }

    /// `before` is nil when the blocks before the edit are not known.
    static func definitionBelowChanged(before: DefinitionBelow?, after: DefinitionBelow) -> Bool {
        after != .none && before != after
    }
}
