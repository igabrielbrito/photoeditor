import Foundation

/// O que o app gravou no XMP de uma foto, para reconhecer depois o que mudou
/// no Lightroom.
public struct WrittenSidecar: Equatable, Codable, Sendable {
    /// Nota e rótulo que o app quis dar à foto.
    public struct Marks: Equatable, Codable, Sendable {
        public var rating: Int?
        public var label: String?

        public init(rating: Int?, label: String?) {
            self.rating = rating
            self.label = label
        }
    }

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
    /// Bandeira do Lightroom que está no arquivo.
    public var pick: Int?
    /// O que o app queria na última gravação (nil nos registros até a 0.10).
    /// Sem isso, a nota que você deu no Lightroom pareceria do app e seria
    /// trocada na segunda atualização.
    public var appMarks: Marks?

    public init(develop: [String: String], rating: Int?, label: String?, keywords: [String], hash: String, pick: Int? = nil, appMarks: Marks? = nil) {
        self.develop = develop
        self.rating = rating
        self.label = label
        self.keywords = keywords
        self.hash = hash
        self.pick = pick
        self.appMarks = appMarks
    }

    /// A nota e o rótulo que o app tinha pedido.
    var requested: Marks { appMarks ?? Marks(rating: rating, label: label) }

    /// A nota que está no arquivo continua sendo nova para o app: ela só vira
    /// decisão na próxima conferência.
    mutating func keepsMarksAsNew(since before: WrittenSidecar) {
        rating = before.rating
        label = before.label
        pick = before.pick
        appMarks = before.requested
        // Diferente do arquivo: a conferência não passa direto por ele.
        hash = ""
    }

    /// As estrelas do arquivo são suas (dadas no Lightroom), e não as do app.
    public var hasYourStars: Bool { (rating ?? 0) != (requested.rating ?? 0) }

    /// O XMP novo do app pede o mesmo que da última vez?
    public func matches(_ sidecar: Sidecar) -> Bool {
        develop == DevelopComparison.fingerprint(sidecar.settings) && requested == sidecar.marks
            && Set(keywords) == Set(sidecar.keywords)
    }

    /// O arquivo foi regravado pelo Lightroom com os mesmos ajustes: a nota
    /// e o rótulo dele passam a ser a referência.
    public func adopting(_ file: Sidecar, hash: String) -> WrittenSidecar {
        var result = self
        result.rating = file.rating
        result.label = file.label
        result.pick = file.pick
        result.hash = hash
        result.appMarks = requested
        return result
    }

    /// A edição da foto é sua, e o app conferiu o arquivo: a nota, o rótulo e
    /// a bandeira de agora viram a referência. O hash continua o antigo: é por
    /// ele que o app sabe que a edição não é dele.
    mutating func sawInLightroom(_ file: Sidecar) {
        appMarks = requested
        rating = file.rating
        label = file.label
        pick = file.pick
    }
}

extension Sidecar {
    var marks: WrittenSidecar.Marks { WrittenSidecar.Marks(rating: rating, label: label) }
}

/// O que você mexeu numa foto no Lightroom.
public enum LightroomEdit: Equatable, Sendable {
    /// Ajustes que o app conhece (luz, cor, recorte, máscaras...).
    case adjustments([String])
    /// Só algo que o app não conhece: a foto fica protegida, mas não serve de exemplo.
    case unknownFeature([String])
    /// O arquivo já existia antes do app.
    case foreign
    /// Não deu para ler o arquivo.
    case unreadable

