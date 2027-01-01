import Darwin
import Foundation
import PhotoEditorCore

/// Pastas no iCloud Drive (inclusive a Mesa e os Documentos, quando estão
/// sincronizados): com pouco espaço, o macOS tira as fotos do Mac e deixa só
/// na nuvem, e o Lightroom fica esperando o download.
///
/// O app descobre se a pasta do evento está no iCloud, mantém as fotos
/// baixadas enquanto você trabalha (como o "Manter Baixado" do Finder) e
/// libera o espaço quando você terminar.
enum ICloud {
    /// A pasta (ou a pasta acima dela, se ainda não existir) está no iCloud Drive?
    static func contains(_ url: URL) -> Bool {
        var current = url.standardizedFileURL
        while !FileManager.default.fileExists(atPath: current.path), current.pathComponents.count > 2 {
            current.deleteLastPathComponent()
        }
        if let values = try? current.resourceValues(forKeys: [.isUbiquitousItemKey]), values.isUbiquitousItem == true {
            return true
        }
        let path = current.resolvingSymlinksInPath().path
        return path.contains("/Library/Mobile Documents/") || path.contains("/Library/CloudStorage/iCloud")
    }

    /// Fotos da lista que estão só na nuvem (fora deste Mac).
    static func cloudOnly(in folder: URL, files: [String]) -> [String] {
        files.filter { name in
            let url = folder.file(name)
            guard let values = try? url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]),
                  values.isUbiquitousItem == true else { return false }
            return values.ubiquitousItemDownloadingStatus == .notDownloaded
        }
    }

    /// O conteúdo do arquivo está fora deste Mac (iCloud, Google Drive e outros):
    /// abrir faria o macOS baixar.
    static func isDataless(_ url: URL) -> Bool {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return false }
        return info.st_flags & 0x4000_0000 != 0 // SF_DATALESS
    }

    /// Mantém a pasta neste Mac e baixa o que estiver só na nuvem.
    static func keepDownloaded(_ folder: URL, files: [String] = []) {
        setPinned(folder, true)
        download(folder, files: files)
    }

    /// Deixa o macOS tirar as fotos do Mac de novo quando faltar espaço.
    static func allowRemoval(_ folder: URL) {
        setPinned(folder, false)
    }

    /// Baixa as fotos que estão só na nuvem (e os XMP ao lado delas).
    static func download(_ folder: URL, files: [String]) {
        let manager = FileManager.default
        for name in files {
            let image = folder.file(name)
            for url in [image, image.deletingPathExtension().appendingPathExtension("xmp")] {
                guard let values = try? url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]),
                      values.isUbiquitousItem == true, values.ubiquitousItemDownloadingStatus == .notDownloaded else { continue }
                try? manager.startDownloadingUbiquitousItem(at: url)
            }
        }
    }

    /// O mesmo atributo que o Finder usa no "Manter Baixado" (macOS 15 ou
    /// mais novo). Não é uma API documentada pela Apple: se o macOS ignorar,
    /// o app continua baixando as fotos quando você abre o evento.
    private static let pinAttribute = "com.apple.fileprovider.pinned#PX"

    static func isPinned(_ url: URL) -> Bool {
        url.withUnsafeFileSystemRepresentation { path in
            guard let path else { return false }
            return getxattr(path, pinAttribute, nil, 0, 0, 0) >= 0
        }
    }

    static func setPinned(_ url: URL, _ pinned: Bool) {
        url.withUnsafeFileSystemRepresentation { path in
            guard let path else { return }
            if pinned {
                var value: UInt8 = 0x31 // "1"
                _ = setxattr(path, pinAttribute, &value, 1, 0, 0)
            } else {
                _ = removexattr(path, pinAttribute, 0)
            }
        }
    }
}
