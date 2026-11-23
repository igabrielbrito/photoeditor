import Foundation

/// Um perfil reúne o estilo de um tipo de trabalho (cultos, ensaio em estúdio,
/// casal na floresta...): quais presets usar, quão rigorosa é a seleção, como
/// a pré-edição funciona e como o resultado é marcado para o Lightroom.
///
/// Todos os campos são decodificados com valores padrão, para que perfis
/// salvos por versões antigas do app continuem abrindo nas versões novas.
public struct Profile: Identifiable, Equatable, Codable, Sendable {
    public var id: UUID
    public var name: String
    /// Nome de um SF Symbol.
    public var symbol: String
    /// Começo sugerido para o nome dos eventos (ex.: "Culto" → "Culto Domingo Noite").
    public var eventNamePrefix: String
    public var importing: ImportSettings
    public var culling: CullingSettings
    public var editing: EditingSettings
    public var output: OutputSettings
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        symbol: String = "camera.aperture",
        eventNamePrefix: String = "",
        importing: ImportSettings = ImportSettings(),
        culling: CullingSettings = CullingSettings(),
        editing: EditingSettings = EditingSettings(),
        output: OutputSettings = OutputSettings(),
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.eventNamePrefix = eventNamePrefix
        self.importing = importing
        self.culling = culling
        self.editing = editing
        self.output = output
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// Perfil criado na primeira abertura do app.
    public static func makeDefault() -> Profile {
        var culling = CullingSettings()
        // Em cultos muita gente fecha os olhos orando/adorando: só marca, não rejeita.
        culling.eyesClosed = .flag
        return Profile(
            name: "Cultos e eventos",
            symbol: "music.mic",
            eventNamePrefix: "Culto",
            culling: culling
        )
    }

    enum CodingKeys: String, CodingKey {
        case id, name, symbol, eventNamePrefix, importing, culling, editing, output, createdAt, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Perfil"
        symbol = try c.decodeIfPresent(String.self, forKey: .symbol) ?? "camera.aperture"
        eventNamePrefix = try c.decodeIfPresent(String.self, forKey: .eventNamePrefix) ?? ""
        importing = try c.decodeIfPresent(ImportSettings.self, forKey: .importing) ?? ImportSettings()
        culling = try c.decodeIfPresent(CullingSettings.self, forKey: .culling) ?? CullingSettings()
        editing = try c.decodeIfPresent(EditingSettings.self, forKey: .editing) ?? EditingSettings()
        output = try c.decodeIfPresent(OutputSettings.self, forKey: .output) ?? OutputSettings()
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
    }
}

// MARK: - Importação

public struct ImportSettings: Equatable, Codable, Sendable {
    public enum FileTypes: String, Codable, CaseIterable, Sendable {
        case rawOnly
        case rawAndJPEG
    }

    public var fileTypes: FileTypes
    /// Quando duas câmeras geram o mesmo nome (IMG_1234), acrescenta o modelo: IMG_1234_6D.
    public var resolveNameCollisionsWithCamera: Bool

    public init(fileTypes: FileTypes = .rawOnly, resolveNameCollisionsWithCamera: Bool = true) {
        self.fileTypes = fileTypes
        self.resolveNameCollisionsWithCamera = resolveNameCollisionsWithCamera
    }

    public static let rawExtensions: Set<String> = ["cr2", "cr3", "crw", "nef", "nrw", "arw", "srf", "sr2", "raf", "orf", "rw2", "pef", "dng", "3fr", "iiq", "x3f", "srw"]
    public static let jpegExtensions: Set<String> = ["jpg", "jpeg", "heic", "hif"]

    public var extensions: Set<String> {
        switch fileTypes {
        case .rawOnly: return Self.rawExtensions
        case .rawAndJPEG: return Self.rawExtensions.union(Self.jpegExtensions)
        }
    }