    /// Vale como exemplo do seu jeito de editar?
    public var isExample: Bool {
        switch self {
        case .adjustments, .foreign: return true
        case .unknownFeature, .unreadable: return false
        }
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
    /// o app não toca mais na edição.
    case edited(Sidecar?, LightroomEdit)

    /// Os ajustes ainda são os do app (dá para regravar).
    public var isAppOwned: Bool {
        if case .edited = self { return false }
        return true
    }

    /// A edição desta foto é sua e serve de exemplo?
    public var isExample: Bool {
        if case let .edited(_, edit) = self { return edit.isExample }
        return false
    }

    /// O XMP lido do disco, quando foi lido.
    public var file: Sidecar? {
        switch self {
        case let .appSettings(file, _): return file
        case let .edited(file, _): return file
        default: return nil
        }
    }
}

/// De onde veio a decisão de manter ou rejeitar que está sendo gravada.
public enum DecisionSource: Equatable, Sendable {
    /// Do app: a nota que você deu no Lightroom vale mais.
    case app
    /// Você acabou de decidir a foto no app: vale mais que o arquivo.
    case here(Verdict)
    /// Da nota que você deu no Lightroom: o arquivo já está certo.
    case lightroom
}

/// Grava sidecars sem nunca passar por cima de edições feitas no Lightroom.
///
/// O app compara os ajustes de revelação do arquivo com os que ele gravou.
/// Se só a nota, o rótulo ou as palavras-chave mudaram (você classificou a
/// foto no Lightroom), o app ainda atualiza os ajustes e mantém o que você
/// fez lá. Se os ajustes mudaram, a edição é sua: o app não toca mais nela.
///
/// Num arquivo que já existe, o app troca só o que é dele: título,
/// copyright, GPS, giro e tudo o mais continuam como estavam.
public enum SidecarWriter {
    public enum Outcome: Equatable {
        /// O arquivo foi gravado.
        case written(WrittenSidecar)
        /// O arquivo já estava assim: nada foi gravado (o Lightroom não vê
        /// mudança à toa). Traz a referência atualizada.
        case current(WrittenSidecar)
        /// A edição é sua: só a decisão que você acabou de tomar foi para o arquivo.
        case marked(WrittenSidecar)
        /// O XMP tem edições suas no Lightroom (ou não foi o app que gravou).
        case keptExisting

        /// O que guardar depois (nil = nada mudou na referência).
        public var record: WrittenSidecar? {
            switch self {
            case let .written(record), let .current(record), let .marked(record): return record
            case .keptExisting: return nil
            }
        }

        /// O arquivo mudou no disco?
        public var changedFile: Bool {
            switch self {
            case .written, .marked: return true
            case .current, .keptExisting: return false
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
            return WrittenSidecar(develop: develop, rating: file.rating, label: file.label, keywords: ours, hash: hash, pick: file.pick)
        }
    }

    // MARK: - Situação

    /// Situação de um XMP já lido do disco (nil = não existe).
    public static func status(of data: Data?, reference: Reference) -> SidecarStatus {
        guard let data else { return .missing }
        let hash = ContentHash.hex(ContentHash.fnv1a64(data))
        if let known = reference.written?.hash ?? reference.legacyHash, known == hash { return .unchanged }
        guard let xml = String(data: data, encoding: .utf8), let file = try? Sidecar.parse(xml) else { return .edited(nil, .unreadable) }
        guard let develop = reference.develop, develop != DevelopComparison.foreignFingerprint else { return .edited(file, .foreign) }
        switch DevelopComparison.change(file.settings, fingerprint: develop) {
        case .none: return .appSettings(file, hash: hash)
        case let .edited(keys): return .edited(file, .adjustments(keys))
        case let .unknownFeature(keys): return .edited(file, .unknownFeature(keys))
        }
    }

    /// Situação do XMP de uma foto.
    public static func status(for imageURL: URL, reference: Reference, fileManager: FileManager = .default) -> SidecarStatus {
        let url = Sidecar.sidecarURL(for: imageURL)
        guard fileManager.fileExists(atPath: url.path) else { return .missing }
        guard let data = try? Data(contentsOf: url) else { return .edited(nil, .unreadable) }
        return status(of: data, reference: reference)
    }

    // MARK: - Gravação

