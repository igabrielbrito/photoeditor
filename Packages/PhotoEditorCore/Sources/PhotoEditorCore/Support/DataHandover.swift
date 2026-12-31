import Foundation

/// Traz para este app os dados de outro canal (do Dev para a versão final):
/// perfis, exemplos, revisões, eventos e miniaturas. Uma vez só, e sem mexer
/// no original.
///
/// Tudo é copiado primeiro para uma pasta à parte e só depois vai para o
/// lugar. Se o app fechar no meio, ele continua de onde parou.
public struct DataHandover: Sendable {
    /// As duas pastas de um canal.
    public struct Folders: Sendable {
        public var support: URL
        public var caches: URL

        public init(support: URL, caches: URL) {
            self.support = support
            self.caches = caches
        }
    }

    /// O que não veio.
    public struct Result: Equatable, Sendable {
        public var copied = 0
        /// Eventos, perfis ou arquivos que não deu para copiar.
        public var failed: [String] = []
    }

    public let source: Folders
    public let destination: Folders

    public init(from source: Folders, to destination: Folders) {
        self.source = source
        self.destination = destination
    }

    /// Fica de fora: o registro é de cada app.
    private static let skipped: Set<String> = ["Logs", "handover.json"]
    /// Pastas com um item por evento ou perfil, copiadas uma a uma.
    private static let shelves: Set<String> = ["Profiles", "Sessions", "Backups", "Thumbnails"]
    private static let stagingName = ".vindo-de-outro-canal"

    private struct Mark: Codable {
        var from: String
        var date: Date
        var copied: Int
    }

    private var files: FileManager { .default }
    private var mark: URL { destination.support.appendingPathComponent("handover.json") }
    /// Existe quando a cópia terminou e só falta pôr no lugar.
    private var completeFlag: URL { staging(destination.support).appendingPathComponent(".completa") }

    private func staging(_ folder: URL) -> URL { folder.appendingPathComponent(Self.stagingName, isDirectory: true) }

    /// Primeira vez que este app abre, com dados esperando do outro lado.
    public var isNeeded: Bool {
        guard !files.fileExists(atPath: mark.path) else { return false }
        return files.fileExists(atPath: completeFlag.path) || (!Self.hasData(destination.support) && Self.hasData(source.support))
    }

    /// Os dados do outro lado são de uma versão mais nova que esta?
    public var isFromNewerVersion: Bool { DataSafety(root: source.support).isFromNewerVersion }

    /// Há perfis ou eventos na pasta?
    static func hasData(_ folder: URL) -> Bool {
        ["Profiles", "Sessions"].contains { !visible(folder.appendingPathComponent($0)).isEmpty }
    }

    private static func visible(_ folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
    }

    /// - Parameter progress: quantos itens já vieram, de quantos.
    /// - Throws: o Mac ficou sem espaço ou não deixou gravar. Nada fica pela metade.
    public func run(progress: (Int, Int) -> Void = { _, _ in }) throws -> Result {
        var result = Result()
        if !files.fileExists(atPath: completeFlag.path) {
            do {
                result = try copy(progress: progress)
            } catch {
                removeStaging()
                throw error
            }
        }
        try putInPlace(destination.support)
        try putInPlace(destination.caches)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(Mark(from: source.support.lastPathComponent, date: Date(), copied: result.copied)).write(to: mark, options: .atomic)
        removeStaging()
        return result
    }

    // MARK: - Copiar

    private func copy(progress: (Int, Int) -> Void) throws -> Result {
        // Sobra de uma cópia que não terminou.
        removeStaging()
        let folders = [(source.support, destination.support), (source.caches, destination.caches)]
        var items: [(from: URL, to: URL, name: String)] = []
        for (from, to) in folders {
            for name in Self.visible(from) where !Self.skipped.contains(name) {
                let item = from.appendingPathComponent(name), target = staging(to).appendingPathComponent(name)
                if Self.shelves.contains(name) {
                    try files.createDirectory(at: target, withIntermediateDirectories: true)
                    items += Self.visible(item).map { (item.appendingPathComponent($0), target.appendingPathComponent($0), "\(name)/\($0)") }
                } else {
                    items.append((item, target, name))
                }
            }
        }
        var result = Result()
        for (index, item) in items.enumerated() {
            progress(index, items.count)
            do {
                try files.createDirectory(at: item.to.deletingLastPathComponent(), withIntermediateDirectories: true)
                try files.copyItem(at: item.from, to: item.to)
                result.copied += 1
            } catch {
                // Um arquivo ruim não impede o resto; falta de espaço, sim.
                if Self.isFatal(error) || result.copied == 0 && index == items.count - 1 { throw error }
                try? files.removeItem(at: item.to)
                result.failed.append(item.name)
            }
        }
        progress(items.count, items.count)
        try files.createDirectory(at: staging(destination.support), withIntermediateDirectories: true)
        try Data().write(to: completeFlag)
        return result
    }

    private static func isFatal(_ error: Error) -> Bool {
        let error = error as NSError
        return [error, error.userInfo[NSUnderlyingErrorKey] as? NSError].compactMap { $0 }.contains {
            ($0.domain == NSCocoaErrorDomain && [CocoaError.fileWriteOutOfSpace.rawValue, CocoaError.fileWriteVolumeReadOnly.rawValue].contains($0.code))
                || ($0.domain == NSPOSIXErrorDomain && [28, 30, 69].contains($0.code))
        }
    }

    // MARK: - Pôr no lugar

    /// Só troca pastas vazias: nunca apaga o que já existe aqui.
    private func putInPlace(_ folder: URL) throws {
        let staging = staging(folder)
        for name in Self.visible(staging) {
            let from = staging.appendingPathComponent(name), to = folder.appendingPathComponent(name)
            guard files.fileExists(atPath: to.path) else {
                try files.moveItem(at: from, to: to)
                continue
            }
            var isFolder: ObjCBool = false
            guard files.fileExists(atPath: from.path, isDirectory: &isFolder), isFolder.boolValue else { continue }
            // A pasta já existe: entra só o que falta.
            for child in Self.visible(from) where !files.fileExists(atPath: to.appendingPathComponent(child).path) {
                try files.moveItem(at: from.appendingPathComponent(child), to: to.appendingPathComponent(child))
            }
        }
    }

    private func removeStaging() {
        for folder in [destination.support, destination.caches] { try? files.removeItem(at: staging(folder)) }
    }
}
