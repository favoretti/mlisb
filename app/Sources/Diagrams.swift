import AppKit
import MarkdownEngine
import MlisbKit
import Observation

/// Feeds the engine's synchronous diagram hook from the async `RenderService`:
/// a miss returns nil and starts a render; the `Diagrams` that asked for it are told when it lands.
@MainActor final class DiagramStore {
    static let shared = DiagramStore()

    typealias Render = (DiagramLanguage, String, DiagramTheme) async throws -> Data

    private struct Key: Hashable { let language: DiagramLanguage; let theme: DiagramTheme; let source: String }
    struct Request: Hashable { let language: DiagramLanguage; let source: String }
    private var images: [Key: NSImage] = [:]
    private var pending: Set<Key> = []
    private var finished: Set<Request> = []
    private let observers = NSHashTable<Diagrams>.weakObjects()
    private let render: Render

    init(render: @escaping Render = { try await RenderService.shared.render($0, source: $1, theme: $2).pdf }) {
        self.render = render
    }

    fileprivate func add(_ observer: Diagrams) { observers.add(observer) }

    func image(language: String, source: String) -> NSImage? {
        guard let language = DiagramLanguage(rawValue: language.lowercased()) else { return nil }
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let key = Key(language: language, theme: dark ? .dark : .light, source: source)
        if let image = images[key] { return image }
        guard pending.insert(key).inserted else { return nil }
        Task {
            let image: NSImage?
            do {
                image = NSImage(data: try await render(language, source, key.theme))
            } catch {
                image = Self.errorImage("\(language.rawValue): \(error.localizedDescription)")
            }
            if images.count > 200 { images.removeAll() }
            images[key] = image
            pending.remove(key)
            finished.insert(Request(language: language, source: source))
            // One restyle for a burst of renders, not one per diagram.
            if pending.isEmpty {
                let done = finished
                finished = []
                for observer in observers.allObjects { observer.landed(done) }
            }
        }
        return nil
    }

    private static func errorImage(_ message: String) -> NSImage {
        let text = NSAttributedString(string: "⚠︎ " + message, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular),
            .foregroundColor: NSColor.systemRed,
        ])
        let bounds = text.boundingRect(with: NSSize(width: 640, height: 400), options: .usesLineFragmentOrigin)
        return NSImage(size: NSSize(width: ceil(bounds.width), height: ceil(bounds.height)), flipped: false) { rect in
            text.draw(with: rect, options: .usesLineFragmentOrigin)
            return true
        }
    }
}

/// One per editor. Its fingerprint changes only when a diagram this editor asked for lands,
/// so a render finishing for another document does not restyle this one.
@MainActor @Observable final class Diagrams: DiagramRenderer, @unchecked Sendable {
    private(set) var epoch = 0
    @ObservationIgnored private var requested: Set<DiagramStore.Request> = []
    @ObservationIgnored private let store: DiagramStore

    init(store: DiagramStore = .shared) {
        self.store = store
        store.add(self)
    }

    fileprivate func landed(_ done: Set<DiagramStore.Request>) {
        if !requested.isDisjoint(with: done) { epoch += 1 }
    }

    // The engine styles on the main thread only.
    nonisolated func image(language: String, source: String) -> NSImage? {
        MainActor.assumeIsolated {
            if let known = DiagramLanguage(rawValue: language.lowercased()) {
                requested.insert(DiagramStore.Request(language: known, source: source))
            }
            return store.image(language: language, source: source)
        }
    }

    nonisolated func fingerprint() -> AnyHashable {
        MainActor.assumeIsolated { epoch }
    }
}
