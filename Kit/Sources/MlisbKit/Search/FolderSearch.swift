import Foundation

public struct SearchOptions: Sendable {
    public var caseSensitive = false
    public var wholeWord = false
    public var regex = false
    public init() {}
}

public struct SearchMatch: Equatable, Sendable {
    public let line: Int
    public let lineText: String
    public let range: NSRange
}

public struct FileMatches: Equatable, Sendable {
    public let url: URL
    public let matches: [SearchMatch]
}

public struct SearchReport: Equatable, Sendable {
    public let results: [FileMatches]
    /// The folder held more markdown files than `FolderSearch.fileLimit`; the rest were not searched.
    public let truncated: Bool
    public init(results: [FileMatches], truncated: Bool) { self.results = results; self.truncated = truncated }
}

public struct SearchError: LocalizedError, Sendable {
    public let errorDescription: String?
}

public enum FolderSearch {
    /// The one list of markdown extensions; bin/mlisb and app/project.yml repeat it (a test keeps them equal).
    public static let extensions: Set<String> = ["md", "markdown", "mdown", "mkd", "mdx", "qmd", "rmd", "mdc"]
    static let skipped: Set<String> = ["node_modules", "build", "DerivedData", "Pods", "vendor", "dist", "target"]

    public static let fileLimit = 20_000

    /// Markdown files under `root` (see `extensions`), sorted by path. At most `limit`.
    public static func markdownFiles(in root: URL, limit: Int = fileLimit) -> [URL] {
        markdownFileList(in: root, limit: limit).files
    }

    /// Like `markdownFiles`, and says whether the list was cut at `limit`.
    public static func markdownFileList(in root: URL, limit: Int = fileLimit) -> (files: [URL], truncated: Bool) {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .fileSizeKey]
        guard let walker = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]) else { return ([], false) }
        var files: [URL] = []
        // The enumerator never descends into symlinked directories.
        while let url = walker.nextObject() as? URL {
            let v = try? url.resourceValues(forKeys: keys)
            if v?.isDirectory == true {
                if skipped.contains(url.lastPathComponent) { walker.skipDescendants() }
            } else if extensions.contains(url.pathExtension.lowercased()), (v?.fileSize ?? 0) <= 5_000_000 {
                files.append(url)
            }
        }
        return (Array(files.sorted { $0.path < $1.path }.prefix(limit)), files.count > limit)
    }

    /// Text search across those files. Checks `Task.isCancelled` between files and returns what it has.
    public static func search(_ query: String, in root: URL, options: SearchOptions = SearchOptions(), maxMatches: Int = 2000) async throws -> [FileMatches] {
        try await report(query, in: root, options: options, maxMatches: maxMatches).results
    }

    /// `search`, plus whether the folder was too large to search whole.
    public static func report(_ query: String, in root: URL, options: SearchOptions = SearchOptions(), maxMatches: Int = 2000, fileLimit: Int = fileLimit) async throws -> SearchReport {
        guard !query.isEmpty else { return SearchReport(results: [], truncated: false) }
        var pattern = options.regex ? query : NSRegularExpression.escapedPattern(for: query)
        if options.wholeWord { pattern = "\\b(?:\(pattern))\\b" }
        let regex: NSRegularExpression
        do {
            regex = try NSRegularExpression(pattern: pattern, options: options.caseSensitive ? [] : [.caseInsensitive])
        } catch {
            throw SearchError(errorDescription: "Invalid regular expression: \(error.localizedDescription)")
        }
        let task = Task.detached {
            var results: [FileMatches] = []
            var total = 0
            let list = markdownFileList(in: root, limit: fileLimit)
            for url in list.files where total < maxMatches && !Task.isCancelled {
                guard let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) else { continue }
                let found = matches(of: regex, in: text as NSString, limit: maxMatches - total)
                if !found.isEmpty {
                    results.append(FileMatches(url: url, matches: found))
                    total += found.count
                }
            }
            return SearchReport(results: results, truncated: list.truncated)
        }
        return await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }

    static func matches(of regex: NSRegularExpression, in ns: NSString, limit: Int) -> [SearchMatch] {
        var out: [SearchMatch] = []
        var line = 1
        var scanned = 0
        guard limit > 0 else { return out }
        regex.enumerateMatches(in: ns as String, range: NSRange(location: 0, length: ns.length)) { m, _, stop in
            guard let m, m.range.length > 0 else { return }
            // Count line breaks since the previous match; \r\n counts once.
            for i in scanned..<m.range.location {
                let u = ns.character(at: i)
                if u == 10 || (u == 13 && !(i + 1 < ns.length && ns.character(at: i + 1) == 10)) { line += 1 }
            }
            scanned = m.range.location
            var start = 0, end = 0, contentsEnd = 0
            ns.getLineStart(&start, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: m.range.location, length: 0))
            var shown = NSRange(location: start, length: contentsEnd - start)
            if shown.length > 300 {
                let from = min(max(start, m.range.location - 100), contentsEnd - 300)
                shown = ns.rangeOfComposedCharacterSequences(for: NSRange(location: from, length: 300))
            }
            out.append(SearchMatch(line: line, lineText: ns.substring(with: shown), range: m.range))
            if out.count == limit { stop.pointee = true }
        }
        return out
    }
}
