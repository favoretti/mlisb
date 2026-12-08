import Foundation

/// Calls `onChange` on the main queue once the file or directory at `url` has changed and
/// stopped changing: 80 ms after the last event, and only when two looks 40 ms apart agree.
@MainActor final class FileWatcher {
    private let url: URL
    private let onChange: () -> Void
    nonisolated(unsafe) private var source: DispatchSourceFileSystemObject?
    private var settling: Task<Void, Never>?
    private var firstEvent: ContinuousClock.Instant?

    init(url: URL, onChange: @escaping () -> Void) {
        self.url = url
        self.onChange = onChange
        start(retries: 0)
    }

    deinit { source?.cancel() }

    private struct Stamp: Equatable { var size: Int?; var modified: Date? }

    private func stamp() -> Stamp {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        return Stamp(size: values?.fileSize, modified: values?.contentModificationDate)
    }

    /// Restarts the quiet period; a continuously growing file is still reported after about a second.
    private func changed() {
        let clock = ContinuousClock()
        let first = firstEvent ?? clock.now
        firstEvent = first
        settling?.cancel()
        settling = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            while let self, !Task.isCancelled {
                let before = self.stamp()
                try? await Task.sleep(for: .milliseconds(40))
                guard !Task.isCancelled else { return }
                if before == self.stamp() || clock.now - first > .seconds(1) { break }
            }
            guard let self, !Task.isCancelled else { return }
            self.firstEvent = nil
            self.onChange()
        }
    }

    private func start(retries: Int) {
        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else {
            // A tool that deletes then recreates the file leaves a short gap.
            guard retries > 0 else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                self?.start(retries: retries - 1)
            }
            return
        }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .extend, .delete, .rename], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                // Atomic saves replace the inode, so the old descriptor goes stale.
                if !source.data.isDisjoint(with: [.delete, .rename]) {
                    source.cancel()
                    self.start(retries: 10)
                }
                self.changed()
            }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        self.source = source
    }
}
