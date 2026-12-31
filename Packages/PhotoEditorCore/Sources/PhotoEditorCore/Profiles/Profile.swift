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
    /// Estilos de edição dentro do perfil e qual câmera segue cada um.
    public var styleBook: StyleBook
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
        styleBook: StyleBook = StyleBook(),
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
        self.styleBook = styleBook
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// Perfil criado na primeira abertura do app.
    public static func makeDefault() -> Profile {
        var culling = CullingSettings()
        // Em cultos muita gente fecha os olhos orando/adorando: só marca, não rejeita.
        culling.eyesClosed = .flag
        return Profile(
            name: tr("Cultos e eventos"),
            symbol: "music.mic",
            eventNamePrefix: tr("Culto"),
            culling: culling
        )
    }

    enum CodingKeys: String, CodingKey {
        case id, name, symbol, eventNamePrefix, importing, culling, editing, output, styleBook, createdAt, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.value(.id, or: UUID())
        name = c.value(.name, or: tr("Perfil"))
        symbol = c.value(.symbol, or: "camera.aperture")
        eventNamePrefix = c.value(.eventNamePrefix, or: "")
        importing = c.value(.importing, or: ImportSettings())
        culling = c.value(.culling, or: CullingSettings())
        editing = c.value(.editing, or: EditingSettings())
        output = c.value(.output, or: OutputSettings())
        styleBook = c.value(.styleBook, or: StyleBook())
        createdAt = c.value(.createdAt, or: Date())
        updatedAt = c.value(.updatedAt, or: Date())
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
        fileTypes = c.value(.fileTypes, or: .rawOnly)
        resolveNameCollisionsWithCamera = c.value(.resolveNameCollisionsWithCamera, or: true)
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

/// Quão nítida a foto precisa estar (como os níveis do Lightroom).
public enum FocusLevel: String, Codable, CaseIterable, Sendable {
    /// Não confere o foco.
    case off
    /// Só tira as totalmente borradas (quase desligado).
    case minimal
    /// Só tira as muito borradas (bom para fotos de voluntários).
    case tolerant
    case normal
    /// Só fica o que está bem focado.
    case demanding
    /// Só as muito nítidas.
    case strict
}

/// Onde o foco precisa estar.
public enum FocusTarget: String, Codable, CaseIterable, Sendable {
    /// No olho (o mais nítido dos dois).
    case eyes
    /// No rosto.
    case face
    /// Em alguma parte da foto (sem rostos, ou quando o assunto não é gente).
    case photo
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
    /// Duração máxima de uma sequência: uma cena longa vira várias.
    public var sequenceMaxSpanSeconds: Double
    /// Quando todas as fotos de um momento têm problema, a melhor fica.
    public var keepOnePerMoment: Bool
    /// Caretas: olhos semicerrados, boca torta no meio de uma palavra.
    public var expression: RuleAction
    /// Foco no fundo em vez do rosto.
    public var missedFocus: RuleAction
    /// Rosto principal cortado pela borda.
    public var croppedFace: RuleAction
    /// Quão exigente é a conferência de foco.
    public var focusLevel: FocusLevel
    /// Onde o foco precisa estar.
    public var focusTarget: FocusTarget
    /// Compara o foco só com as fotos da mesma câmera (voluntários com outra
    /// câmera e foco manual não são julgados pelas fotos da sua).
    public var focusPerCamera: Bool
    /// Ajuste do limite de foco por câmera, aprendido com as suas revisões
    /// (negativo = mais tolerante). "" vale para fotos sem câmera conhecida.
    public var learnedFocusOffsets: [String: Double]
    /// Usa o que o app aprendeu com as suas revisões (quando ele acerta mais que as regras).
    public var useLearning: Bool

    public init(
        enabled: Bool = true,
        rigor: Rigor = .balanced,
        blur: RuleAction = .reject,
        eyesClosed: RuleAction = .flag,
        badExposure: RuleAction = .reject,
        duplicates: RuleAction = .reject,
        keepPerSequence: Int = 1,
        sequenceMaxGapSeconds: Double = 2.0,
        sequenceMaxDistance: Double = 0.6,
        sequenceMaxSpanSeconds: Double = 10,
        keepOnePerMoment: Bool = true,
        expression: RuleAction = .reject,
        missedFocus: RuleAction = .reject,
        croppedFace: RuleAction = .flag,
        focusLevel: FocusLevel = .normal,
        focusTarget: FocusTarget = .eyes,
        focusPerCamera: Bool = true,
        learnedFocusOffsets: [String: Double] = [:],
        useLearning: Bool = true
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
        self.sequenceMaxSpanSeconds = sequenceMaxSpanSeconds
        self.keepOnePerMoment = keepOnePerMoment
        self.expression = expression
        self.missedFocus = missedFocus
        self.croppedFace = croppedFace
        self.focusLevel = focusLevel
        self.focusTarget = focusTarget
        self.focusPerCamera = focusPerCamera
        self.learnedFocusOffsets = learnedFocusOffsets
        self.useLearning = useLearning
    }

    enum CodingKeys: String, CodingKey {
        case enabled, rigor, blur, eyesClosed, badExposure, duplicates, keepPerSequence, sequenceMaxGapSeconds, sequenceMaxDistance
        case sequenceMaxSpanSeconds, keepOnePerMoment
        case expression, missedFocus, croppedFace, focusLevel, focusTarget, focusPerCamera, learnedFocusOffsets, useLearning
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = CullingSettings()
        enabled = c.value(.enabled, or: d.enabled)
        rigor = c.value(.rigor, or: d.rigor)
        blur = c.value(.blur, or: d.blur)
        eyesClosed = c.value(.eyesClosed, or: d.eyesClosed)
        badExposure = c.value(.badExposure, or: d.badExposure)
        duplicates = c.value(.duplicates, or: d.duplicates)
        keepPerSequence = c.value(.keepPerSequence, or: d.keepPerSequence)
        sequenceMaxGapSeconds = c.value(.sequenceMaxGapSeconds, or: d.sequenceMaxGapSeconds)
        sequenceMaxDistance = c.value(.sequenceMaxDistance, or: d.sequenceMaxDistance)
        sequenceMaxSpanSeconds = c.value(.sequenceMaxSpanSeconds, or: d.sequenceMaxSpanSeconds)
        keepOnePerMoment = c.value(.keepOnePerMoment, or: d.keepOnePerMoment)
        expression = c.value(.expression, or: d.expression)
        missedFocus = c.value(.missedFocus, or: d.missedFocus)
        croppedFace = c.value(.croppedFace, or: d.croppedFace)
        focusLevel = c.value(.focusLevel, or: d.focusLevel)
        focusTarget = c.value(.focusTarget, or: d.focusTarget)
        focusPerCamera = c.value(.focusPerCamera, or: d.focusPerCamera)
        learnedFocusOffsets = c.value(.learnedFocusOffsets, or: d.learnedFocusOffsets)
        useLearning = c.value(.useLearning, or: d.useLearning)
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
    /// Mede a exposição pelo assunto (rosto, pessoa) em vez da foto inteira.
    public var exposureBySubject: Bool
    /// Não deixa a correção estourar o rosto ou o assunto.
    public var protectHighlights: Bool
    /// Em fundos escuros (palco), segura a correção e compensa os pretos.
    public var protectBlacks: Bool
    /// O que fazer em cada tipo de cena (bastidores em P&B, cor estranha...).
    public var sceneRules: SceneRules
    /// Confere a edição com os dois métodos (semelhança e modelo) e sugere outra
    /// versão quando eles discordam.
    public var doubleCheck: Bool
    /// Usa o mesmo preset nas fotos de uma mesma cena.
    public var consistentScenes: Bool
    /// Como entregar as versões alternativas sugeridas.
    public var alternativeOutput: AlternativeOutput
    /// Quanto as suas edições recentes pesam mais que as antigas.
    public var recency: RecencyPreference
    /// Alinhar o horizonte e enquadrar.
    public var cropping: CroppingMode
    /// Fotos da mesma cena do evento ficam iguais às que você editou nele.
    public var copyEventEdits: Bool
    /// Com que intensidade um evento novo começa.
    public var intensity: StyleIntensity
    /// Um evento novo começa podendo ter fotos em preto e branco.
    public var allowMonochrome: Bool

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
        suggestDenoise: Bool = true,
        exposureBySubject: Bool = true,
        protectHighlights: Bool = true,
        protectBlacks: Bool = true,
        sceneRules: SceneRules = SceneRules(),
        doubleCheck: Bool = true,
        consistentScenes: Bool = true,
        alternativeOutput: AlternativeOutput = .keyword,
        recency: RecencyPreference = .medium,
        cropping: CroppingMode = .off,
        copyEventEdits: Bool = true,
        intensity: StyleIntensity = .full,
        allowMonochrome: Bool = true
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
        self.exposureBySubject = exposureBySubject
        self.protectHighlights = protectHighlights
        self.protectBlacks = protectBlacks
        self.sceneRules = sceneRules
        self.doubleCheck = doubleCheck
        self.consistentScenes = consistentScenes
        self.alternativeOutput = alternativeOutput
        self.recency = recency
        self.cropping = cropping
        self.copyEventEdits = copyEventEdits
        self.intensity = intensity
        self.allowMonochrome = allowMonochrome
    }

    enum CodingKeys: String, CodingKey {
        case recency, cropping, copyEventEdits, intensity, allowMonochrome
        case enabled, defaultPresetID, learnFromExamples, minimumExamples, neighbors, harmonizeExposure
        case exposureStrength, maxExposureShift, harmonizeWhiteBalance, whiteBalanceStrength, fallbackProcessVersion
        case method, neighborWeights, suggestDenoise
        case exposureBySubject, protectHighlights, protectBlacks, sceneRules, doubleCheck, consistentScenes, alternativeOutput
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = EditingSettings()
        enabled = c.value(.enabled, or: d.enabled)
        defaultPresetID = c.optional(.defaultPresetID)
        learnFromExamples = c.value(.learnFromExamples, or: d.learnFromExamples)
        minimumExamples = c.value(.minimumExamples, or: d.minimumExamples)
        neighbors = c.value(.neighbors, or: d.neighbors)
        harmonizeExposure = c.value(.harmonizeExposure, or: d.harmonizeExposure)
        exposureStrength = c.value(.exposureStrength, or: d.exposureStrength)
        maxExposureShift = c.value(.maxExposureShift, or: d.maxExposureShift)
        harmonizeWhiteBalance = c.value(.harmonizeWhiteBalance, or: d.harmonizeWhiteBalance)
        whiteBalanceStrength = c.value(.whiteBalanceStrength, or: d.whiteBalanceStrength)
        fallbackProcessVersion = c.value(.fallbackProcessVersion, or: d.fallbackProcessVersion)
        method = c.value(.method, or: d.method)
        neighborWeights = c.value(.neighborWeights, or: d.neighborWeights)
        suggestDenoise = c.value(.suggestDenoise, or: d.suggestDenoise)
        exposureBySubject = c.value(.exposureBySubject, or: d.exposureBySubject)
        protectHighlights = c.value(.protectHighlights, or: d.protectHighlights)
        protectBlacks = c.value(.protectBlacks, or: d.protectBlacks)
        sceneRules = c.value(.sceneRules, or: d.sceneRules)
        doubleCheck = c.value(.doubleCheck, or: d.doubleCheck)
        consistentScenes = c.value(.consistentScenes, or: d.consistentScenes)
        alternativeOutput = c.value(.alternativeOutput, or: d.alternativeOutput)
        recency = c.value(.recency, or: d.recency)
        cropping = c.value(.cropping, or: d.cropping)
        copyEventEdits = c.value(.copyEventEdits, or: d.copyEventEdits)
        intensity = c.value(.intensity, or: d.intensity)
        allowMonochrome = c.value(.allowMonochrome, or: d.allowMonochrome)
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

/// O que fazer quando a foto é de um tipo de cena.
public enum SceneAction: String, Codable, CaseIterable, Sendable {
    /// Aplica a edição (ex.: deixa em preto e branco).
    case apply
    /// Só sugere testar (palavra-chave e opção no app).
    case suggest
    /// Não faz nada.
    case ignore
}

/// Regras por tipo de cena.
public struct SceneRules: Equatable, Codable, Sendable {
    /// Bastidores e voluntários (câmera, tripé, computador, mesa de som): preto e branco.
    public var backstage: SceneAction
    /// Cor estranha (luz de LED forte, pele roxa ou azul): preto e branco.
    public var strangeColor: SceneAction
    /// Preset de preto e branco usado pelas regras. nil = escolhe sozinho
    /// (o P&B que você mais usa, ou o primeiro P&B importado).
    public var monochromePresetID: String?

    public init(backstage: SceneAction = .apply, strangeColor: SceneAction = .suggest, monochromePresetID: String? = nil) {
        self.backstage = backstage
        self.strangeColor = strangeColor
        self.monochromePresetID = monochromePresetID
    }

    enum CodingKeys: String, CodingKey { case backstage, strangeColor, monochromePresetID }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = SceneRules()
        backstage = c.value(.backstage, or: d.backstage)
        strangeColor = c.value(.strangeColor, or: d.strangeColor)
        monochromePresetID = c.optional(.monochromePresetID)
    }
}

/// Como as versões alternativas chegam ao Lightroom.
public enum AlternativeOutput: String, Codable, CaseIterable, Sendable {
    /// Palavra-chave "PhotoEditor: testar …" (e a troca pelo app).
    case keyword
    /// Também cria uma cópia do arquivo com a outra edição (IMG_1234-PB.CR2).
    case duplicate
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
    /// Peso da diferença de luz do assunto (rosto/pessoa).
    public var subject: Double
    /// Peso da diferença de cor (saturação, cor estranha).
    public var color: Double
    /// Peso da diferença de cena (bastidores, palco).
    public var scene: Double
    /// Quanto adaptar a exposição à luz desta foto (0 = repete a exposição das
    /// fotos parecidas; 1 = deixa o assunto tão claro quanto você deixou nelas).
    public var exposureAdaptation: Double

    public init(neighbors: Int = 7, iso: Double = 0.08, luma: Double = 1.2, whiteBalance: Double = 1.0 / 150, subject: Double = 0.8, color: Double = 0.6, scene: Double = 0.4, exposureAdaptation: Double = 0.5) {
        self.neighbors = neighbors
        self.iso = iso
        self.luma = luma
        self.whiteBalance = whiteBalance
        self.subject = subject
        self.color = color
        self.scene = scene
        self.exposureAdaptation = exposureAdaptation
    }

    enum CodingKeys: String, CodingKey { case neighbors, iso, luma, whiteBalance, subject, color, scene, exposureAdaptation }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = NeighborWeights()
        neighbors = c.value(.neighbors, or: d.neighbors)
        iso = c.value(.iso, or: d.iso)
        luma = c.value(.luma, or: d.luma)
        whiteBalance = c.value(.whiteBalance, or: d.whiteBalance)
        subject = c.value(.subject, or: d.subject)
        color = c.value(.color, or: d.color)
        scene = c.value(.scene, or: d.scene)
        exposureAdaptation = c.value(.exposureAdaptation, or: d.exposureAdaptation)
    }
}

// MARK: - Saída (o que vai para o Lightroom)

public struct OutputSettings: Equatable, Codable, Sendable {
    public enum RejectMarking: String, Codable, CaseIterable, Sendable {
        /// Nota −1 (a marca de "rejeitada" da Adobe; o Lightroom mostra sem estrelas).
        case rejectRating
        /// 1 estrela (as mantidas ficam com 2).
        case oneStar
        /// Rótulo vermelho.
        case redLabel
        /// Nenhuma marca: só fica sem estrelas.
        case keywordOnly
    }

    public var rejectMarking: RejectMarking
    /// Escreve palavras-chave com o motivo ("PhotoEditor: desfocada"). Desligado
    /// de fábrica: elas podem ir junto no JPEG entregue.
    public var writeKeywords: Bool
    /// Estrelas para as fotos mantidas (0 = nenhuma).
    public var keptRating: Int
    /// Estrelas para os destaques (as melhores do evento). 0 = desligado.
    public var highlightRating: Int
    /// Fração das melhores fotos marcadas como destaque.
    public var highlightFraction: Double
    /// Regra de estrelas com que estes ajustes foram salvos (ver `updatedToCurrentRatings`).
    public internal(set) var ratingsVersion: Int

    public init(
        rejectMarking: RejectMarking = .rejectRating,
        writeKeywords: Bool = false,
        keptRating: Int = 1,
        highlightRating: Int = 2,
        highlightFraction: Double = 0.1
    ) {
        self.rejectMarking = rejectMarking
        self.writeKeywords = writeKeywords
        self.keptRating = keptRating
        self.highlightRating = highlightRating
        self.highlightFraction = highlightFraction
        ratingsVersion = Self.currentRatingsVersion
    }

    /// Versão das notas:
    /// 2 = estrelas por padrão (1 rejeitada, 2 mantida, 3 destaque);
    /// 3 = rejeitada volta a ser a marca de rejeitada;
    /// 4 = rejeitada sem estrelas, mantida com 1 e destaque com 2, sem palavras-chave.
    static let currentRatingsVersion = 4

    /// Estes ajustes ainda são de uma regra de estrelas antiga?
    public var needsRatingsUpdate: Bool { ratingsVersion < Self.currentRatingsVersion }

    /// Os mesmos ajustes na regra atual. Estrelas de fábrica (2 e 3) viram 1 e
    /// 2; as que você escolheu ficam. As palavras-chave, que vinham ligadas,
    /// desligam. Vale para o perfil; os eventos prontos continuam com as
    /// estrelas que já têm (ver `ImportSession.output`).
    public func updatedToCurrentRatings() -> OutputSettings {
        guard needsRatingsUpdate else { return self }
        var result = self
        if keptRating == 2, highlightRating == 3 || highlightRating == 0 {
            result.keptRating = 1
            if highlightRating == 3 { result.highlightRating = 2 }
        }
        result.writeKeywords = false
        result.ratingsVersion = Self.currentRatingsVersion
        return result
    }

    enum CodingKeys: String, CodingKey { case rejectMarking, writeKeywords, keptRating, highlightRating, highlightFraction, ratingsVersion }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = OutputSettings()
        let version = c.value(.ratingsVersion, or: 1)
        ratingsVersion = version
        let isCurrent = version >= Self.currentRatingsVersion
        rejectMarking = c.value(.rejectMarking, or: d.rejectMarking)
        // O que falta num arquivo antigo tem o valor de fábrica daquela época.
        writeKeywords = c.value(.writeKeywords, or: (isCurrent ? d.writeKeywords : true))
        keptRating = c.value(.keptRating, or: (isCurrent ? d.keptRating : 2))
        highlightRating = c.value(.highlightRating, or: (isCurrent ? d.highlightRating : 3))
        highlightFraction = c.value(.highlightFraction, or: d.highlightFraction)
        // Perfis de antes das estrelas, ainda com as notas antigas de fábrica
        // (rejeitada −1, sem estrelas): passam a usar as estrelas.
        if version < 2, rejectMarking == .rejectRating, keptRating == 0, highlightRating == 0 {
            keptRating = 2
            highlightRating = 3
        }
        // A 0.8.0 pôs "1 estrela" nas rejeitadas por padrão: volta para a marca de rejeitada.
        if version == 2, rejectMarking == .oneStar { rejectMarking = .rejectRating }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(rejectMarking, forKey: .rejectMarking)
        try c.encode(writeKeywords, forKey: .writeKeywords)
        try c.encode(keptRating, forKey: .keptRating)
        try c.encode(highlightRating, forKey: .highlightRating)
        try c.encode(highlightFraction, forKey: .highlightFraction)
        // As versões 1 e 2 já foram convertidas para a 3 ao abrir.
        try c.encode(max(ratingsVersion, 3), forKey: .ratingsVersion)
    }
}
