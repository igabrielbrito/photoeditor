import Foundation

/// Em que pé está o trabalho de um evento.
public struct JobProgress: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        case scanning
        case copying
        case analyzing
        /// Segunda passada: foco das rajadas em resolução máxima.
        case refining
        case deciding
        /// Medindo a luz e editando as escolhidas.
        case editing
        case writing
        case done
        case failed(String)
    }

    public var phase: Phase
    public var completed: Int
    public var total: Int
    public var bytesDone: Int64
    public var bytesTotal: Int64
    public var phaseStartedAt: Date

    public init(phase: Phase, completed: Int = 0, total: Int = 0, bytesDone: Int64 = 0, bytesTotal: Int64 = 0, phaseStartedAt: Date = Date()) {
        self.phase = phase
        self.completed = completed
        self.total = total
        self.bytesDone = bytesDone
        self.bytesTotal = bytesTotal
        self.phaseStartedAt = phaseStartedAt
    }

    /// Quanto da etapa atual já foi (0 a 1).
    public var fraction: Double {
        if phase == .copying, bytesTotal > 0 { return min(1, Double(bytesDone) / Double(bytesTotal)) }
        guard total > 0 else { return 0 }
        return min(1, Double(completed) / Double(total))
    }

    /// Quanto da barra está cheio. A cópia tem a barra dela; da análise em
    /// diante é uma barra só, que nunca volta para trás.
    public var barFraction: Double {
        switch phase {
        case .scanning, .failed: return 0
        case .copying: return fraction
        case .analyzing, .editing: return 0.9 * fraction
        case .refining: return 0.9 + 0.06 * fraction
        case .deciding: return 0.96
        case .writing: return 0.96 + 0.04 * fraction
        case .done: return 1
        }
    }

    public var isRunning: Bool {
        switch phase {
        case .scanning, .copying, .analyzing, .refining, .deciding, .editing, .writing: return true
        case .done, .failed: return false
        }
    }

    /// Tempo restante estimado da etapa atual.
    public func remainingSeconds(now: Date = Date()) -> Double? {
        let elapsed = now.timeIntervalSince(phaseStartedAt)
        guard fraction > 0.03, fraction < 1, elapsed > 3 else { return nil }
        return elapsed / fraction - elapsed
    }
}

/// O que está acontecendo agora, foto a foto (para a tela de análise).
public enum PipelineEvent: Sendable {
    case copying(fileName: String, bytesPerSecond: Double?)
    case analysisStarted(total: Int, exampleCount: Int, method: PredictionMethod?, presetName: String?)
    /// Começou a editar as que você escolheu.
    case editingStarted(total: Int, exampleCount: Int, method: PredictionMethod?, presetName: String?)
    case analyzed(PhotoActivity)
    /// Segunda passada nas rajadas.
    case refining(total: Int)
    case decided(DecisionSummary)
    case writing
}

/// Uma foto que acabou de ser analisada.
public struct PhotoActivity: Sendable {
    public var id: String
    public var thumbnail: URL
    public var faces: Int
    public var iso: Double?
    public var likelyBlurry: Bool
    public var overexposed: Bool
    public var presetName: String?
    public var reference: String?
    public var exposure: Double?
    public var denoise: Bool
    public var scene: SceneCategory?
    /// Equipamento reconhecido (chave do núcleo), quando é bastidores.
    public var equipment: String?
    public var monochrome: Bool
    public var suggestion: Bool
    public var smiling: Bool
    public var handsRaised: Bool
    /// Exposição medida no rosto/assunto.
    public var subjectExposure: Bool
    public var protectedBlacks: Bool

    public init(id: String, thumbnail: URL, faces: Int, iso: Double?, likelyBlurry: Bool, overexposed: Bool, presetName: String?, reference: String?, exposure: Double?, denoise: Bool, scene: SceneCategory? = nil, equipment: String? = nil, monochrome: Bool = false, suggestion: Bool = false, smiling: Bool = false, handsRaised: Bool = false, subjectExposure: Bool = false, protectedBlacks: Bool = false) {
        self.id = id
        self.thumbnail = thumbnail
        self.faces = faces
        self.iso = iso
        self.likelyBlurry = likelyBlurry
        self.overexposed = overexposed
        self.presetName = presetName
        self.reference = reference
        self.exposure = exposure
        self.denoise = denoise
        self.scene = scene
        self.equipment = equipment
        self.monochrome = monochrome
        self.suggestion = suggestion
        self.smiling = smiling
        self.handsRaised = handsRaised
        self.subjectExposure = subjectExposure
        self.protectedBlacks = protectedBlacks
    }
}

/// O resultado da seleção e da pré-edição, em números.
public struct DecisionSummary: Sendable, Equatable {
    public var kept: Int
    public var rejected: Int
    public var reasons: [CullReason: Int]
    public var sequences: Int
    public var presetUsage: [String: Int]
    public var denoiseSuggested: Int
    public var monochrome: Int
    public var suggestions: Int
    public var needsReview: Int
    /// Fotos que não deram para analisar, por motivo.
    public var failures: [String: Int]

    public init(kept: Int, rejected: Int, reasons: [CullReason: Int], sequences: Int, presetUsage: [String: Int], denoiseSuggested: Int, monochrome: Int = 0, suggestions: Int = 0, needsReview: Int = 0, failures: [String: Int] = [:]) {
        self.kept = kept
        self.rejected = rejected
        self.reasons = reasons
        self.sequences = sequences
        self.presetUsage = presetUsage
        self.denoiseSuggested = denoiseSuggested
        self.monochrome = monochrome
        self.suggestions = suggestions
        self.needsReview = needsReview
        self.failures = failures
    }

    public var failed: Int { failures.values.reduce(0, +) }
}
