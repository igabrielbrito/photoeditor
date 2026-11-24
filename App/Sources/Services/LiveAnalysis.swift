import Foundation
import PhotoEditorCore

/// O que a importação está fazendo agora, foto a foto (para a tela de análise).
enum PipelineEvent: Sendable {
    case copying(fileName: String, bytesPerSecond: Double?)
    case analysisStarted(total: Int, exampleCount: Int, method: PredictionMethod?, presetName: String?)
    case analyzed(PhotoActivity)
    /// Segunda passada nas rajadas.
    case refining(total: Int)
    case decided(DecisionSummary)
    case writing
}

struct PhotoActivity: Sendable {
    var id: String
    var thumbnail: URL
    var faces: Int
    var iso: Double?
    var likelyBlurry: Bool
    var overexposed: Bool
    var presetName: String?
    var reference: String?
    var exposure: Double?
    var denoise: Bool
    var scene: SceneCategory? = nil
    /// Equipamento reconhecido (chave do núcleo), quando é bastidores.
    var equipment: String? = nil
    var monochrome = false
    var suggestion = false
    var smiling = false
    var handsRaised = false
    /// Exposição medida no rosto/assunto.
    var subjectExposure = false
    var protectedBlacks = false
}

struct DecisionSummary: Sendable, Equatable {
    var kept: Int
    var rejected: Int
    var reasons: [CullReason: Int]
    var sequences: Int
    var presetUsage: [String: Int]
    var denoiseSuggested: Int
    var monochrome = 0
    var suggestions = 0
    var needsReview = 0
}

/// Uma linha de status ("IMG_4231 → Palco Quente · parecida com IMG_0102").
struct ActivityLine: Identifiable, Equatable {
    enum Tone: Equatable { case neutral, positive, attention }

    let id = UUID()
    var symbol: String
    var text: String
    var tone: Tone = .neutral
}

struct RecentPhoto: Identifiable, Equatable {
    var id: String
    var thumbnail: URL
    var flagged: Bool
}

/// Estado ao vivo de uma importação, alimentado pelos eventos do pipeline.
struct LiveAnalysis: Equatable {
    var line: ActivityLine?
    var lineUpdatedAt = Date.distantPast
    var recent: [RecentPhoto] = []
    var analyzed = 0
    var faces = 0
    var likelyBlurry = 0
    var denoise = 0
    var monochrome = 0
    var suggestions = 0
    var smiles = 0
    var presetCounts: [String: Int] = [:]
    var exampleCount = 0
    var method: PredictionMethod?
    var copySpeed: Double?
    /// Aumenta a cada acontecimento que merece uma "ondulação" no brilho.
    var pulses = 0
    /// Fotos por segundo (suavizado) — controla a velocidade da animação.
    var rate: Double = 0
    var lastAnalyzedAt: Date?
    var summary: DecisionSummary?

    static let recentLimit = 40
    static let minimumLineInterval: TimeInterval = 0.55

    mutating func apply(_ event: PipelineEvent, now: Date = Date()) {
        switch event {
        case let .copying(fileName, speed):
            copySpeed = speed ?? copySpeed
            let speedText = copySpeed.map { " · \(Format.speed($0))" } ?? ""
            show(ActivityLine(symbol: "sdcard", text: "Copiando \(fileName)\(speedText)"), now: now)

        case let .analysisStarted(total, examples, method, presetName):
            exampleCount = examples
            self.method = method
            if examples > 0 {
                show(ActivityLine(symbol: "sparkles", text: "Comparando \(Format.photos(total)) com \(Format.photos(examples)) que você já editou"), now: now, force: true)
            } else if let presetName {
                show(ActivityLine(symbol: "camera.filters", text: "Preparando \(Format.photos(total)) com o preset \(presetName)"), now: now, force: true)
            } else {
                show(ActivityLine(symbol: "sparkle.magnifyingglass", text: "Analisando \(Format.photos(total))"), now: now, force: true)
            }

        case let .analyzed(activity):
            analyzed += 1
            faces += activity.faces
            if activity.likelyBlurry { likelyBlurry += 1 }
            if activity.denoise { denoise += 1 }
            if activity.monochrome { monochrome += 1 }
            if activity.suggestion { suggestions += 1 }
            if activity.smiling { smiles += 1 }
            if let presetName = activity.presetName { presetCounts[presetName, default: 0] += 1 }
            recent.append(RecentPhoto(id: activity.id, thumbnail: activity.thumbnail, flagged: activity.likelyBlurry || activity.overexposed))
            if recent.count > Self.recentLimit { recent.removeFirst(recent.count - Self.recentLimit) }
            if let last = lastAnalyzedAt {
                let instant = 1 / max(now.timeIntervalSince(last), 0.02)
                rate = rate == 0 ? min(instant, 30) : rate * 0.85 + min(instant, 30) * 0.15
            }
            lastAnalyzedAt = now
            let notable = activity.likelyBlurry || activity.overexposed || activity.monochrome || activity.suggestion
            if notable { pulses += 1 }
            show(line(for: activity), now: now, force: notable)

        case let .refining(total):
            pulses += 1
            show(ActivityLine(symbol: "scope", text: "Conferindo o foco de \(Format.photos(total)) de rajadas em resolução máxima", tone: .positive), now: now, force: true)

        case let .decided(summary):
            self.summary = summary
            pulses += 1
            var parts: [String] = []
            if summary.sequences > 0 { parts.append("\(summary.sequences) sequências") }
            if summary.rejected > 0 { parts.append("\(summary.rejected) para rejeitar") }
            if summary.monochrome > 0 { parts.append("\(summary.monochrome) em P&B") }
            if summary.suggestions > 0 { parts.append("\(summary.suggestions) com sugestão") }
            let text = parts.isEmpty ? "Escolhendo a melhor de cada sequência" : "Encontrou " + parts.joined(separator: " · ")
            show(ActivityLine(symbol: "square.stack.3d.up", text: text, tone: .positive), now: now, force: true)

        case .writing:
            show(ActivityLine(symbol: "square.and.pencil", text: "Gravando preset, ajustes e marcações para o Lightroom"), now: now, force: true)
        }
    }

