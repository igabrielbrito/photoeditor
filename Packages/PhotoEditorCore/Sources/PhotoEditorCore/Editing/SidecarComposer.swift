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
        case .learned: return "\(keywordPrefix): pelo seu critério"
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

    /// Com "1 estrela = rejeitada", uma foto mantida nunca fica com 1 estrela.
    static func keptStars(_ stars: Int, output: OutputSettings) -> Int {
        output.rejectMarking == .oneStar && stars == 1 ? 2 : stars
    }

    /// Manter ou rejeitar, pela nota e pelo rótulo que você deu no Lightroom.
    /// nil = a nota não diz nada (sem estrelas, por exemplo).
    public static func verdict(rating: Int?, label: String?, output: OutputSettings) -> Verdict? {
        if rating == -1 { return .reject }
        if output.rejectMarking == .redLabel, label?.lowercased() == "red" { return .reject }
        guard let rating, rating > 0 else { return nil }
        if output.rejectMarking == .oneStar { return rating == 1 ? .reject : .keep }
        return .keep
    }

    /// O que mudou no Lightroom (nota ou rótulo) diz algo sobre manter ou rejeitar?
    public static func verdictChange(from base: (rating: Int?, label: String?), to file: Sidecar, output: OutputSettings) -> Verdict? {
        let ratingChanged = (base.rating ?? 0) != (file.rating ?? 0)
        let labelChanged = (base.label ?? "").lowercased() != (file.label ?? "").lowercased()
        guard ratingChanged || labelChanged else { return nil }
        if labelChanged, output.rejectMarking == .redLabel {
            if file.label?.lowercased() == "red" { return .reject }
            if base.label?.lowercased() == "red" { return .keep }
        }
        guard ratingChanged else { return nil }
        if let verdict = verdict(rating: file.rating, label: nil, output: output) { return verdict }
        // Você tirou a marca de rejeitada (a foto ficou sem nota): mantida.
        if verdict(rating: base.rating, label: nil, output: output) == .reject { return .keep }
        return nil
    }

    public static func compose(
        decision: CullDecision?,
        plan: EditPlan?,
        output: OutputSettings,
        creatorTool: String,
        presetNames: [String: String] = [:]
    ) -> Sidecar {
        var sidecar = Sidecar(settings: (plan?.settings ?? .empty).removingProcessedPixels().removingLensSpecifics(), creatorTool: creatorTool)
        var keywords: [String] = []

        if let decision {
            if decision.verdict == .reject {
                switch output.rejectMarking {
                case .oneStar: sidecar.rating = 1
                case .rejectRating: sidecar.rating = -1
                case .redLabel: sidecar.label = "Red"
                case .keywordOnly: break
                }
                keywords.append(rejectedKeyword)
            } else if decision.isHighlight, output.highlightRating > 0 {
                sidecar.rating = min(5, keptStars(output.highlightRating, output: output))
                keywords.append(highlightKeyword)
            } else if output.keptRating > 0 {
                sidecar.rating = min(5, keptStars(output.keptRating, output: output))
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
