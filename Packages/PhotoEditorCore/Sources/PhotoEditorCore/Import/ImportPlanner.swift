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

    /// Caminho de um arquivo dentro da pasta ("IMG_1234.CR2", "Dia 1/IMG_1234.CR2").
    public static func relativePath(of url: URL, in folder: URL) -> String {
        for (file, base) in [(url, folder), (url.resolvingSymlinksInPath(), folder.resolvingSymlinksInPath())] {
            let parts = file.standardizedFileURL.pathComponents, root = base.standardizedFileURL.pathComponents
            if parts.count > root.count, Array(parts.prefix(root.count)) == root { return parts.dropFirst(root.count).joined(separator: "/") }
        }
        return url.lastPathComponent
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
    /// O nome foi alterado para não se misturar com outra foto.
    public var renamed: Bool

    public init(source: SourceFile, destination: URL, renamed: Bool) {
        self.source = source
        self.destination = destination
        self.renamed = renamed
    }

    public var id: String { source.id }
}

public struct ImportPlan: Equatable, Sendable {
    public var items: [ImportItem]
    /// Fotos que já estão na pasta de destino (a mesma foto, conferida pela
    /// data ou pelo conteúdo). `destination` é o arquivo que já está lá.
    public var present: [ImportItem]

    public init(items: [ImportItem], present: [ImportItem] = []) {
        self.items = items
        self.present = present
    }

    public var alreadyPresent: [SourceFile] { present.map(\.source) }
    public var totalBytes: Int64 { items.reduce(0) { $0 + $1.source.size } }
}

public enum ImportPlanner {
    /// Define o destino de cada arquivo, sem nunca sobrescrever nada.
    ///
    /// Dois RAW nunca ficam com o mesmo nome, nem com extensões diferentes:
    /// `IMG_1234.CR2` e `IMG_1234.CR3` usariam o mesmo `IMG_1234.xmp`, e os
    /// ajustes de uma foto iriam para a outra. O JPEG acompanha o RAW dele.
    ///
    /// - `cameraTag`: devolve um nome curto da câmera (ex.: "6D") para resolver
    ///   conflitos quando duas câmeras geram o mesmo `IMG_1234`.
    public static func plan(
        files: [SourceFile],
        destinationFolder: URL,
        cameraTag: (SourceFile) -> String? = { _ in nil },
        fileManager: FileManager = .default
    ) -> ImportPlan {
        var taken = Set<String>()
        var rawBases = Set<String>()
        for name in (try? fileManager.contentsOfDirectory(atPath: destinationFolder.path)) ?? [] where !name.hasPrefix(".") {
            taken.insert(name.lowercased())
            if isRAW(name) { rawBases.insert(base(name).lowercased()) }
        }
        /// Nomes que já são de uma foto desta importação.
        var claimed = Set<String>()
        /// Nome novo de cada RAW renomeado, para o JPEG dele ir junto.
        var newBase: [String: String] = [:]
        var planned: [Int: ImportItem] = [:]
        var present: [Int: ImportItem] = [:]

        func sourceKey(_ file: SourceFile) -> String {
            file.url.deletingPathExtension().path.lowercased()
        }
        let rawSources = Set(files.filter { isRAW($0.fileName) }.map(sourceKey))

        func place(_ index: Int, _ file: SourceFile) {
            let name = file.fileName
            let ext = (name as NSString).pathExtension
            let raw = isRAW(name)
            let follows = !raw && rawSources.contains(sourceKey(file))
            let original = base(name)

            func attempt(_ candidate: String) -> Bool {
                let fileName = ext.isEmpty ? candidate : "\(candidate).\(ext)"
                let key = fileName.lowercased()
                let item = ImportItem(source: file, destination: destinationFolder.file(fileName), renamed: candidate != original)
                if taken.contains(key) {
                    // Já tem um arquivo com esse nome: é a mesma foto?
                    guard !claimed.contains(key), isSamePhoto(file, as: item.destination, fileManager: fileManager) else { return false }
                    present[index] = item
                } else {
                    // Outro RAW já usa esse nome (e o XMP dele).
                    if !follows, rawBases.contains(candidate.lowercased()) { return false }
                    planned[index] = item
                    taken.insert(key)
                }
                claimed.insert(key)
                if raw {
                    rawBases.insert(candidate.lowercased())
                    if candidate != original { newBase[sourceKey(file)] = candidate }
                }
                return true
            }

            if attempt(newBase[sourceKey(file)] ?? original) { return }
            if let tag = cameraTag(file), !tag.isEmpty, attempt("\(original)_\(tag)") { return }
            for counter in 2...9999 where attempt("\(original)-\(counter)") { return }
        }

        // Os RAW primeiro: o JPEG usa o nome que o RAW dele recebeu.
        for (index, file) in files.enumerated() where isRAW(file.fileName) { place(index, file) }
        for (index, file) in files.enumerated() where !isRAW(file.fileName) { place(index, file) }
        return ImportPlan(items: planned.keys.sorted().compactMap { planned[$0] }, present: present.keys.sorted().compactMap { present[$0] })
    }

    /// Fotos que o app analisa: o JPEG que acompanha um RAW é copiado, mas não
    /// é outra foto (os dois usam o mesmo XMP).
    public static func withoutCompanions(_ names: [String]) -> [String] {
        let raws = Set(names.filter(isRAW).map { ($0 as NSString).deletingPathExtension.lowercased() })
        return names.filter { isRAW($0) || !raws.contains(($0 as NSString).deletingPathExtension.lowercased()) }
    }