    enum CodingKeys: String, CodingKey { case fileTypes, resolveNameCollisionsWithCamera }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        fileTypes = (try? c.decodeIfPresent(FileTypes.self, forKey: .fileTypes)) ?? .rawOnly
        resolveNameCollisionsWithCamera = try c.decodeIfPresent(Bool.self, forKey: .resolveNameCollisionsWithCamera) ?? true
    }
}

// MARK: - Seleção

/// O que fazer quando uma regra de seleção encontra um problema.
public enum RuleAction: String, Codable, CaseIterable, Sendable {
    /// Marca a foto como rejeitada.
    case reject
    /// Só marca (palavra-chave), sem rejeitar.
    case flag
    /// Não verifica.
    case ignore
}

public enum Rigor: String, Codable, CaseIterable, Sendable {
    case gentle
    case balanced
    case strict
}

public struct CullingSettings: Equatable, Codable, Sendable {
    public var enabled: Bool
    public var rigor: Rigor
    public var blur: RuleAction
    public var eyesClosed: RuleAction
    public var badExposure: RuleAction
    /// Fotos quase iguais tiradas em sequência.
    public var duplicates: RuleAction
    /// Quantas fotos manter de cada sequência.
    public var keepPerSequence: Int
    /// Intervalo máximo entre duas fotos da mesma sequência.
    public var sequenceMaxGapSeconds: Double
    /// Distância máxima entre vetores de características para considerar "a mesma cena".
    public var sequenceMaxDistance: Double

    public init(
        enabled: Bool = true,
        rigor: Rigor = .balanced,
        blur: RuleAction = .reject,
        eyesClosed: RuleAction = .flag,
        badExposure: RuleAction = .reject,
        duplicates: RuleAction = .reject,
        keepPerSequence: Int = 1,
        sequenceMaxGapSeconds: Double = 2.0,
        sequenceMaxDistance: Double = 0.6
    ) {
        self.enabled = enabled
        self.rigor = rigor
        self.blur = blur
        self.eyesClosed = eyesClosed
        self.badExposure = badExposure
        self.duplicates = duplicates
        self.keepPerSequence = keepPerSequence
        self.sequenceMaxGapSeconds = sequenceMaxGapSeconds
        self.sequenceMaxDistance = sequenceMaxDistance
    }

    enum CodingKeys: String, CodingKey {
        case enabled, rigor, blur, eyesClosed, badExposure, duplicates, keepPerSequence, sequenceMaxGapSeconds, sequenceMaxDistance
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = CullingSettings()
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? d.enabled
        rigor = (try? c.decodeIfPresent(Rigor.self, forKey: .rigor)) ?? d.rigor
        blur = (try? c.decodeIfPresent(RuleAction.self, forKey: .blur)) ?? d.blur
        eyesClosed = (try? c.decodeIfPresent(RuleAction.self, forKey: .eyesClosed)) ?? d.eyesClosed
        badExposure = (try? c.decodeIfPresent(RuleAction.self, forKey: .badExposure)) ?? d.badExposure
        duplicates = (try? c.decodeIfPresent(RuleAction.self, forKey: .duplicates)) ?? d.duplicates
        keepPerSequence = try c.decodeIfPresent(Int.self, forKey: .keepPerSequence) ?? d.keepPerSequence
        sequenceMaxGapSeconds = try c.decodeIfPresent(Double.self, forKey: .sequenceMaxGapSeconds) ?? d.sequenceMaxGapSeconds
        sequenceMaxDistance = try c.decodeIfPresent(Double.self, forKey: .sequenceMaxDistance) ?? d.sequenceMaxDistance
    }
}

// MARK: - Pré-edição

