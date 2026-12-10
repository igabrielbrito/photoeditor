import Foundation

/// O que o app gravou no XMP de uma foto, para reconhecer depois o que mudou
/// no Lightroom.
public struct WrittenSidecar: Equatable, Codable, Sendable {
    /// Resumo dos ajustes de revelação (ver `DevelopComparison`).
    public var develop: [String: String]
    /// Nota e rótulo que estão no arquivo (os do app ou os que você deu no Lightroom).
    public var rating: Int?
    public var label: String?
    /// Palavras-chave que o app pôs (as que você pôs no Lightroom ficam de fora:
    /// assim o app sabe que são suas e não as tira).
    public var keywords: [String]
    /// Hash do arquivo como está agora (gravado pelo app ou já conferido).
    public var hash: String

    public init(develop: [String: String], rating: Int?, label: String?, keywords: [String], hash: String) {
        self.develop = develop
        self.rating = rating
        self.label = label
        self.keywords = keywords
        self.hash = hash
    }

    /// O XMP novo do app seria igual a este (sem contar a data)?
    public func matches(_ sidecar: Sidecar) -> Bool {
        develop == DevelopComparison.fingerprint(sidecar.settings) && rating == sidecar.rating
            && label == sidecar.label && Set(keywords) == Set(sidecar.keywords)
    }

    /// O arquivo foi regravado pelo Lightroom com os mesmos ajustes: a nota
    /// e o rótulo dele passam a ser a referência.
    public func adopting(_ file: Sidecar, hash: String) -> WrittenSidecar {
        WrittenSidecar(develop: develop, rating: file.rating, label: file.label, keywords: keywords, hash: hash)
    }
}

/// Situação do XMP de uma foto em relação ao que o app gravou.
public enum SidecarStatus: Equatable, Sendable {
    /// Ainda não existe XMP.
    case missing
    /// Exatamente o que o app gravou.
    case unchanged
    /// Os ajustes ainda são os do app; a nota, o rótulo ou as palavras-chave
    /// podem ter mudado (no Lightroom). O app ainda pode atualizar a foto.
    case appSettings(Sidecar, hash: String)
    /// Você mexeu nos ajustes no Lightroom (ou o arquivo não veio do app):
    /// o app não toca mais nele.
    case edited(Sidecar?)

    /// Os ajustes ainda são os do app (dá para regravar).
    public var isAppOwned: Bool {
        if case .edited = self { return false }
        return true
    }

    /// O XMP lido do disco, quando foi lido.
    public var file: Sidecar? {
        switch self {
        case let .appSettings(file, _): return file
        case let .edited(file): return file
        default: return nil
        }
    }
}

/// Grava sidecars sem nunca passar por cima de edições feitas no Lightroom.
///
/// O app compara os ajustes de revelação do arquivo com os que ele gravou.
/// Se só a nota, o rótulo ou as palavras-chave mudaram (você classificou a
/// foto no Lightroom), o app ainda atualiza os ajustes e mantém o que você
/// fez lá. Se os ajustes mudaram, a foto é sua: o app não toca mais nela.
public enum SidecarWriter {
    public enum Outcome: Equatable {
        /// O arquivo foi gravado.
        case written(WrittenSidecar)
        /// O arquivo já estava assim: nada foi gravado (o Lightroom não vê
        /// mudança à toa). Traz a referência atualizada.
        case current(WrittenSidecar)
        /// O XMP tem edições suas no Lightroom (ou não foi o app que gravou).
        case keptExisting

        /// O que guardar depois (nil = nada mudou na referência).
        public var record: WrittenSidecar? {
            switch self {
            case let .written(record), let .current(record): return record
            case .keptExisting: return nil
            }
        }
    }

    /// O que o app sabe sobre o XMP de uma foto.
    public struct Reference: Sendable {
        public var written: WrittenSidecar?
        /// Hash gravado pelas versões antigas do app (até a 0.7).
        public var legacyHash: String?
        /// Ajustes que essas versões gravaram (o plano guardado), para
        /// reconhecer os arquivos delas.
        public var legacySettings: DevelopSettings?

        public init(written: WrittenSidecar? = nil, legacyHash: String? = nil, legacySettings: DevelopSettings? = nil) {
            self.written = written
            self.legacyHash = legacyHash
            self.legacySettings = legacySettings
        }

        /// Resumo dos ajustes que o app gravou, se ele gravou algum.
        public var develop: [String: String]? {
            if let written { return written.develop }
            if legacyHash != nil { return DevelopComparison.fingerprint(legacySettings ?? .empty) }
            return nil
        }

        /// A referência depois de conferir o arquivo (o que o Lightroom
        /// mudou na nota e no rótulo vira a nova base).
        public func adopting(_ file: Sidecar, hash: String) -> WrittenSidecar? {
            if let written { return written.adopting(file, hash: hash) }
            guard let develop else { return nil }
            let ours = file.keywords.filter { $0.hasPrefix(SidecarComposer.keywordPrefix) }
            return WrittenSidecar(develop: develop, rating: file.rating, label: file.label, keywords: ours, hash: hash)
        }
    }

