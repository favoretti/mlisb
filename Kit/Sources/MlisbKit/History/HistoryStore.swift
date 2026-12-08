import CryptoKit
import Foundation

public enum HistoryError: Error, LocalizedError {
    case corruptBlob(String)
    public var errorDescription: String? {
        switch self {
        case .corruptBlob(let id): "Stored version \(id.prefix(8)) is missing or damaged."
        }
    }
}

// History is keyed by the file's standardized path, so a moved or renamed file starts a new history.
public struct HistoryStore: Sendable {
    public enum Origin: String, Codable, Sendable { case opened, saved, external }

    public struct Version: Codable, Identifiable, Equatable, Sendable {
        public let id: String
        public let date: Date
        public let byteCount: Int
        public let origin: Origin
    }

    private struct Index: Codable {
        var path: String
        var versions: [Version] = []  // newest first
        var baseline: String?         // blob id
    }

    private let directory: URL
    private let lock: NSLock
    var afterPlan: (@Sendable () -> Void)?  // test hook: runs between planning and applying a prune

    /// The app passes a folder inside Application Support.
    public init(directory: URL) {
        self.directory = directory
        self.lock = Self.locks.lock(for: directory.standardizedFileURL.path)
    }

    // One lock per directory, shared by every instance in the process.
    private static let locks = Locks()
    private final class Locks: @unchecked Sendable {
        private let guardLock = NSLock()
        private var byPath: [String: NSLock] = [:]
        func lock(for path: String) -> NSLock {
            guardLock.withLock {
                if let l = byPath[path] { return l }
                let l = NSLock()
                byPath[path] = l
                return l
            }
        }
    }

    /// Records `text` as the newest version of `file`. Returns nil (and stores nothing) when it equals the newest version.
    @discardableResult
    public func record(_ text: String, for file: URL, origin: Origin, date: Date = Date()) throws -> Version? {
        try lock.withLock {
            var index = readIndex(file) ?? Index(path: file.standardizedFileURL.path)
            let id = try storeBlob(text)
            if index.versions.first?.id == id { return nil }
            let version = Version(id: id, date: date, byteCount: text.utf8.count, origin: origin)
            index.versions.insert(version, at: 0)
            try write(index, to: indexURL(file))
            return version
        }
    }

    public func versions(for file: URL) -> [Version] { readIndex(file)?.versions ?? [] }

    public func text(of version: Version) throws -> String { try readBlob(version.id) }

    /// The reviewed baseline survives closing the file.
    public func setReviewedBaseline(_ text: String, for file: URL) throws {
        try lock.withLock {
            var index = readIndex(file) ?? Index(path: file.standardizedFileURL.path)
            index.baseline = try storeBlob(text)
            try write(index, to: indexURL(file))
        }
    }

    public func reviewedBaseline(for file: URL) -> String? {
        readIndex(file)?.baseline.flatMap { try? readBlob($0) }
    }