public struct EditingSettings: Equatable, Codable, Sendable {
    public var enabled: Bool
    /// Preset usado quando ainda não há exemplos suficientes (ou nenhum combina).
    public var defaultPresetID: String?
    /// Usa as fotos que você já editou para escolher preset e ajustes.
    public var learnFromExamples: Bool
    /// Mínimo de exemplos para começar a usar o aprendizado.
    public var minimumExamples: Int
    /// Quantas fotos parecidas consultar.
    public var neighbors: Int
    /// Aproxima a exposição de cada foto da exposição típica do evento.
    public var harmonizeExposure: Bool
    /// Quanto da diferença de exposição corrigir (0–1).
    public var exposureStrength: Double
    /// Correção máxima de exposição, em EV.
    public var maxExposureShift: Double
    /// Aproxima a temperatura de cor de cada foto da temperatura típica do evento.
    public var harmonizeWhiteBalance: Bool
    public var whiteBalanceStrength: Double
    /// Versão de processo usada quando o preset não informa uma.
    public var fallbackProcessVersion: String
    /// Como prever preset e ajustes a partir dos exemplos.
    public var method: PredictionMethod
    /// Pesos da comparação entre fotos (ajustados pela calibração automática).
    public var neighborWeights: NeighborWeights
    /// Marca com palavra-chave as fotos em que você provavelmente usaria Denoise.
    public var suggestDenoise: Bool

    public init(
        enabled: Bool = true,
        defaultPresetID: String? = nil,
        learnFromExamples: Bool = true,
        minimumExamples: Int = 20,
        neighbors: Int = 7,
        harmonizeExposure: Bool = true,
        exposureStrength: Double = 0.5,
        maxExposureShift: Double = 1.0,
        harmonizeWhiteBalance: Bool = false,
        whiteBalanceStrength: Double = 0.5,
        fallbackProcessVersion: String = "15.4",
        method: PredictionMethod = .automatic,
        neighborWeights: NeighborWeights = NeighborWeights(),
        suggestDenoise: Bool = true
    ) {
        self.enabled = enabled
        self.defaultPresetID = defaultPresetID
        self.learnFromExamples = learnFromExamples
        self.minimumExamples = minimumExamples
        self.neighbors = neighbors
        self.harmonizeExposure = harmonizeExposure
        self.exposureStrength = exposureStrength
        self.maxExposureShift = maxExposureShift
        self.harmonizeWhiteBalance = harmonizeWhiteBalance
        self.whiteBalanceStrength = whiteBalanceStrength
        self.fallbackProcessVersion = fallbackProcessVersion
        self.method = method
        self.neighborWeights = neighborWeights
        self.suggestDenoise = suggestDenoise
    }

    enum CodingKeys: String, CodingKey {
        case enabled, defaultPresetID, learnFromExamples, minimumExamples, neighbors, harmonizeExposure
        case exposureStrength, maxExposureShift, harmonizeWhiteBalance, whiteBalanceStrength, fallbackProcessVersion
        case method, neighborWeights, suggestDenoise
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = EditingSettings()
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? d.enabled
        defaultPresetID = try c.decodeIfPresent(String.self, forKey: .defaultPresetID)
        learnFromExamples = try c.decodeIfPresent(Bool.self, forKey: .learnFromExamples) ?? d.learnFromExamples
        minimumExamples = try c.decodeIfPresent(Int.self, forKey: .minimumExamples) ?? d.minimumExamples
        neighbors = try c.decodeIfPresent(Int.self, forKey: .neighbors) ?? d.neighbors
        harmonizeExposure = try c.decodeIfPresent(Bool.self, forKey: .harmonizeExposure) ?? d.harmonizeExposure
        exposureStrength = try c.decodeIfPresent(Double.self, forKey: .exposureStrength) ?? d.exposureStrength
        maxExposureShift = try c.decodeIfPresent(Double.self, forKey: .maxExposureShift) ?? d.maxExposureShift
        harmonizeWhiteBalance = try c.decodeIfPresent(Bool.self, forKey: .harmonizeWhiteBalance) ?? d.harmonizeWhiteBalance
        whiteBalanceStrength = try c.decodeIfPresent(Double.self, forKey: .whiteBalanceStrength) ?? d.whiteBalanceStrength
        fallbackProcessVersion = try c.decodeIfPresent(String.self, forKey: .fallbackProcessVersion) ?? d.fallbackProcessVersion
        method = (try? c.decodeIfPresent(PredictionMethod.self, forKey: .method)) ?? d.method
        neighborWeights = (try? c.decodeIfPresent(NeighborWeights.self, forKey: .neighborWeights)) ?? d.neighborWeights
        suggestDenoise = try c.decodeIfPresent(Bool.self, forKey: .suggestDenoise) ?? d.suggestDenoise
    }
}