    /// Situação de um XMP já lido do disco (nil = não existe).
    public static func status(of data: Data?, reference: Reference) -> SidecarStatus {
        guard let data else { return .missing }
        let hash = ContentHash.hex(ContentHash.fnv1a64(data))
        if let known = reference.written?.hash ?? reference.legacyHash, known == hash { return .unchanged }
        guard let xml = String(data: data, encoding: .utf8), let file = try? Sidecar.parse(xml) else { return .edited(nil) }
        guard let develop = reference.develop, DevelopComparison.matches(file.settings, fingerprint: develop) else {
            return .edited(file)
        }
        return .appSettings(file, hash: hash)
    }

    /// Situação do XMP de uma foto.
    public static func status(for imageURL: URL, reference: Reference, fileManager: FileManager = .default) -> SidecarStatus {
        let url = Sidecar.sidecarURL(for: imageURL)
        guard fileManager.fileExists(atPath: url.path) else { return .missing }
        guard let data = try? Data(contentsOf: url) else { return .edited(nil) }
        return status(of: data, reference: reference)
    }

    /// - Parameter knownStatus: situação já conferida (evita ler o arquivo de novo).
    /// - Parameter decidedHere: você acabou de decidir a foto no app: a nota
    ///   e o rótulo do app valem mais que os do arquivo.
    public static func write(_ sidecar: Sidecar, for imageURL: URL, reference: Reference, knownStatus: SidecarStatus? = nil, decidedHere: Bool = false, fileManager: FileManager = .default) throws -> Outcome {
        let url = Sidecar.sidecarURL(for: imageURL)
        var final = sidecar
        var current: (file: Sidecar, hash: String)?
        switch knownStatus ?? status(for: imageURL, reference: reference, fileManager: fileManager) {
        case .missing:
            break
        case .unchanged:
            if let written = reference.written, written.matches(sidecar) { return .current(written) }
            // O arquivo pode ser o que o Lightroom regravou (com as suas palavras-chave).
            if let data = try? Data(contentsOf: url), let xml = String(data: data, encoding: .utf8), let file = try? Sidecar.parse(xml) {
                current = (file, ContentHash.hex(ContentHash.fnv1a64(data)))
            }
        case let .appSettings(file, hash):
            current = (file, hash)
        case .edited:
            return .keptExisting
        }
        if let (file, hash) = current {
            final = merge(sidecar, file: file, base: reference.written, decidedHere: decidedHere)
            // Nada a mudar (no máximo a forma do arquivo): não mexe no arquivo
            // (o Lightroom não vê mudança à toa).
            let develop = DevelopComparison.fingerprint(final.settings)
            if DevelopComparison.matches(file.settings, fingerprint: develop),
               final.rating == file.rating, final.label == file.label, Set(final.keywords) == Set(file.keywords) {
                return .current(WrittenSidecar(develop: develop, rating: file.rating, label: file.label, keywords: sidecar.keywords, hash: hash))
            }
        }
        let data = Data(final.xmlString().utf8)
        try data.write(to: url, options: .atomic)
        var written = record(final, data: data)
        // As palavras-chave do app (as suas, que vieram do arquivo, continuam suas).
        written.keywords = sidecar.keywords
        return .written(written)
    }

    /// O que fica guardado depois de gravar.
    public static func record(_ sidecar: Sidecar, data: Data) -> WrittenSidecar {
        WrittenSidecar(
            develop: DevelopComparison.fingerprint(sidecar.settings),
            rating: sidecar.rating,
            label: sidecar.label,
            keywords: sidecar.keywords,
            hash: ContentHash.hex(ContentHash.fnv1a64(data))
        )
    }

    /// Junta o XMP novo do app com o que você fez no Lightroom: se o app não
    /// mudou de ideia sobre a nota ou o rótulo (e você não acabou de decidir
    /// a foto no app), fica o do Lightroom; as palavras-chave que você pôs lá
    /// continuam.
    public static func merge(_ ours: Sidecar, file: Sidecar, base: WrittenSidecar?, decidedHere: Bool = false) -> Sidecar {
        var result = ours
        if let base, !decidedHere {
            if ours.rating == base.rating { result.rating = file.rating }
            if ours.label == base.label { result.label = file.label }
        }
        let known = Set(base?.keywords ?? [])
        var seen = Set(result.keywords)
        for keyword in file.keywords where !known.contains(keyword) && !keyword.hasPrefix(SidecarComposer.keywordPrefix) {
            if seen.insert(keyword).inserted { result.keywords.append(keyword) }
        }
        return result
    }

    /// O sidecar atual ainda é exatamente o que o app escreveu?
    public static func isUnchanged(for imageURL: URL, hash: String?, fileManager: FileManager = .default) -> Bool {
        guard let hash else { return false }
        let url = Sidecar.sidecarURL(for: imageURL)
        guard let data = try? Data(contentsOf: url) else { return false }
        return ContentHash.hex(ContentHash.fnv1a64(data)) == hash
    }
}
