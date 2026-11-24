import Foundation

/// Junta a decisão de seleção e a pré-edição num sidecar pronto para o Lightroom.
public enum SidecarComposer {
    public static let keywordPrefix = "PhotoEditor"

    /// Palavra-chave em português para cada motivo.
    public static func keyword(for reason: CullReason) -> String {
        switch reason {
        case .blurry: return "\(keywordPrefix): desfocada"
        case .eyesClosed: return "\(keywordPrefix): olhos fechados"
        case .overexposed: return "\(keywordPrefix): estourada"
        case .underexposed: return "\(keywordPrefix): escura"
        case .duplicate: return "\(keywordPrefix): repetida"
        case .badExpression: return "\(keywordPrefix): careta"
        case .missedFocus: return "\(keywordPrefix): foco no fundo"
        case .croppedFace: return "\(keywordPrefix): rosto cortado"
        }
    }

    public static let rejectedKeyword = "\(keywordPrefix): rejeitada"
    public static let highlightKeyword = "\(keywordPrefix): destaque"
    public static let denoiseKeyword = "\(keywordPrefix): Denoise sugerido"
    public static let reviewKeyword = "\(keywordPrefix): revisar edição"
    public static let monochromeSuggestionKeyword = "\(keywordPrefix): testar P&B"
    public static let backstageKeyword = "\(keywordPrefix): bastidores"

    /// "PhotoEditor: testar Palco Quente".
    public static func suggestionKeyword(presetName: String?) -> String {
        "\(keywordPrefix): testar \(presetName ?? "outro preset")"
    }

    /// Palavras-chave da pré-edição: sugestões para testar e revisão.
    public static func planKeywords(_ plan: EditPlan, presetNames: [String: String] = [:]) -> [String] {
        var keywords: [String] = []
        if plan.needsReview == true { keywords.append(reviewKeyword) }
        for alternative in plan.suggestions {
            if alternative.isMonochrome, !plan.isMonochrome {
                keywords.append(monochromeSuggestionKeyword)
            } else if alternative.presetID != plan.presetID {
                keywords.append(suggestionKeyword(presetName: alternative.presetID.flatMap { presetNames[$0] }))
            }
        }
        let backstageRule = plan.has(.backstageMonochrome) || plan.suggestions.contains(where: { $0.reason == .backstage })
        if backstageRule || plan.scene?.first == .backstage { keywords.append(backstageKeyword) }
        return keywords
    }

    public static func compose(
        decision: CullDecision?,
        plan: EditPlan?,
        output: OutputSettings,
        creatorTool: String,
        presetNames: [String: String] = [:]
    ) -> Sidecar {
        var sidecar = Sidecar(settings: plan?.settings ?? .empty, creatorTool: creatorTool)
        var keywords: [String] = []

        if let decision {
            if decision.verdict == .reject {
                switch output.rejectMarking {
                case .rejectRating: sidecar.rating = -1
                case .redLabel: sidecar.label = "Red"
                case .keywordOnly: break
                }
                keywords.append(rejectedKeyword)
            } else if decision.isHighlight, output.highlightRating > 0 {
                sidecar.rating = min(5, output.highlightRating)
                keywords.append(highlightKeyword)
            } else if output.keptRating > 0 {
                sidecar.rating = min(5, output.keptRating)
            }
            keywords += decision.allReasons.map(keyword(for:))
        }
        if let plan {
            if plan.denoiseSuggested == true { keywords.append(denoiseKeyword) }
            keywords += planKeywords(plan, presetNames: presetNames)
        }

        if output.writeKeywords {
            var seen = Set<String>()
            sidecar.keywords = keywords.filter { seen.insert($0).inserted }
        }
        return sidecar
    }
}
