import Foundation

/// Um arquivo encontrado no cartão (ou numa pasta de origem).
public struct SourceFile: Identifiable, Equatable, Hashable, Codable, Sendable {
    public var url: URL
    public var size: Int64
    public var modificationDate: Date?

    public init(url: URL, size: Int64, modificationDate: Date?) {
        self.url = url
        self.size = size
        self.modificationDate = modificationDate
    }

    public var id: String { url.path }
    public var fileName: String { url.lastPathComponent }

    /// Identidade estável de uma foto, para saber se ela já foi importada antes.
    public var fingerprint: String {
        let seconds = modificationDate.map { Int64($0.timeIntervalSince1970) } ?? 0
        return "\(fileName.uppercased())|\(size)|\(seconds)"
    }
}

public enum ImportScanner {
    /// Procura fotos recursivamente, ignorando arquivos ocultos e os `._` que o
    /// macOS cria em cartões formatados em FAT/exFAT.
    public static func scan(_ root: URL, extensions: Set<String>, fileManager: FileManager = .default) -> [SourceFile] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        guard let enumerator = fileManager.enumerator(at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants]) else {
            return []
        }
        var files: [SourceFile] = []
        for case let url as URL in enumerator {
            let name = url.lastPathComponent
            if name.hasPrefix("._") || name.hasPrefix(".") { continue }
            guard extensions.contains(url.pathExtension.lowercased()) else { continue }
            let values = try? url.resourceValues(forKeys: Set(keys))
            guard values?.isRegularFile ?? true else { continue }
            files.append(SourceFile(url: url, size: Int64(values?.fileSize ?? 0), modificationDate: values?.contentModificationDate))
        }
        return files.sorted { lhs, rhs in
            switch (lhs.modificationDate, rhs.modificationDate) {
            case let (a?, b?) where a != b: return a < b
            default: return lhs.fileName.localizedStandardCompare(rhs.fileName) == .orderedAscending
            }
        }
    }

    /// Indica se o volume parece um cartão de câmera (tem pasta DCIM).
    public static func looksLikeCameraCard(_ volume: URL, fileManager: FileManager = .default) -> Bool {
        var isDirectory: ObjCBool = false
        return fileManager.fileExists(atPath: volume.appendingPathComponent("DCIM").path, isDirectory: &isDirectory) && isDirectory.boolValue
    }
}

public struct ImportItem: Identifiable, Equatable, Sendable {
    public var source: SourceFile
    public var destination: URL
    /// O nome foi alterado para não sobrescrever outra foto.
    public var renamed: Bool

    public var id: String { source.id }
}

public struct ImportPlan: Equatable, Sendable {
    public var items: [ImportItem]
    /// Fotos que já estão na pasta de destino (mesmo nome e tamanho).
    public var alreadyPresent: [SourceFile]

    public var totalBytes: Int64 { items.reduce(0) { $0 + $1.source.size } }
}

public enum ImportPlanner {
    /// Define o destino de cada arquivo, sem nunca sobrescrever nada.
    ///
    /// - `cameraTag`: devolve um nome curto da câmera (ex.: "6D") para resolver
    ///   conflitos quando duas câmeras geram o mesmo `IMG_1234`.
    public static func plan(
        files: [SourceFile],
        destinationFolder: URL,
        cameraTag: (SourceFile) -> String? = { _ in nil },
        fileManager: FileManager = .default
    ) -> ImportPlan {
        var items: [ImportItem] = []
        var present: [SourceFile] = []
        var claimed = Set<String>()

        for file in files {
            let name = file.fileName
            let target = destinationFolder.appendingPathComponent(name)
            if !claimed.contains(name.lowercased()), fileManager.fileExists(atPath: target.path) {
                let existingSize = (try? fileManager.attributesOfItem(atPath: target.path)[.size] as? NSNumber)?.int64Value
                if existingSize == file.size {
                    present.append(file)
                    claimed.insert(name.lowercased())
                    continue
                }
            }
            if !claimed.contains(name.lowercased()) && !fileManager.fileExists(atPath: target.path) {
                claimed.insert(name.lowercased())
                items.append(ImportItem(source: file, destination: target, renamed: false))
                continue
            }
            // Conflito: outro arquivo com o mesmo nome.
            let nameURL = URL(fileURLWithPath: name)
            let base = nameURL.deletingPathExtension().lastPathComponent
            let ext = nameURL.pathExtension
            var candidates: [String] = []
            if let tag = cameraTag(file), !tag.isEmpty { candidates.append("\(base)_\(tag)") }
            for counter in 2...999 { candidates.append("\(base)-\(counter)") }
            for candidate in candidates {
                let candidateName = ext.isEmpty ? candidate : "\(candidate).\(ext)"
                let url = destinationFolder.appendingPathComponent(candidateName)
                if !claimed.contains(candidateName.lowercased()) && !fileManager.fileExists(atPath: url.path) {
                    claimed.insert(candidateName.lowercased())
                    items.append(ImportItem(source: file, destination: url, renamed: true))
                    break
                }
            }
        }
        return ImportPlan(items: items, alreadyPresent: present)
    }
}