    /// - Parameter knownStatus: situação já conferida (evita ler o arquivo à toa).
    /// - Parameter decision: de onde veio a decisão (decide quem vale mais: a nota do app ou a do arquivo).
    /// - Parameter replacingEdits: você mandou atualizar também as fotos que
    ///   editou no Lightroom. `backup` recebe o arquivo como estava, antes; se
    ///   ele falhar, nada é gravado.
    public static func write(
        _ sidecar: Sidecar,
        for imageURL: URL,
        reference: Reference,
        knownStatus: SidecarStatus? = nil,
        decision: DecisionSource = .app,
        replacingEdits: Bool = false,
        backup: ((Data) throws -> Void)? = nil,
        fileManager: FileManager = .default
    ) throws -> Outcome {
        let url = Sidecar.sidecarURL(for: imageURL)
        let isDecision: Bool = { if case .here = decision { return true } else { return false } }()
        // O que dá para responder sem abrir o arquivo.
        switch knownStatus ?? status(for: imageURL, reference: reference, fileManager: fileManager) {
        case .missing where !fileManager.fileExists(atPath: url.path):
            let data = Data(sidecar.xmlString().utf8)
            try data.write(to: url, options: .atomic)
            return .written(record(sidecar, data: data))
        case .unchanged:
            if let written = reference.written, written.matches(sidecar),
               !isDecision || (written.fileMarks == sidecar.marks && (written.pick ?? 0) == 0) { return .current(written) }
        case let .edited(file, _):
            guard file != nil, isDecision || replacingEdits else { return .keptExisting }
        default:
            break
        }

        guard let data = try? Data(contentsOf: url), let xml = String(data: data, encoding: .utf8),
              let file = try? Sidecar.parse(xml), var document = SidecarDocument(xml) else { return .keptExisting }
        // O Lightroom pode ter gravado entre a conferência e agora: vale o que está no disco.
        let owned = status(of: data, reference: reference).isAppOwned
        guard owned || replacingEdits else {
            guard case let .here(verdict) = decision else { return .keptExisting }
            return try mark(sidecar, verdict: verdict, file: file, document: document, at: url, reference: reference)
        }

        let develop = DevelopComparison.fingerprint(sidecar.settings)
        SidecarMerge.apply(sidecar.settings, develop: develop, base: reference.develop ?? [:], file: file.settings, to: &document, replacingEdits: !owned)
        let marks = finalMarks(sidecar, file: file, base: reference.written, decision: decision)
        let pick = finalPick(file, decision: decision)
        setMarks(marks, pick: pick, file: file, in: &document)
        updateKeywords(sidecar, file: file, base: reference.written, in: &document)

        var record = WrittenSidecar(develop: develop, rating: marks.rating, label: marks.label, keywords: sidecar.keywords, hash: ContentHash.hex(ContentHash.fnv1a64(data)), pick: pick, appMarks: sidecar.marks)
        guard document.isChanged else { return .current(record) }
        if !owned { try backup?(data) }
        let output = finish(&document)
        try output.write(to: url, options: .atomic)
        record.hash = ContentHash.hex(ContentHash.fnv1a64(output))
        return .written(record)
    }

    /// O que fica guardado depois de gravar um arquivo novo.
    public static func record(_ sidecar: Sidecar, data: Data) -> WrittenSidecar {
        WrittenSidecar(
            develop: DevelopComparison.fingerprint(sidecar.settings),
            rating: sidecar.rating,
            label: sidecar.label,
            keywords: sidecar.keywords,
            hash: ContentHash.hex(ContentHash.fnv1a64(data)),
            pick: sidecar.pick,
            appMarks: sidecar.marks
        )
    }

