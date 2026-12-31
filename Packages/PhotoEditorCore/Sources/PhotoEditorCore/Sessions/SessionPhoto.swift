import Foundation

/// Uma foto dentro de uma sessão de importação.
public struct SessionPhoto: Identifiable, Equatable, Sendable {
    /// Nome do arquivo na pasta do evento.
    public var id: String
    @usableFromInline var boxedAnalysis: Boxed<PhotoAnalysis>
    @usableFromInline var boxedDecision: Boxed<CullDecision>
    @usableFromInline var boxedPlan: Boxed<EditPlan>
    @usableFromInline var boxedWritten = Boxed<WrittenSidecar>(nil)
    @usableFromInline var boxedAlternativeWritten = Boxed<WrittenSidecar>(nil)
    /// Decisão manual na revisão (tem prioridade sobre a automática).
    public var override: Verdict?
    /// Hash do último sidecar que o app gravou (para não sobrescrever edições suas).
    public var writtenSidecarHash: String?
    public var error: String?
    /// Versão escolhida por você na revisão (mantida quando o evento é reprocessado).
    public var preferredVersion: EditAlternative.Reason?
    /// Cópia do arquivo criada com a versão alternativa (ex.: IMG_1234-PB.CR2).
    public var alternativeFile: String?
    /// Hash do sidecar gravado na cópia.
    public var alternativeSidecarHash: String?
    /// Analisar de novo (a análise antiga continua valendo até a nova chegar).
    public var needsAnalysis: Bool?
    /// Marcada como revisada junto com outras ("Marcar Todas como Revisadas"):
    /// sai da fila e fica como está, mas não ensina a seleção.
    public var reviewedInBulk: Bool?
    /// Destaque escolhido por você (nil = o app decide).
    public var highlight: Bool?
    /// Quanto somar à hora da câmera, em segundos. Vem do evento (ver
    /// `ImportSession.clocks`), e é refeito quando ele abre.
    public var clockOffset: Double = 0

    public init(id: String, analysis: PhotoAnalysis? = nil, decision: CullDecision? = nil, plan: EditPlan? = nil, override: Verdict? = nil, writtenSidecarHash: String? = nil, error: String? = nil, preferredVersion: EditAlternative.Reason? = nil, alternativeFile: String? = nil, alternativeSidecarHash: String? = nil) {
        self.id = id
        boxedAnalysis = Boxed(analysis)
        boxedDecision = Boxed(decision)
        boxedPlan = Boxed(plan)
        self.override = override
        self.writtenSidecarHash = writtenSidecarHash
        self.error = error
        self.preferredVersion = preferredVersion
        self.alternativeFile = alternativeFile
        self.alternativeSidecarHash = alternativeSidecarHash
    }

    // As partes grandes (ver `Boxed`).

    public var analysis: PhotoAnalysis? {
        @inlinable get { boxedAnalysis.value }
        @inlinable set { boxedAnalysis = Boxed(newValue) }
    }

    public var decision: CullDecision? {
        @inlinable get { boxedDecision.value }
        @inlinable set { boxedDecision = Boxed(newValue) }
    }

    public var plan: EditPlan? {
        @inlinable get { boxedPlan.value }
        @inlinable set { boxedPlan = Boxed(newValue) }
    }

    /// O que o app gravou no XMP (para reconhecer depois o que você mudou no Lightroom).
    public var written: WrittenSidecar? {
        @inlinable get { boxedWritten.value }
        @inlinable set { boxedWritten = Boxed(newValue) }
    }

    /// O mesmo, para a cópia com a versão alternativa.
    public var alternativeWritten: WrittenSidecar? {
        @inlinable get { boxedAlternativeWritten.value }
        @inlinable set { boxedAlternativeWritten = Boxed(newValue) }
    }

    /// Falta analisar (nunca analisada, ou marcada para analisar de novo).
    public var isWaitingForAnalysis: Bool { (analysis == nil && error == nil) || needsAnalysis == true }

    /// Já foi escolhida: pelo app ou por você.
    public var isDecided: Bool { analysis != nil && (decision != nil || override != nil) }

    /// Revisada por você uma a uma (ensina a seleção).
    public var isReviewedByHand: Bool { override != nil && reviewedInBulk != true }

    /// Aplica um plano novo respeitando a versão que você escolheu antes.
    public mutating func setPlan(_ newPlan: EditPlan?) {
        let version = preferredVersion
        plan = newPlan
        plan?.useVersion(version)
    }

    /// Troca para uma versão alternativa e lembra a escolha.
    @discardableResult
    public mutating func useAlternative(_ id: String) -> Bool {
        guard var plan, let alternative = plan.alternatives?.first(where: { $0.id == id }) else { return false }
        plan.useAlternative(id)
        self.plan = plan
        preferredVersion = alternative.reason == .original ? nil : alternative.reason
        return true
    }

    public var verdict: Verdict { chosenSide ?? decision?.verdict ?? .keep }

