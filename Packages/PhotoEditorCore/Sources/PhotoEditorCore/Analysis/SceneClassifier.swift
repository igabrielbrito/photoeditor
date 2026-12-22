import Foundation

/// Algo que o macOS reconheceu na foto (identificador em inglês, como "camera").
public struct SceneLabel: Equatable, Hashable, Codable, Sendable {
    public var identifier: String
    public var confidence: Double

    public init(identifier: String, confidence: Double) {
        self.identifier = identifier
        self.confidence = confidence
    }
}

/// Tipo de cena, do jeito que importa para a edição.
public enum SceneCategory: String, Codable, CaseIterable, Sendable {
    /// Voluntários e equipamento: câmera, tripé, computador, mesa de som.
    case backstage
    /// Palco: canhão de luz, instrumentos, microfone.
    case stage
    /// Adoração: mãos levantadas.
    case worship
    /// Retrato: um rosto grande.
    case portrait
    /// Grupo: três pessoas ou mais.
    case group
    /// Detalhe sem pessoas.
    case detail
}

/// O que o app concluiu sobre a cena.
public struct SceneAssessment: Equatable, Sendable {
    /// Chance (0–1) de ser bastidores (equipamento e voluntários).
    public var backstage: Double
    /// Chance (0–1) de ser palco.
    public var stage: Double
    /// Chance (0–1) de ser um momento de adoração (mãos levantadas).
    public var worship: Double
    /// Chance (0–1) de a cor estar estranha.
    public var strangeColor: Double
    /// Assunto iluminado sobre fundo escuro.
    public var lowKey: Bool
    /// Equipamentos reconhecidos (chaves de `SceneClassifier.equipmentNames`).
    public var equipment: [String]
    /// Categorias, da mais forte para a mais fraca.
    public var categories: [SceneCategory]

    public init(backstage: Double = 0, stage: Double = 0, worship: Double = 0, strangeColor: Double = 0, lowKey: Bool = false, equipment: [String] = [], categories: [SceneCategory] = []) {
        self.backstage = backstage
        self.stage = stage
        self.worship = worship
        self.strangeColor = strangeColor
        self.lowKey = lowKey
        self.equipment = equipment
        self.categories = categories
    }

    public var primary: SceneCategory? { categories.first }
}

/// Classifica a cena a partir do que o macOS reconheceu, das pessoas, da
/// pose e da luz. É uma regra simples e explicável; o aprendizado com as suas
/// fotos corrige o resto.
public enum SceneClassifier {
    struct Term {
        var prefix: String
        var weight: Double
        var key: String
    }

    /// Equipamentos que indicam bastidores. Comparados com o começo de cada
    /// palavra do identificador ("camera" pega "camera" e "cameras").
    static let equipmentTerms: [Term] = [
        Term(prefix: "camera", weight: 1.0, key: "camera"),
        Term(prefix: "camcorder", weight: 1.0, key: "camera"),
        Term(prefix: "videocamera", weight: 1.0, key: "camera"),
        Term(prefix: "lens", weight: 0.7, key: "camera"),
        Term(prefix: "tripod", weight: 1.0, key: "tripod"),
        Term(prefix: "computer", weight: 0.9, key: "computer"),
        Term(prefix: "laptop", weight: 0.95, key: "computer"),
        Term(prefix: "notebook", weight: 0.6, key: "computer"),
        Term(prefix: "monitor", weight: 0.6, key: "screen"),
        Term(prefix: "display", weight: 0.45, key: "screen"),
        Term(prefix: "screen", weight: 0.45, key: "screen"),
        Term(prefix: "television", weight: 0.4, key: "screen"),
        Term(prefix: "mixer", weight: 0.95, key: "soundDesk"),
        Term(prefix: "mixing", weight: 0.95, key: "soundDesk"),
        Term(prefix: "console", weight: 0.75, key: "soundDesk"),
        Term(prefix: "soundboard", weight: 1.0, key: "soundDesk"),
        Term(prefix: "audio", weight: 0.6, key: "soundDesk"),
        Term(prefix: "keyboard", weight: 0.4, key: "keyboard"),
        Term(prefix: "desk", weight: 0.45, key: "desk"),
        Term(prefix: "projector", weight: 0.75, key: "projector"),
        Term(prefix: "headphone", weight: 0.7, key: "headphones"),
        Term(prefix: "headset", weight: 0.7, key: "headphones"),
        Term(prefix: "electronic", weight: 0.55, key: "electronics"),
        Term(prefix: "cable", weight: 0.4, key: "cables"),
        Term(prefix: "studio", weight: 0.4, key: "studio"),
        Term(prefix: "video", weight: 0.6, key: "camera"),
        Term(prefix: "filming", weight: 0.9, key: "camera"),
        Term(prefix: "photographer", weight: 1.0, key: "camera"),
        Term(prefix: "photography", weight: 0.6, key: "camera")
    ]