    /// Você decidiu no app uma foto cuja edição é sua: só a nota (e o rótulo)
    /// vai para o arquivo; nenhum ajuste muda.
    private static func mark(_ sidecar: Sidecar, verdict: Verdict, file: Sidecar, document original: SidecarDocument, at url: URL, reference: Reference) throws -> Outcome {
        var document = original
        let pick = finalPick(file, decision: .here(verdict))
        setMarks(sidecar.marks, pick: pick, file: file, in: &document)
        // O hash antigo fica: é por ele (e pelos ajustes) que o app sabe que a edição é sua.
        var record = reference.written ?? WrittenSidecar(develop: reference.develop ?? DevelopComparison.foreignFingerprint, rating: nil, label: nil, keywords: [], hash: reference.legacyHash ?? "")
        record.rating = sidecar.rating
        record.label = sidecar.label
        record.pick = pick
        record.appMarks = sidecar.marks
        guard document.isChanged else { return .current(record) }
        try finish(&document).write(to: url, options: .atomic)
        return .marked(record)
    }

    private static func finish(_ document: inout SidecarDocument) -> Data {
        document.set("xmp:MetadataDate", Sidecar.iso8601(Date()))
        return Data(document.xmlString().utf8)
    }

    // MARK: - Nota, rótulo, bandeira e palavras-chave

    /// A nota e o rótulo que você deu no Lightroom são seus: o app só troca os
    /// que ele mesmo tinha posto, se mudou de ideia (ou quando você acabou de
    /// decidir a foto aqui).
    private static func finalMarks(_ ours: Sidecar, file: Sidecar, base: WrittenSidecar?, decision: DecisionSource) -> WrittenSidecar.Marks {
        switch decision {
        case .here: return ours.marks
        case .lightroom: return file.marks
        case .app:
            guard let requested = base?.requested else { return ours.marks }
            return WrittenSidecar.Marks(
                rating: ours.rating == requested.rating || isYours(file.rating, asked: requested.rating) ? file.rating : ours.rating,
                label: ours.label == requested.label || file.label != requested.label ? file.label : ours.label
            )
        }
    }

    /// A nota do arquivo é outra: foi você. Sem nota é o mesmo que zero, e o
    /// Lightroom troca a marca de rejeitada (−1) por zero sozinho.
    private static func isYours(_ rating: Int?, asked: Int?) -> Bool {
        let now = rating ?? 0, asked = asked ?? 0
        return now != asked && !(asked == -1 && now == 0)
    }

    /// A bandeira é sua: o app só tira a que contradiz o que você acabou de decidir aqui.
    private static func finalPick(_ file: Sidecar, decision: DecisionSource) -> Int? {
        guard case let .here(verdict) = decision, let pick = file.pick, pick != 0 else { return file.pick }
        return (pick > 0) == (verdict == .keep) ? pick : 0
    }

    private static func setMarks(_ marks: WrittenSidecar.Marks, pick: Int?, file: Sidecar, in document: inout SidecarDocument) {
        // Sem nota: zero, para o Lightroom tirar as estrelas que a foto tinha.
        if marks.rating != file.rating { document.set("xmp:Rating", String(marks.rating ?? 0)) }
        if marks.label != file.label { document.set("xmp:Label", marks.label) }
        if pick != file.pick { document.set("xmpDM:pick", pick.map(String.init)) }
    }

    /// Tira as palavras-chave do app que não valem mais e põe as novas. As
    /// suas ficam, e uma do app que você apagou no Lightroom não volta.
    private static func updateKeywords(_ sidecar: Sidecar, file: Sidecar, base: WrittenSidecar?, in document: inout SidecarDocument) {
        let wanted = Set(sidecar.keywords), before = Set(base?.keywords ?? [])
        let present = Set(file.keywords)
        let removing = present.filter { !wanted.contains($0) && (before.contains($0) || $0.hasPrefix(SidecarComposer.keywordPrefix)) }
        let adding = sidecar.keywords.filter { !present.contains($0) && !before.contains($0) }
        guard !removing.isEmpty || !adding.isEmpty else { return }
        document.updateKeywords(adding: adding, removing: removing)
    }

