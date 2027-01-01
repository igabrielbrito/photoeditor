import Foundation
import PhotoEditorCore

// O que dizer de uma foto, igual em todas as telas: embaixo da miniatura, no
// painel e para o leitor de tela.

public extension SessionPhoto {
    /// Uma ou duas palavras, para baixo da miniatura.
    var note: String? {
        if error != nil { return tr("Não abriu") }
        guard let decision = effectiveDecision else { return nil }
        if verdict == .reject { return decision.rejectReasons.first?.label }
        if decision.isHighlight { return tr("Destaque") }
        // Você manteve: a dúvida do app não importa mais.
        if override == nil, decision.isOnlyOfMoment { return Self.onlyOfMoment }
        if override == nil, decision.neededFor != nil { return tr("Faz falta") }
        if override == nil, let flag = decision.flags.first { return flag.label }
        return nil
    }

    /// Todos os motivos, em uma linha: "Foco no fundo e olhos fechados".
    /// nil = nada a dizer.
    var reasonText: String? {
        guard let decision = effectiveDecision else { return nil }
        if verdict == .reject {
            guard !decision.rejectReasons.isEmpty else { return override == nil ? nil : tr("Escolha sua") }
            return Self.list(decision.rejectReasons.map(\.label))
        }
        if decision.isOnlyOfMoment {
            guard !decision.flags.isEmpty else { return Self.onlyOfMoment }
            return tr("\(Self.list(decision.flags.map(\.label))), mas é a única do momento")
        }
        if let category = decision.neededFor {
            guard !decision.flags.isEmpty else { return tr("Não há outra para \(category.label)") }
            return tr("\(Self.list(decision.flags.map(\.label))), mas não há outra para \(category.label)")
        }
        if !decision.flags.isEmpty { return Self.list(decision.flags.map(\.label)) }
        if decision.isHighlight { return tr("Entre as melhores do evento") }
        return decision.isSequencePick ? tr("Melhor da sequência") : nil
    }

    private static var onlyOfMoment: String { tr("Única do momento") }

    /// O que está decidido e por quem: "Mantida pelo app", "Rejeitada por você".
    var verdictText: String {
        guard isDecided else { return tr("Ainda não escolhida") }
        if verdict == .keep { return isReviewedByHand ? tr("Mantida por você") : tr("Mantida pelo app") }
        return isReviewedByHand ? tr("Rejeitada por você") : tr("Rejeitada pelo app")
    }

    /// De quem é a decisão: "Sua, travada".
    var decisionText: String {
        if override != nil { return isReviewedByHand ? tr("Sua, travada") : tr("Do app, travada") }
        guard isDecided else { return tr("Ainda não escolhida") }
        return decision?.changedByLearning == true ? tr("Do app, pelo seu critério") : tr("Do app")
    }

    /// Para o leitor de tela: "IMG_4200, rejeitada, foco no fundo, revisada por você".
    var spokenDescription: String {
        var parts = [baseName]
        if let error {
            parts.append(tr("não abriu: \(error)"))
            return parts.joined(separator: ", ")
        }
        guard analysis != nil else {
            parts.append(tr("esperando a análise"))
            return parts.joined(separator: ", ")
        }
        guard isDecided else {
            parts.append(tr("esperando a seleção"))
            return parts.joined(separator: ", ")
        }
        parts.append(verdict == .keep ? tr("mantida") : tr("rejeitada"))
        if let reasonText { parts.append(Self.lowercasedFirst(reasonText)) }
        if override != nil { parts.append(isReviewedByHand ? tr("revisada por você") : tr("revisada em conjunto")) }
        if plan?.isMonochrome == true, verdict == .keep { parts.append(tr("edição em preto e branco")) }
        return parts.joined(separator: ", ")
    }

    /// "IMG_4200" (sem a extensão).
    var baseName: String {
        guard let dot = id.lastIndex(of: "."), dot != id.startIndex else { return id }
        return String(id[..<dot])
    }

    /// "A", "A e b", "A, b e c"
    private static func list(_ names: [String]) -> String {
        Format.list(names.prefix(1) + names.dropFirst().map(lowercasedFirst))
    }

    private static func lowercasedFirst(_ text: String) -> String {
        text.prefix(1).lowercased() + text.dropFirst()
    }
}

/// Uma linha do painel: "Luz", "+0,35 EV".
public struct PhotoFact: Identifiable, Equatable, Sendable {
    public var label: String
    public var value: String
    public var id: String { label }

    public init(_ label: String, _ value: String) {
        self.label = label
        self.value = value
    }
}

public extension SessionPhoto {
    /// A edição em poucas linhas: preset, luz e temperatura.
    /// - Parameter presetName: o nome do preset do plano, se ele ainda existir no perfil.
    func editFacts(presetName: String?) -> [PhotoFact] {
        guard let plan, plan.source != .none else { return [] }
        var facts = [PhotoFact(tr("Preset"), presetName ?? (plan.presetID == nil ? tr("Nenhum") : tr("Não está mais no perfil")))]
        if plan.isMonochrome { facts.append(PhotoFact(tr("Cor"), tr("Preto e branco"))) }
        if let exposure = plan.settings.double("Exposure2012") { facts.append(PhotoFact(tr("Luz"), Format.exposure(exposure))) }
        if let temperature = plan.settings.double("Temperature") { facts.append(PhotoFact(tr("Temperatura"), Format.kelvin(temperature))) }
        return facts
    }

    /// Como a foto foi feita: "1/250 s · f/2,8 · ISO 3.200 · 135 mm".
    var cameraLine: String? {
        guard let analysis else { return nil }
        var parts: [String] = []
        if let shutter = analysis.shutterSeconds { parts.append(Format.shutter(shutter)) }
        if let aperture = analysis.aperture { parts.append("f/" + Format.shortDecimal(aperture)) }
        if let iso = analysis.iso { parts.append("ISO \(Format.number(Int(iso.rounded())))") }
        if let focal = analysis.focalLength { parts.append("\(Int(focal.rounded())) mm") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

public extension Format {
    /// "4.850 K"
    static func kelvin(_ value: Double) -> String {
        value.isFinite ? "\(number(Int(value.rounded()))) K" : "–"
    }
}

/// O que há em comum entre várias fotos escolhidas.
public struct PhotoGroup: Equatable, Sendable {
    public var count = 0
    public var kept = 0
    public var rejected = 0
    public var reviewed = 0

    public init(_ photos: some Sequence<SessionPhoto>) {
        for photo in photos {
            count += 1
            guard photo.isDecided else { continue }
            if photo.verdict == .keep { kept += 1 } else { rejected += 1 }
            if photo.override != nil { reviewed += 1 }
        }
    }

    /// A mesma decisão em todas (nil = misturadas).
    public var verdict: Verdict? {
        guard count > 0 else { return nil }
        if kept == count { return .keep }
        return rejected == count ? .reject : nil
    }
}