    static func isRAW(_ name: String) -> Bool { ImportSettings.rawExtensions.contains((name as NSString).pathExtension.lowercased()) }
    private static func base(_ name: String) -> String { (name as NSString).deletingPathExtension }

    /// A foto do cartão é a que já está na pasta? Mesmo tamanho e mesma data
    /// (os cartões guardam a hora de 2 em 2 segundos); com a data diferente
    /// (mudou o fuso ou o horário do Mac), comparando pedaços do conteúdo.
    static func isSamePhoto(_ file: SourceFile, as existing: URL, fileManager: FileManager = .default) -> Bool {
        guard let attributes = try? fileManager.attributesOfItem(atPath: existing.path),
              (attributes[.size] as? NSNumber)?.int64Value == file.size else { return false }
        if let date = attributes[.modificationDate] as? Date, let original = file.modificationDate, abs(date.timeIntervalSince(original)) <= 2 { return true }
        guard let a = try? FileCopier.sampleHash(file.url), let b = try? FileCopier.sampleHash(existing) else { return false }
        return a == b
    }
}

/// O disco de destino tem espaço para a importação?
public enum CopySpace: Equatable, Sendable {
    case fits
    /// Cabe, mas o Mac fica quase sem espaço.
    case tight(remaining: Int64)
    /// Não cabe: faltam estes bytes.
    case missing(Int64)

    /// Folga para os XMP, as prévias e o próprio macOS.
    static let reserve: Int64 = 1_000_000_000
    static let comfortable: Int64 = 10_000_000_000

    public static func check(needed: Int64, available: Int64?) -> CopySpace {
        guard let available, needed > 0 else { return .fits }
        let remaining = available - needed
        if remaining < reserve { return .missing(reserve - remaining) }
        return remaining < comfortable ? .tight(remaining: remaining) : .fits
    }
}

/// Por que a cópia de um arquivo falhou.
public enum CopyFailure: Equatable, Sendable {
    /// Só este arquivo: a importação segue com os outros.
    case file(String)
    /// Nada mais vai copiar (disco cheio, cartão removido).
    case stop(String)

    public static func classify(_ error: Error, sourceIsThere: Bool, destinationIsThere: Bool = true) -> CopyFailure {
        if !sourceIsThere { return .stop(sourceGone) }
        if !destinationIsThere { return .stop(tr("A pasta de destino não está mais disponível.")) }
        if let error = error as? FileCopyError {
            switch error {
            case .verificationFailed: return .file(tr("a cópia não ficou igual ao original"))
            case .cannotOpen: return .file(tr("não deu para abrir o arquivo no cartão"))
            case .destinationExists: return .file(tr("já existe um arquivo com esse nome na pasta"))
            }
        }
        var current: NSError? = error as NSError
        while let found = current {
            if found.domain == NSCocoaErrorDomain, found.code == CocoaError.fileWriteOutOfSpace.rawValue { return .stop(Self.diskFull) }
            if found.domain == NSCocoaErrorDomain, found.code == CocoaError.fileWriteVolumeReadOnly.rawValue { return .stop(tr("O disco de destino não aceita gravação.")) }
            if found.domain == NSPOSIXErrorDomain {
                switch Int32(found.code) {
                case ENOSPC, EDQUOT: return .stop(Self.diskFull)
                case EROFS: return .stop(tr("O disco de destino não aceita gravação."))
                default: break
                }
            }
            current = found.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return .file(tr("não deu para ler o arquivo no cartão"))
    }

    static let diskFull = tr("O disco do Mac encheu durante a cópia.")
    static let sourceGone = tr("O cartão foi desconectado durante a cópia.")
    static let sourceHanging = tr("O leitor de cartão parou de responder durante a cópia.")
}

/// A ordem da cópia: cada arquivo uma vez e, no fim, mais uma tentativa nos
/// que falharam (um leitor de cartão às vezes engasga). Um arquivo ruim nunca
/// impede os outros.
public struct CopyRun: Sendable {
    public private(set) var copied: [ImportItem] = []
    /// O que não foi copiado, com o motivo.
    public private(set) var missing: [MissingFile] = []
    private var waiting: ArraySlice<ImportItem>
    private var again: [ImportItem] = []
    private var isSecondTry = false

    public init(_ items: [ImportItem]) { waiting = items[...] }

    public mutating func next() -> ImportItem? {
        if waiting.isEmpty, !isSecondTry, !again.isEmpty {
            isSecondTry = true
            waiting = again[...]
            again = []
        }
        return waiting.popFirst()
    }

    public mutating func succeeded(_ item: ImportItem) { copied.append(item) }

    public mutating func failed(_ item: ImportItem, reason: String) {
        if isSecondTry {
            missing.append(MissingFile(name: item.source.fileName, reason: reason))
        } else {
            again.append(item)
        }
    }

    /// Nada mais vai copiar: o que falta (com o arquivo em que parou) fica na lista.
    public mutating func stop(at item: ImportItem, reason: String) {
        let left = [item] + Array(waiting) + again
        missing += left.map { MissingFile(name: $0.source.fileName, reason: reason) }
        waiting = []
        again = []
    }

    /// Tudo foi copiado e conferido: o cartão pode ser solto.
    public var isComplete: Bool { waiting.isEmpty && again.isEmpty && missing.isEmpty }
}
