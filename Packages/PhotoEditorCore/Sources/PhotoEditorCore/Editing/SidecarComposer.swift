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
        }
    }

    public static let rejectedKeyword = "\(keywordPrefix): rejeitada"
    public static let highlightKeyword = "\(keywordPrefix): destaque"
    public static let denoiseKeyword = "\(keywordPrefix): Denoise sugerido"

    public static func compose(
        decision: CullDecision?,
        plan: EditPlan?,
        output: OutputSettings,
        creatorTool: String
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
        if plan?.denoiseSuggested == true {
            keywords.append(denoiseKeyword)
        }

        if output.writeKeywords {
            var seen = Set<String>()
            sidecar.keywords = keywords.filter { seen.insert($0).inserted }
        }
        return sidecar
    }
}
