import Foundation
import MlisbKit
import Observation

/// One open markdown file. `text` is exactly the file's contents; bytes the user
/// didn't touch are written back unchanged.
@MainActor @Observable final class Document {
    let url: URL
    var text: String {
        didSet {
            guard text != oldValue else { return }
            if !loadingFromDisk {
                let e = Self.edit(oldValue, text)
                review.localEdit(range: e.range, replacement: e.replacement)
            }
            scheduleSave()
        }
    }
    /// What changed since the reader last marked the file reviewed.
    private(set) var review = ChangeReview(baseline: "", current: "")
    /// The change the reader last stepped to; a removed one has no text to select, so the bar quotes it.
    var current: TextChange?
    var showingHistory = false
    let history: HistoryStore
    /// Set when the file changed on disk while there were unsaved edits.
    var conflictingDiskText: String? { conflictingDisk?.text }
    private var conflictingDisk: FileContents?
    private(set) var error: String?

    /// What we last read from or wrote to disk.
    private var disk = FileContents(text: "", bom: false)
    private var saveTask: Task<Void, Never>?
    private var watcher: FileWatcher?
    private var loadingFromDisk = false

    /// Shared by all documents; pruned once per launch, off the main thread.
    static let sharedHistory: HistoryStore = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let store = HistoryStore(directory: base.appendingPathComponent("History"))
        Task.detached(priority: .utility) { try? store.prune() }
        return store
    }()

    init(url: URL, history: HistoryStore = Document.sharedHistory) {
        self.url = url
        self.history = history
        text = ""
        reload()
    }

    var isReadOnly: Bool { error != nil || isBundled }
    /// The built-in help: shown, never edited or tracked.
    var isBundled: Bool { FS.under(url, Bundle.main.bundleURL) }
    /// The sandbox has no access to this file (e.g. a link target outside what was opened).
    private(set) var needsAccess = false

    func reload() {
        do {
            let file = try Self.read(url)
            let loaded = file.text
            error = nil
            needsAccess = false
            disk = file
            setFromDisk(loaded)
            if !isBundled { try? history.record(loaded, for: url, origin: .opened) }
            var baseline = isBundled ? loaded : history.reviewedBaseline(for: url)
            if baseline == nil {
                baseline = loaded
                try? history.setReviewedBaseline(loaded, for: url)
            }
            review = ChangeReview(baseline: baseline!, current: loaded)
            watcher = FileWatcher(url: url) { [weak self] in self?.diskChanged() }
        } catch {
            needsAccess = (error as? CocoaError)?.code == .fileReadNoPermission
            self.error = error.localizedDescription
        }
    }

    private static let byteOrderMark = Data([0xEF, 0xBB, 0xBF])

    private static func read(_ url: URL) throws -> FileContents {
        let data = try Data(contentsOf: url)
        let bom = data.starts(with: byteOrderMark)
        let body = bom ? data.dropFirst(byteOrderMark.count) : data[...]
        // Not `String(data:encoding:)`, which drops a byte-order mark. Strict: a lossy
        // decode would corrupt the file on the next save.
        let text = String(decoding: body, as: UTF8.self)
        guard Data(text.utf8) == body else {
            throw CocoaError(.fileReadInapplicableStringEncoding, userInfo: [
                NSLocalizedDescriptionKey: "This file isn’t UTF-8 text, so it’s shown empty and can’t be edited."])
        }
        return FileContents(text: text, bom: bom)
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { self?.save() }
        }
    }

    func save() {
        saveTask?.cancel()
        guard !isReadOnly, conflictingDisk == nil, text != disk.text else { return }
        // The watcher can lag behind a write; never save over a change we haven't seen.
        if let onDisk = try? Self.read(url), onDisk != disk { return diskChanged() }
        do {
            // Written in place (not atomically) to keep the inode, permissions and
            // symlinks, and because a single-file sandbox grant can't create a sibling.
            try ((disk.bom ? Self.byteOrderMark : Data()) + Data(text.utf8)).write(to: url)
            disk.text = text
            try? history.record(text, for: url, origin: .saved)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func diskChanged() {
        guard let onDisk = try? Self.read(url), onDisk != disk else { return }
        if text == disk.text {
            disk = onDisk
            if onDisk.text != text { externalChange(onDisk.text) }
        } else if onDisk.text != text {
            conflictingDisk = onDisk
        } else {
            disk = onDisk
        }
    }

    func resolveConflict(keepMine: Bool) {
        guard let onDisk = conflictingDisk else { return }
        conflictingDisk = nil
        disk = onDisk
        if keepMine { save() } else { externalChange(onDisk.text) }
    }

    private func setFromDisk(_ new: String) {
        loadingFromDisk = true
        text = new
        loadingFromDisk = false
    }

    private func externalChange(_ new: String) {
        setFromDisk(new)
        try? history.record(new, for: url, origin: .external)
        review.externalChange(current: new)
        current = nil
    }

    func markReviewed() {
        review.markReviewed(current: text)
        try? history.setReviewedBaseline(text, for: url)
        current = nil
    }

    /// The change the reader stepped to, if it is still one of the changes (typing can replace it).
    var currentChange: TextChange? { current.flatMap { c in review.changes.first { $0 == c } } }

    /// Marks the selected change reviewed and steps to the next one.
    func markCurrentReviewed() {
        guard let change = currentChange else { return }
        review.markReviewed(change, current: text)
        try? history.setReviewedBaseline(review.baseline, for: url)
        current = nil
        if !review.changes.isEmpty { step(forward: true) }
    }

    /// Keeps the replaced text in history, then makes `version` the text as an ordinary edit.
    func restore(_ version: HistoryStore.Version) throws {
        guard conflictingDiskText == nil, !isReadOnly else { return }
        let old = try history.text(of: version)
        try history.record(text, for: url, origin: .saved)
        text = old
    }

    /// The smallest UTF-16 range of `old` whose replacement turns it into `new`.
    nonisolated static func edit(_ old: String, _ new: String) -> (range: NSRange, replacement: String) {
        var a = old, b = new
        a.makeContiguousUTF8()
        b.makeContiguousUTF8()
        let found = a.utf8.withContiguousStorageIfAvailable { a in
            b.utf8.withContiguousStorageIfAvailable { b in edit(utf8: a, b) }
        }
        return (found ?? nil) ?? editByUnits(old, new)
    }

    /// `edit` over UTF-8 bytes, compared in place; the range never splits a Unicode scalar.
    private nonisolated static func edit(utf8 a: UnsafeBufferPointer<UInt8>, _ b: UnsafeBufferPointer<UInt8>)
        -> (range: NSRange, replacement: String) {
        @inline(__always) func continuation(_ byte: UInt8) -> Bool { byte & 0xC0 == 0x80 }
        let shorter = min(a.count, b.count)
        var p = 0
        while p < shorter, a[p] == b[p] { p += 1 }
        while p > 0, (p < a.count && continuation(a[p])) || (p < b.count && continuation(b[p])) { p -= 1 }
        var s = 0
        while s < shorter - p, a[a.count - 1 - s] == b[b.count - 1 - s] { s += 1 }
        // The suffix bytes are equal in both, so one check covers both strings.
        while s > 0, continuation(a[a.count - s]) { s -= 1 }
        var location = 0, length = 0
        for i in 0..<a.count - s where !continuation(a[i]) {
            let units = a[i] >= 0xF0 ? 2 : 1
            if i < p { location += units } else { length += units }
        }
        return (NSRange(location: location, length: length),
                String(decoding: UnsafeBufferPointer(rebasing: b[p..<b.count - s]), as: UTF8.self))
    }

    private nonisolated static func editByUnits(_ old: String, _ new: String) -> (range: NSRange, replacement: String) {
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
}

/// A file as read from disk.
struct FileContents: Equatable {
    var text: String
    /// A UTF-8 byte-order mark: kept out of `text`, where it would stop a first-line heading
    /// from parsing, and written back on save.
    var bom: Bool

    /// Byte for byte: `String ==` treats differently normalised text as equal.
    static func == (a: FileContents, b: FileContents) -> Bool {
        a.bom == b.bom && a.text.utf8.elementsEqual(b.text.utf8)
    }
}
