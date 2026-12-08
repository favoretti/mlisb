import MlisbKit
import XCTest
@testable import mlisb

@MainActor final class FileWatcherTests: XCTestCase {
    private var dir: URL!
    private var store: HistoryStore!
    private var file: URL { dir.appendingPathComponent("a.md") }

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("watch-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        store = HistoryStore(directory: dir.appendingPathComponent("History"))
        try Data("start\n".utf8).write(to: file)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private func externalVersions() -> Int { store.versions(for: file).filter { $0.origin == .external }.count }

    func testChunkedWriteIsOneReload() async throws {
        let document = Document(url: file, history: store)
        let chunks = (0..<10).map { "chunk \($0)\n" }
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: 0)
        for chunk in chunks {
            try handle.write(contentsOf: Data(chunk.utf8))
            try await Task.sleep(for: .milliseconds(15))
        }
        try handle.close()
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(document.text, chunks.joined())
        XCTAssertEqual(externalVersions(), 1)
    }

    func testSingleWriteLoadsQuickly() async throws {
        let document = Document(url: file, history: store)
        try Data("changed\n".utf8).write(to: file)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(document.text, "changed\n")
    }

    func testExternalChangeDuringEditsConflicts() async throws {
        let document = Document(url: file, history: store)
        document.text = "mine\n"
        try Data("theirs\n".utf8).write(to: file)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(document.conflictingDiskText, "theirs\n")
        XCTAssertEqual(document.text, "mine\n")
    }

    func testSaveDueBeforeTheDebouncedReloadDoesNotOverwrite() throws {
        let document = Document(url: file, history: store)
        document.text = "mine\n"
        try Data("theirs\n".utf8).write(to: file)
        document.save()
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "theirs\n")
        XCTAssertEqual(document.conflictingDiskText, "theirs\n")
    }

    func testOwnSaveIsNotAChange() async throws {
        let document = Document(url: file, history: store)
        document.text = "saved\n"
        document.save()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(document.text, "saved\n")
        XCTAssertNil(document.conflictingDiskText)
        XCTAssertEqual(externalVersions(), 0)
    }
}