    private mutating func show(_ newLine: ActivityLine, now: Date, force: Bool = false) {
        guard force || now.timeIntervalSince(lineUpdatedAt) >= Self.minimumLineInterval else { return }
        line = newLine
        lineUpdatedAt = now
    }

    private func line(for activity: PhotoActivity) -> ActivityLine {
        if activity.likelyBlurry {
            return ActivityLine(symbol: "camera.metering.unknown", text: "\(activity.id) parece tremida", tone: .attention)
        }
        if activity.overexposed {
            return ActivityLine(symbol: "sun.max", text: "\(activity.id) está estourada", tone: .attention)
        }
        if activity.scene == .backstage {
            let equipment = activity.equipment.map { " (\(SceneClassifier.equipmentName($0)))" } ?? ""
            let action = activity.monochrome ? "preto e branco" : (activity.suggestion ? "sugestão de P&B" : "colorida")
            return ActivityLine(symbol: SceneCategory.backstage.symbol, text: "\(activity.id) → bastidores\(equipment) · \(action)", tone: .positive)
        }
        var parts: [String] = []
        if let presetName = activity.presetName { parts.append(activity.monochrome ? "\(presetName) (P&B)" : presetName) }
        if let reference = activity.reference { parts.append("parecida com \(reference)") }
        if activity.subjectExposure, let exposure = activity.exposure {
            parts.append("exposição pelo rosto \(Format.exposure(exposure))")
        }
        if activity.protectedBlacks { parts.append("pretos protegidos") }
        if activity.suggestion, !activity.monochrome { parts.append("vale testar outra versão") }
        if activity.smiling { parts.append("sorriso") }
        if activity.handsRaised { parts.append("mãos levantadas") }
        if activity.denoise { parts.append("Denoise sugerido") }
        if parts.isEmpty, let exposure = activity.exposure, abs(exposure) >= 0.05 {
            parts.append("exposição \(Format.exposure(exposure))")
        }
        if parts.isEmpty, activity.faces > 0 {
            parts.append(activity.faces == 1 ? "1 rosto" : "\(activity.faces) rostos")
        }
        let detail = parts.isEmpty ? "analisada" : parts.prefix(3).joined(separator: " · ")
        return ActivityLine(symbol: "sparkle", text: "\(activity.id) → \(detail)")
    }

    /// Presets mais usados até agora, com a fração de cada um.
    var presetShares: [(name: String, share: Double)] {
        let total = Double(presetCounts.values.reduce(0, +))
        guard total > 0 else { return [] }
        return presetCounts
            .sorted { $0.value > $1.value }
            .prefix(4)
            .map { (name: $0.key, share: Double($0.value) / total) }
    }

    static func == (lhs: LiveAnalysis, rhs: LiveAnalysis) -> Bool {
        lhs.line == rhs.line && lhs.analyzed == rhs.analyzed && lhs.recent == rhs.recent && lhs.pulses == rhs.pulses
            && lhs.summary == rhs.summary && lhs.copySpeed == rhs.copySpeed
    }
}
