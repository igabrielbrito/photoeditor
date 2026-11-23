import AppKit
import SwiftUI

/// Cache de miniaturas em memória (as miniaturas ficam em disco no cache do app).
final class ThumbnailCache: @unchecked Sendable {
    static let shared = ThumbnailCache()
    private let cache = NSCache<NSURL, NSImage>()

    init() {
        cache.countLimit = 1500
    }

    func image(for url: URL) -> NSImage? {
        cache.object(forKey: url as NSURL)
    }

    func store(_ image: NSImage, for url: URL) {
        cache.setObject(image, forKey: url as NSURL)
    }

    func load(_ url: URL) async -> NSImage? {
        if let cached = image(for: url) { return cached }
        let image = await Task.detached(priority: .userInitiated) { NSImage(contentsOf: url) }.value
        if let image { store(image, for: url) }
        return image
    }
}

/// Mostra uma miniatura do cache de forma assíncrona.
struct ThumbnailImage: View {
    let url: URL?
    var contentMode: ContentMode = .fit
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            Rectangle().fill(.quaternary.opacity(0.5))
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else if url == nil {
                Image(systemName: "photo")
                    .font(.title)
                    .foregroundStyle(.tertiary)
            }
        }
        .task(id: url) {
            guard let url else {
                image = nil
                return
            }
            image = ThumbnailCache.shared.image(for: url)
            if image == nil { image = await ThumbnailCache.shared.load(url) }
        }
    }
}

/// Prévia grande, gerada a partir do RAW na hora.
struct LargePreview: View {
    let url: URL
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else {
                ProgressView()
            }
        }
        .task(id: url) {
            image = nil
            let target = url
            image = await Task.detached(priority: .userInitiated) { () -> NSImage? in
                guard let cg = PhotoAnalyzer.preview(of: target, maxSize: 2400) else { return nil }
                return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            }.value
        }
    }
}