    /// Retention: 30 days, 25 MB per file, 250 MB overall. Always keeps each file's newest version and baseline.
    /// Plans from a snapshot without the lock, then applies each change to the current index under it.
    public func prune(now: Date = Date()) throws {
        let started = Date()
        let fm = FileManager.default
        let urls = (try? fm.contentsOfDirectory(at: directory.appendingPathComponent("index"), includingPropertiesForKeys: nil)) ?? []
        let indexes: [(url: URL, index: Index)] = urls.compactMap { u in readIndex(at: u).map { (u, $0) } }
        var sizes: [String: Int] = [:]
        for b in blobFiles() { sizes[b.url.lastPathComponent] = b.size }
        func size(_ id: String) -> Int { sizes[id] ?? 0 }

        let cutoff = now.addingTimeInterval(-30 * 86400)
        var kept: [[Version]] = []
        var dropped: [[Version]] = []
        for (_, index) in indexes {
            let vs = index.versions
            var keep = vs.enumerated().filter { $0.offset == 0 || $0.element.date >= cutoff }.map(\.element)
            var total = 0
            for (n, v) in keep.enumerated() {
                total += size(v.id)
                if total >= 25 << 20 { keep.removeSubrange(max(1, n)...); break }
            }
            kept.append(keep)
            var left = keep
            dropped.append(vs.filter { v in
                if let i = left.firstIndex(of: v) { left.remove(at: i); return false }
                return true
            })
        }

        var refs: [String: Int] = [:]
        for (i, (_, index)) in indexes.enumerated() {
            for id in kept[i].map(\.id) + [index.baseline].compactMap({ $0 }) { refs[id, default: 0] += 1 }
        }
        var total = refs.keys.reduce(0) { $0 + size($1) }
        let oldestFirst = kept.enumerated().flatMap { i, vs in vs.indices.dropFirst().map { (i, $0) } }
            .sorted { (kept[$0.0][$0.1].date, $0.0, $0.1) < (kept[$1.0][$1.1].date, $1.0, $1.1) }
        for (i, j) in oldestFirst where total >= 250 << 20 {
            let v = kept[i][j]
            dropped[i].append(v)
            refs[v.id, default: 1] -= 1
            if refs[v.id] == 0 { total -= size(v.id) }
        }

        afterPlan?()

        for (n, (url, _)) in indexes.enumerated() where !dropped[n].isEmpty {
            try lock.withLock {
                guard var index = readIndex(at: url) else { return }
                var pending = dropped[n]
                let count = index.versions.count
                index.versions = index.versions.enumerated().filter { offset, v in
                    guard offset > 0, let p = pending.firstIndex(of: v) else { return true }
                    pending.remove(at: p)
                    return false
                }.map(\.element)
                if index.versions.count != count { try write(index, to: url) }
            }
        }

        try lock.withLock {
            var live = Set<String>()
            for u in (try? fm.contentsOfDirectory(at: directory.appendingPathComponent("index"), includingPropertiesForKeys: nil)) ?? [] {
                if let index = readIndex(at: u) { live.formUnion(index.versions.map(\.id) + [index.baseline].compactMap { $0 }) }
            }
            // A blob newer than `started` may belong to a record this prune never saw.
            for b in blobFiles() where !live.contains(b.url.lastPathComponent) && b.date < started { try fm.removeItem(at: b.url) }
        }
    }

    // MARK: Storage

    private static func sha(_ d: Data) -> String {
        SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined()
    }

    private func indexURL(_ file: URL) -> URL {
        directory.appendingPathComponent("index/\(Self.sha(Data(file.standardizedFileURL.path.utf8))).json")
    }

    private func blobURL(_ id: String) -> URL { directory.appendingPathComponent("blobs/\(id)") }

    private func blobFiles() -> [(url: URL, size: Int, date: Date)] {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .creationDateKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory.appendingPathComponent("blobs"), includingPropertiesForKeys: keys)) ?? []
        return urls.map { u in
            let v = try? u.resourceValues(forKeys: Set(keys))
            return (u, v?.fileSize ?? 0, max(v?.contentModificationDate ?? .distantPast, v?.creationDate ?? .distantPast))
        }
    }

    private func readIndex(_ file: URL) -> Index? { readIndex(at: indexURL(file)) }

    private func readIndex(at url: URL) -> Index? {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Index.self, from: $0) }
    }

    private func write(_ index: Index, to url: URL) throws {
        try write(JSONEncoder().encode(index), to: url)
    }

    private func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    private func storeBlob(_ text: String) throws -> String {
        let raw = Data(text.utf8), id = Self.sha(raw)
        if !FileManager.default.fileExists(atPath: blobURL(id).path) {
            try write(try (raw as NSData).compressed(using: .zlib) as Data, to: blobURL(id))
        }
        return id
    }

    private func readBlob(_ id: String) throws -> String {
        guard let packed = try? Data(contentsOf: blobURL(id)),
              let raw = try? (packed as NSData).decompressed(using: .zlib) as Data,
              Self.sha(raw) == id else { throw HistoryError.corruptBlob(id) }
        return String(decoding: raw, as: UTF8.self)  // String(data:encoding:) would drop a BOM
    }
}