    /// O lado que você escolheu. Marcar um destaque é manter a foto: um ajuste
    /// da seleção não a tira mais do evento.
    private var chosenSide: Verdict? { override ?? (highlight == true ? .keep : nil) }

    /// Entre as melhores do evento: pela sua escolha, senão pela do app.
    public var isHighlight: Bool { verdict == .keep && (highlight ?? decision?.isHighlight ?? false) }

    /// Quando a foto foi tirada, já com o relógio da câmera acertado.
    public var takenAt: Date? {
        guard let date = analysis?.captureDate else { return nil }
        return clockOffset == 0 ? date : date.addingTimeInterval(clockOffset)
    }

    /// A análise, com a hora já acertada pelo relógio da câmera.
    public var timedAnalysis: PhotoAnalysis? {
        guard clockOffset != 0, var analysis else { return analysis }
        analysis.captureDate = takenAt
        return analysis
    }

    /// A decisão automática passa a ser a de `photo`.
    /// - Parameter keepsSide: a foto continua mantida (ou rejeitada) como está.
    mutating func takeDecision(from photo: SessionPhoto, keepingSide keepsSide: Bool) {
        if keepsSide, let old = decision, let new = photo.decision {
            decision = new.onTheSide(of: old)
        } else {
            decision = photo.decision
        }
    }

    /// O que o app sabe sobre o XMP da foto.
    public var sidecarReference: SidecarWriter.Reference {
        SidecarWriter.Reference(written: written, legacyHash: writtenSidecarHash, legacySettings: plan?.settings ?? .empty)
    }

    /// O XMP foi gravado por uma versão antiga do app com a correção da lente
    /// em que o preset foi feito (hoje o Lightroom escolhe pela lente da foto).
    public var usesPresetLens: Bool {
        guard let plan, plan.settings.hasLensSpecificProfile else { return false }
        if let written { return written.develop["LensProfileSetup"] == nil }
        return writtenSidecarHash != nil
    }

    /// Guarda o que foi gravado no XMP da foto.
    public mutating func recordWritten(_ record: WrittenSidecar) {
        written = record
        writtenSidecarHash = record.hash
    }

    /// Decisão efetiva, já considerando a escolha manual.
    public var effectiveDecision: CullDecision? {
        guard var decision else {
            guard let override else { return nil }
            return CullDecision(verdict: override, isHighlight: isHighlight)
        }
        decision.isHighlight = isHighlight
        if let side = chosenSide {
            decision.verdict = side
            if side == .keep {
                decision.flags += decision.rejectReasons
                decision.rejectReasons = []
            }
        }
        return decision
    }
}

extension SessionPhoto: Codable {
    enum CodingKeys: String, CodingKey {
        case id, analysis, decision, plan, override, writtenSidecarHash, error, preferredVersion, alternativeFile
        case alternativeSidecarHash, written, alternativeWritten, needsAnalysis, reviewedInBulk, highlight, clockOffset
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // Só o nome é indispensável: uma parte com defeito é refeita depois.
        self.init(
            id: try c.decode(String.self, forKey: .id),
            analysis: c.optional(.analysis),
            decision: c.optional(.decision),
            plan: c.optional(.plan),
            override: c.optional(.override),
            writtenSidecarHash: c.optional(.writtenSidecarHash),
            error: c.optional(.error),
            preferredVersion: c.optional(.preferredVersion),
            alternativeFile: c.optional(.alternativeFile),
            alternativeSidecarHash: c.optional(.alternativeSidecarHash)
        )
        written = c.optional(.written)
        alternativeWritten = c.optional(.alternativeWritten)
        needsAnalysis = c.optional(.needsAnalysis)
        reviewedInBulk = c.optional(.reviewedInBulk)
        highlight = c.optional(.highlight)
        clockOffset = c.value(.clockOffset, or: 0)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(analysis, forKey: .analysis)
        try c.encodeIfPresent(decision, forKey: .decision)
        try c.encodeIfPresent(plan, forKey: .plan)
        try c.encodeIfPresent(override, forKey: .override)
        try c.encodeIfPresent(writtenSidecarHash, forKey: .writtenSidecarHash)
        try c.encodeIfPresent(error, forKey: .error)
        try c.encodeIfPresent(preferredVersion, forKey: .preferredVersion)
        try c.encodeIfPresent(alternativeFile, forKey: .alternativeFile)
        try c.encodeIfPresent(alternativeSidecarHash, forKey: .alternativeSidecarHash)
        try c.encodeIfPresent(written, forKey: .written)
        try c.encodeIfPresent(alternativeWritten, forKey: .alternativeWritten)
        try c.encodeIfPresent(needsAnalysis, forKey: .needsAnalysis)
        try c.encodeIfPresent(reviewedInBulk, forKey: .reviewedInBulk)
        try c.encode(highlight, forKey: .highlight)
        try c.encode(clockOffset, forKey: .clockOffset)
    }
}
