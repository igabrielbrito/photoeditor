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
        case .notChosen: return "\(keywordPrefix): fora da prévia"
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

    // MARK: - Estrelas

    /// Estrelas de uma foto mantida (0 = nenhuma). Com "1 estrela =
    /// rejeitada", as mantidas começam em 2 e os destaques em 3.
    static func stars(highlight: Bool, output: OutputSettings) -> Int {
        let floor = output.rejectMarking == .oneStar ? 2 : 1
        let kept = output.keptRating > 0 ? max(floor, output.keptRating) : 0
        guard highlight, output.highlightRating > 0 else { return min(5, kept) }
        return min(5, max(output.highlightRating, output.rejectMarking == .oneStar ? max(kept, 2) + 1 : floor))
    }

    /// Nas marcações em que a rejeitada fica sem estrelas, tirar as estrelas
    /// de uma foto mantida é rejeitar.
    private static func zeroMeansRejected(_ output: OutputSettings) -> Bool {
        (output.rejectMarking == .rejectRating || output.rejectMarking == .keywordOnly) && output.keptRating > 0
    }

    /// O que você mudou no Lightroom (nota, bandeira ou rótulo) diz algo sobre
    /// manter ou rejeitar? nil = não diz nada.
    public static func verdictChange(from base: WrittenSidecar, to file: Sidecar, output: OutputSettings) -> Verdict? {
        // A bandeira é a resposta mais direta.
        let pick = file.pick ?? 0
        if pick != (base.pick ?? 0), pick != 0 { return pick < 0 ? .reject : .keep }

        let isRed = file.label?.lowercased() == "red", wasRed = base.label?.lowercased() == "red"
        if output.rejectMarking == .redLabel, isRed != wasRed { return isRed ? .reject : .keep }

        let was = base.rating ?? 0, now = file.rating ?? 0
        guard was != now else { return nil }
        if now < 0 { return .reject }
        if now > 0 { return output.rejectMarking == .oneStar && now == 1 ? .reject : .keep }
        // Zero estrelas agora.
        if was > 0 {
            if output.rejectMarking == .oneStar { return was == 1 ? .keep : nil }
            return zeroMeansRejected(output) ? .reject : nil
        }
        // De "rejeitada" (−1) para zero: o Lightroom mostra as duas do mesmo jeito.
        return nil
    }

    public static func compose(
        decision: CullDecision?,
        plan: EditPlan?,
        output: OutputSettings,
        creatorTool: String,
        presetNames: [String: String] = [:]
    ) -> Sidecar {
        var sidecar = Sidecar(settings: (plan?.settings ?? .empty).readyForSidecar(), creatorTool: creatorTool)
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
            } else {
                let highlight = decision.isHighlight && output.highlightRating > 0
                let stars = stars(highlight: highlight, output: output)
                if stars > 0 { sidecar.rating = stars }
                if highlight { keywords.append(highlightKeyword) }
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