    /// O sidecar atual ainda é exatamente o que o app escreveu?
    public static func isUnchanged(for imageURL: URL, hash: String?, fileManager: FileManager = .default) -> Bool {
        guard let hash else { return false }
        let url = Sidecar.sidecarURL(for: imageURL)
        guard let data = try? Data(contentsOf: url) else { return false }
        return ContentHash.hex(ContentHash.fnv1a64(data)) == hash
    }
}

extension WrittenSidecar {
    /// A nota e o rótulo que estão no arquivo.
    var fileMarks: Marks { Marks(rating: rating, label: label) }
}

/// Leva os ajustes do app para um XMP que já existe.
enum SidecarMerge {
    /// - Parameter develop: resumo dos ajustes novos do app.
    /// - Parameter base: resumo do que o app tinha gravado antes.
    /// - Parameter replacingEdits: a edição do arquivo é sua e você mandou
    ///   trocar: luz, cor e curva passam a ser as do app; recorte, máscaras,
    ///   retoques e redução de ruído ficam.
    static func apply(_ ours: DevelopSettings, develop mine: [String: String], base: [String: String], file: DevelopSettings, to document: inout SidecarDocument, replacingEdits: Bool) {
        let theirs = DevelopComparison.fingerprint(file)
        var curveChanged = false

        for key in ours.values.keys.sorted() {
            guard let raw = ours.values[key] else { continue }
            guard let value = mine[key] else {
                // Versões, nomes de curva...: não descrevem a imagem.
                if file.values[key] == nil { document.set("crs:" + key, raw) }
                continue
            }
            if let now = theirs[key] {
                if DevelopComparison.same(key, value, now) { continue }
                // O Lightroom reescreve estes sozinho; o app não mudou de ideia.
                if DevelopCatalog.neverAnEdit.contains(key), let was = base[key], was == value { continue }
            }
            document.set("crs:" + key, raw)
            if key == "CameraProfile" { document.set("crs:CameraProfileDigest", ours.values["CameraProfileDigest"]) }
            if key == "LensProfileSetup" {
                // A lente presa ao preset sai: o Lightroom escolhe a de cada foto.
                for specific in DevelopSettings.lensSpecificKeys { document.set("crs:" + specific, ours.values[specific]) }
            }
        }

        for element in ours.elements {
            let name = element.localName
            guard let value = mine["@" + name] else {
                if file.element(name) == nil { document.setElement(element.name, element) }
                continue
            }
            if let now = theirs["@" + name], now == value { continue }
            document.setElement(element.name, element)
            if DevelopCatalog.curveElements.contains(name) { curveChanged = true }
        }

        // O que o app tinha posto e não quer mais.
        for key in base.keys where key != DevelopComparison.formatKey && mine[key] == nil {
            if key.hasPrefix("@") {
                let name = String(key.dropFirst())
                guard file.element(name) != nil else { continue }
                document.setElement("crs:" + name, nil)
                if DevelopCatalog.curveElements.contains(name) { curveChanged = true }
            } else if file.values[key] != nil {
                document.set("crs:" + key, nil)
            }
        }

        if replacingEdits {
            // A sua luz, cor e curva saem; o que é só desta foto fica.
            for key in file.values.keys where DevelopCatalog.isPortable(key) && ours.values[key] == nil && !DevelopCatalog.isMetadata(key) {
                document.set("crs:" + key, nil)
            }
            for element in file.elements where DevelopCatalog.isPortableElement(element.localName) && ours.element(element.localName) == nil {
                document.setElement(element.name, nil)
                if DevelopCatalog.curveElements.contains(element.localName) { curveChanged = true }
            }
        }
        // O nome da curva ("Linear", "Personalizada") acompanha os pontos.
        if curveChanged { document.set("crs:ToneCurveName2012", ours.values["ToneCurveName2012"]) }
        if !ours.isEmpty, file.values["HasSettings"]?.lowercased() != "true" { document.set("crs:HasSettings", "True") }
    }
}