/// Como a pré-edição usa as fotos de exemplo.
public enum PredictionMethod: String, Codable, CaseIterable, Sendable {
    /// Usa o método que acertou mais na última avaliação com os seus dados.
    case automatic
    /// Fotos mais parecidas (vizinhos mais próximos).
    case neighbors
    /// Modelo treinado no Mac com os seus exemplos.
    case model
    /// Média dos dois.
    case combined
}

/// Pesos da distância entre duas fotos na comparação por semelhança.
public struct NeighborWeights: Equatable, Codable, Sendable {
    /// Quantas fotos parecidas consultar.
    public var neighbors: Int
    /// Peso da diferença de ISO (por stop).
    public var iso: Double
    /// Peso da diferença de brilho médio.
    public var luma: Double
    /// Peso da diferença de temperatura de cor da câmera (por mired).
    public var whiteBalance: Double

    public init(neighbors: Int = 7, iso: Double = 0.08, luma: Double = 1.2, whiteBalance: Double = 1.0 / 150) {
        self.neighbors = neighbors
        self.iso = iso
        self.luma = luma
        self.whiteBalance = whiteBalance
    }

    enum CodingKeys: String, CodingKey { case neighbors, iso, luma, whiteBalance }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = NeighborWeights()
        neighbors = try c.decodeIfPresent(Int.self, forKey: .neighbors) ?? d.neighbors
        iso = try c.decodeIfPresent(Double.self, forKey: .iso) ?? d.iso
        luma = try c.decodeIfPresent(Double.self, forKey: .luma) ?? d.luma
        whiteBalance = try c.decodeIfPresent(Double.self, forKey: .whiteBalance) ?? d.whiteBalance
    }
}

// MARK: - Saída (o que vai para o Lightroom)

public struct OutputSettings: Equatable, Codable, Sendable {
    public enum RejectMarking: String, Codable, CaseIterable, Sendable {
        /// Nota −1 (convenção Adobe para "rejeitada").
        case rejectRating
        /// Rótulo vermelho.
        case redLabel
        /// Só palavra-chave.
        case keywordOnly
    }

    public var rejectMarking: RejectMarking
    /// Escreve palavras-chave com o motivo ("PhotoEditor: desfocada").
    public var writeKeywords: Bool
    /// Estrelas para as fotos mantidas (0 = nenhuma).
    public var keptRating: Int
    /// Estrelas para os destaques (as melhores do evento). 0 = desligado.
    public var highlightRating: Int
    /// Fração das melhores fotos marcadas como destaque.
    public var highlightFraction: Double

    public init(
        rejectMarking: RejectMarking = .rejectRating,
        writeKeywords: Bool = true,
        keptRating: Int = 0,
        highlightRating: Int = 0,
        highlightFraction: Double = 0.1
    ) {
        self.rejectMarking = rejectMarking
        self.writeKeywords = writeKeywords
        self.keptRating = keptRating
        self.highlightRating = highlightRating
        self.highlightFraction = highlightFraction
    }

    enum CodingKeys: String, CodingKey { case rejectMarking, writeKeywords, keptRating, highlightRating, highlightFraction }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = OutputSettings()
        rejectMarking = (try? c.decodeIfPresent(RejectMarking.self, forKey: .rejectMarking)) ?? d.rejectMarking
        writeKeywords = try c.decodeIfPresent(Bool.self, forKey: .writeKeywords) ?? d.writeKeywords
        keptRating = try c.decodeIfPresent(Int.self, forKey: .keptRating) ?? d.keptRating
        highlightRating = try c.decodeIfPresent(Int.self, forKey: .highlightRating) ?? d.highlightRating
        highlightFraction = try c.decodeIfPresent(Double.self, forKey: .highlightFraction) ?? d.highlightFraction
    }
}