    /// Palavras que indicam palco e apresentação.
    static let stageTerms: [Term] = [
        Term(prefix: "stage", weight: 1.0, key: "stage"),
        Term(prefix: "concert", weight: 1.0, key: "stage"),
        Term(prefix: "performance", weight: 0.8, key: "stage"),
        Term(prefix: "performer", weight: 0.8, key: "stage"),
        Term(prefix: "microphone", weight: 0.7, key: "stage"),
        Term(prefix: "guitar", weight: 0.7, key: "stage"),
        Term(prefix: "drum", weight: 0.7, key: "stage"),
        Term(prefix: "piano", weight: 0.5, key: "stage"),
        Term(prefix: "musical", weight: 0.7, key: "stage"),
        Term(prefix: "music", weight: 0.6, key: "stage"),
        Term(prefix: "singer", weight: 0.8, key: "stage"),
        Term(prefix: "singing", weight: 0.8, key: "stage"),
        Term(prefix: "spotlight", weight: 0.8, key: "stage"),
        Term(prefix: "nightclub", weight: 0.5, key: "stage")
    ]

    /// O que cada equipamento prova. Nomes diferentes para a mesma coisa
    /// (câmera, filmadora, fotografia; computador, monitor, teclado) são uma prova só.
    static let evidence: [String: String] = [
        "camera": "camera", "tripod": "tripod", "projector": "projector",
        "computer": "computer", "screen": "computer", "keyboard": "computer",
        "soundDesk": "sound", "headphones": "sound"
    ]

    /// Uma prova só no máximo sugere: abaixo do que faz o app aplicar o P&B sozinho.
    static let singleEvidenceCap = 0.5

    /// Chance de ser bastidores pelos equipamentos: provas diferentes se
    /// somam; a mesma, vista duas vezes, não. Palavras vagas (mesa, cabos,
    /// eletrônicos) só contam quando não há nada melhor.
    static func backstageScore(_ matches: [(key: String, strength: Double)]) -> Double {
        var proofs: [String: Double] = [:]
        var vague = 0.0
        for match in matches {
            if let proof = evidence[match.key] {
                proofs[proof] = max(proofs[proof] ?? 0, match.strength)
            } else {
                vague = max(vague, match.strength)
            }
        }
        guard proofs.count >= 2 else { return min(proofs.values.first ?? vague, singleEvidenceCap) }
        return noisyOr(proofs.sorted { $0.key < $1.key }.map(\.value))
    }

    /// Combina indícios independentes ("ou" com ruído): 1 − Π(1 − pᵢ).
    static func noisyOr(_ values: [Double]) -> Double {
        1 - values.reduce(1.0) { $0 * (1 - Stats.clamp($1, 0, 1)) }
    }

    static func matches(_ labels: [SceneLabel], _ terms: [Term]) -> [(key: String, strength: Double)] {
        var result: [(String, Double)] = []
        for label in labels {
            let words = label.identifier.lowercased().split(whereSeparator: { $0 == "_" || $0 == " " || $0 == "-" }).map(String.init)
            for term in terms where words.contains(where: { $0.hasPrefix(term.prefix) }) {
                result.append((term.key, label.confidence * term.weight))
            }
        }
        return result
    }

    public static func assess(_ photo: PhotoAnalysis) -> SceneAssessment {
        let labels = photo.sceneLabels ?? []
        let prominent = photo.prominentFaces()
        let lowKey = photo.subject?.isLowKey ?? false

        // Bastidores: equipamento reconhecido.
        let equipmentMatches = matches(labels, equipmentTerms).filter { $0.strength >= 0.08 }
        var backstage = backstageScore(equipmentMatches)
        var equipment: [String] = []
        for match in equipmentMatches.sorted(by: { $0.strength > $1.strength }) where !equipment.contains(match.key) {
            equipment.append(match.key)
        }

        // Palco: palavras de apresentação ou canhão de luz num rosto sobre fundo escuro.
        var stage = noisyOr(matches(labels, stageTerms).map(\.strength))
        if lowKey, !prominent.isEmpty { stage = max(stage, 0.5) }

        // Num palco, uma câmera no canto não transforma a foto em bastidores.
        backstage *= 1 - 0.4 * stage
        // Rosto grande, nítido e de frente é retrato de alguém, não do equipamento.
        if let face = prominent.max(by: { $0.bounds.width < $1.bounds.width }), face.bounds.width >= 0.2, !face.isProfile {
            backstage *= 0.7
        }

        // Adoração: mãos levantadas.
        var worship = 0.0
        if let raised = photo.handsRaised, raised > 0 {
            worship = raised >= 2 ? 0.9 : 0.65
        }

        let strangeColor = photo.color?.strangeColorScore ?? 0

        var scored: [(SceneCategory, Double)] = []
        if backstage >= 0.3 { scored.append((.backstage, backstage + 0.1)) }
        if worship >= 0.5 { scored.append((.worship, worship)) }
        if stage >= 0.45 { scored.append((.stage, stage)) }
        let people = max(photo.faces.count, photo.peopleCount ?? 0)
        if let largest = prominent.max(by: { $0.bounds.width < $1.bounds.width }), largest.bounds.width >= 0.15, prominent.count <= 2 {
            scored.append((.portrait, 0.6 + largest.bounds.width))
        }
        if people >= 3 { scored.append((.group, 0.5 + min(Double(people), 10) / 40)) }
        if people == 0, photo.peopleCount != nil, !labels.isEmpty { scored.append((.detail, 0.4)) }

        return SceneAssessment(
            backstage: backstage,
            stage: stage,
            worship: worship,
            strangeColor: strangeColor,
            lowKey: lowKey,
            equipment: equipment,
            categories: scored.sorted { $0.1 > $1.1 }.map(\.0)
        )
    }
}
