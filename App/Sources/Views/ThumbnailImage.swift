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
            Rectangle().fill(.fill.tertiary)
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
                    .transition(.opacity)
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
            if let cached = ThumbnailCache.shared.image(for: url) {
                image = cached
                return
            }
            let loaded = await ThumbnailCache.shared.load(url)
            withAnimation(.easeOut(duration: 0.15)) { image = loaded }
        }
    }
}

/// Prévia grande, gerada a partir do RAW na hora (ou a miniatura, se o RAW não estiver disponível).
struct LargePreview: View {
    let url: URL
    var fallback: URL?
    @State private var image: NSImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else if failed {
                ContentUnavailableView("Foto indisponível", systemImage: "photo.badge.exclamationmark", description: Text("O arquivo original não foi encontrado."))
            } else {
                ProgressView()
                    .controlSize(.large)
            }
        }
        .task(id: url) {
            image = nil
            failed = false
            let target = url
            let backup = fallback
            let loaded = await Task.detached(priority: .userInitiated) { () -> NSImage? in
                if let cg = PhotoAnalyzer.preview(of: target, maxSize: 2400) {
                    return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
                }
                return backup.flatMap { NSImage(contentsOf: $0) }
            }.value
            image = loaded
            failed = loaded == nil
        }
    }
}
