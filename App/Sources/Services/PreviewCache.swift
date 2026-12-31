import AppKit
import PhotoEditorCore

/// Fotos grandes já abertas. A revisão abre as próximas antes de você chegar
/// nelas, então passar de foto é instantâneo.
@MainActor
final class PreviewCache {
    static let shared = PreviewCache()
    /// Lado maior da foto na tela.
    static let size = 2400
    private let previews = NSCache<NSURL, NSImage>()
    /// Em tamanho máximo, para ver de perto: poucas, porque são pesadas.
    private let originals = NSCache<NSURL, NSImage>()
    private var tasks: [URL: Task<NSImage?, Never>] = [:]
    private var originalTasks: [URL: Task<NSImage?, Never>] = [:]

    init() {
        previews.countLimit = 18
        previews.totalCostLimit = 360 * 1024 * 1024
        originals.countLimit = 2
    }

    func cached(_ url: URL) -> NSImage? { previews.object(forKey: url as NSURL) }
    func cachedOriginal(_ url: URL) -> NSImage? { originals.object(forKey: url as NSURL) }

    func load(_ url: URL, priority: TaskPriority = .userInitiated) async -> NSImage? {
        if let image = cached(url) { return image }
        if let task = tasks[url] { return await task.value }
        let task = Self.read(url, maxSize: Self.size, priority: priority)
        tasks[url] = task
        let image = await task.value
        tasks[url] = nil
        if let image { previews.setObject(image, forKey: url as NSURL, cost: Int(image.size.width * image.size.height * 4)) }
        return image
    }

    /// A foto inteira, do tamanho em que foi tirada.
    func loadOriginal(_ url: URL) async -> NSImage? {
        if let image = cachedOriginal(url) { return image }
        if let task = originalTasks[url] { return await task.value }
        let task = Self.read(url, maxSize: PhotoAnalyzer.fullSize, priority: .userInitiated)
        originalTasks[url] = task
        let image = await task.value
        originalTasks[url] = nil
        if let image { originals.setObject(image, forKey: url as NSURL) }
        return image
    }

    func prefetch(_ urls: [URL]) {
        for url in urls where cached(url) == nil && tasks[url] == nil {
            Task { _ = await self.load(url, priority: .utility) }
        }
    }

    private static func read(_ url: URL, maxSize: Int, priority: TaskPriority) -> Task<NSImage?, Never> {
        Task.detached(priority: priority) {
            guard let image = PhotoAnalyzer.preview(of: url, maxSize: maxSize) else { return nil }
            return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        }
    }
}
