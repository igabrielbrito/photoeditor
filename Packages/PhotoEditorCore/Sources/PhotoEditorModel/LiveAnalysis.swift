import Foundation
import PhotoEditorCore

/// Uma linha de status ("IMG_4231 → Palco Quente · parecida com IMG_0102").
public struct ActivityLine: Identifiable, Equatable, Sendable {
    public enum Tone: Equatable, Sendable { case neutral, positive, attention }

    public let id = UUID()
    public var symbol: String
    public var text: String
    public var tone: Tone

    public init(symbol: String, text: String, tone: Tone = .neutral) {
        self.symbol = symbol
        self.text = text
        self.tone = tone
    }
}

public struct RecentPhoto: Identifiable, Equatable, Sendable {
    public var id: String
    public var thumbnail: URL
    public var flagged: Bool

    public init(id: String, thumbnail: URL, flagged: Bool) {
        self.id = id
        self.thumbnail = thumbnail
        self.flagged = flagged
    }
}

/// Estado ao vivo de uma importação, alimentado pelos eventos do pipeline.
public struct LiveAnalysis: Equatable, Sendable {
    public var line: ActivityLine?
    public var lineUpdatedAt = Date.distantPast
    public var recent: [RecentPhoto] = []
    public var analyzed = 0
    public var faces = 0
    public var likelyBlurry = 0
    public var denoise = 0
    public var monochrome = 0
    public var suggestions = 0
    public var smiles = 0
    public var presetCounts: [String: Int] = [:]
    public var exampleCount = 0
    public var method: PredictionMethod?
    public var copySpeed: Double?
    /// Aumenta a cada acontecimento que merece uma "ondulação" no brilho.
    public var pulses = 0
    /// Fotos por segundo (suavizado) — controla a velocidade da animação.
    public var rate: Double = 0
    public var lastAnalyzedAt: Date?
    public var summary: DecisionSummary?
    /// Quantas fotos esta análise tem.
    public var total = 0
    /// Editando as que você escolheu (a análise já tinha sido feita).
    public var isEditing = false

    public static let recentLimit = 40
    /// Cada linha fica na tela o bastante para dar para ler: as fotos passam
    /// mais rápido que isso.
    public static let lineInterval: TimeInterval = 1.6
    /// Um problema numa foto pode entrar um pouco antes.
    public static let warningInterval: TimeInterval = 0.9

    public init() {}

    public mutating func apply(_ event: PipelineEvent, now: Date = Date()) {
        switch event {
        case let .copying(fileName, speed):
            copySpeed = speed ?? copySpeed
            show(ActivityLine(symbol: "sdcard", text: tr("Copiando \(fileName)")), now: now)

        case let .editingStarted(total, examples, method, presetName):
            let pulses = pulses
            self = LiveAnalysis()
            self.pulses = pulses + 1
            isEditing = true
            exampleCount = examples
            self.method = method
            self.total = total
            let text = examples > 0
                ? tr("Comparando \(Format.photos(total)) com \(Format.photos(examples)) que você já editou")
                : presetName.map { tr("Preparando \(Format.photos(total)) com o preset \($0)") } ?? tr("Editando \(Format.photos(total))")
            show(ActivityLine(symbol: "wand.and.stars", text: text), now: now, force: true)

        case let .analysisStarted(total, examples, method, presetName):
            exampleCount = examples
            self.method = method
            self.total = total
            if examples > 0 {
                show(ActivityLine(symbol: "sparkles", text: tr("Comparando \(Format.photos(total)) com \(Format.photos(examples)) que você já editou")), now: now, force: true)
            } else if let presetName {
                show(ActivityLine(symbol: "camera.filters", text: tr("Preparando \(Format.photos(total)) com o preset \(presetName)")), now: now, force: true)
            } else {
                show(ActivityLine(symbol: "sparkle.magnifyingglass", text: tr("Analisando \(Format.photos(total))")), now: now, force: true)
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
            show(line(for: activity), now: now, after: notable ? Self.warningInterval : Self.lineInterval)

        case let .refining(total):
            pulses += 1
            show(ActivityLine(symbol: "scope", text: tr("Conferindo o foco de \(Format.photos(total)) de rajadas em resolução máxima"), tone: .positive), now: now, force: true)

        case let .decided(summary):
            self.summary = summary
            pulses += 1
            var parts: [String] = []
            if summary.sequences > 0 { parts.append(summary.sequences == 1 ? tr("1 sequência") : tr("\(Format.number(summary.sequences)) sequências")) }
            if summary.rejected > 0 { parts.append(tr("\(Format.number(summary.rejected)) para rejeitar")) }
            if summary.monochrome > 0 { parts.append(tr("\(Format.number(summary.monochrome)) em P&B")) }
            if summary.suggestions > 0 { parts.append(tr("\(Format.number(summary.suggestions)) com outra versão")) }
            let text = parts.isEmpty ? tr("Escolhendo a melhor de cada sequência") : tr("Encontrou \(parts.joined(separator: " · "))")
            show(ActivityLine(symbol: "square.stack.3d.up", text: text, tone: .positive), now: now, force: true)

        case .writing:
            show(ActivityLine(symbol: "square.and.pencil", text: tr("Gravando os ajustes e as estrelas para o Lightroom")), now: now, force: true)
        }
    }

    private mutating func show(_ newLine: ActivityLine, now: Date, after interval: TimeInterval = Self.lineInterval, force: Bool = false) {
        guard force || now.timeIntervalSince(lineUpdatedAt) >= interval else { return }
        line = newLine
        lineUpdatedAt = now
    }

    private func line(for activity: PhotoActivity) -> ActivityLine {
        if activity.likelyBlurry {
            return ActivityLine(symbol: "camera.metering.unknown", text: tr("\(activity.id) parece tremida"), tone: .attention)
        }
        if activity.overexposed {
            return ActivityLine(symbol: "sun.max", text: tr("\(activity.id) está estourada"), tone: .attention)
        }
        if activity.scene == .backstage {
            let equipment = activity.equipment.map { " (\(SceneClassifier.equipmentName($0)))" } ?? ""
            let action = activity.monochrome ? tr("preto e branco") : (activity.suggestion ? tr("sugestão de P&B") : tr("colorida"))
            return ActivityLine(symbol: SceneCategory.backstage.symbol, text: tr("\(activity.id) → bastidores\(equipment) · \(action)"), tone: .positive)
        }
        var parts: [String] = []
        if let presetName = activity.presetName { parts.append(activity.monochrome ? "\(presetName) (P&B)" : presetName) }
        if let reference = activity.reference { parts.append(tr("parecida com \(reference)")) }
        if activity.subjectExposure, let exposure = activity.exposure {
            parts.append(tr("exposição pelo rosto \(Format.exposure(exposure))"))
        }
        if activity.protectedBlacks { parts.append(tr("pretos protegidos")) }
        if activity.suggestion, !activity.monochrome { parts.append(tr("vale testar outra versão")) }
        if activity.smiling { parts.append(tr("sorriso")) }
        if activity.handsRaised { parts.append(tr("mãos levantadas")) }
        if activity.denoise { parts.append(tr("Denoise sugerido")) }
        if parts.isEmpty, let exposure = activity.exposure, abs(exposure) >= 0.05 {
            parts.append(tr("exposição \(Format.exposure(exposure))"))
        }
        if parts.isEmpty, activity.faces > 0 {
            parts.append(activity.faces == 1 ? tr("1 rosto") : tr("\(activity.faces) rostos"))
        }
        let detail = parts.isEmpty ? tr("analisada") : parts.prefix(2).joined(separator: " · ")
        return ActivityLine(symbol: "sparkle", text: "\(activity.id) → \(detail)")
    }

    /// O número grande da tela e o que ele conta. Nas etapas curtas do fim
    /// (rajadas, seleção, gravação) ele fica no total de fotos analisadas: quem
    /// mostra o avanço é a barra.
    public func counter(_ progress: JobProgress) -> (number: Int, caption: String)? {
        switch progress.phase {
        case .scanning, .done, .failed: return nil
        case .copying: return (progress.completed, progress.total == 1 ? tr("de 1 foto copiada") : tr("de \(Format.photos(progress.total)) copiadas"))
        case .editing: return (progress.completed, progress.total == 1 ? tr("de 1 foto editada") : tr("de \(Format.photos(progress.total)) editadas"))
        case .analyzing: return (progress.completed, progress.total == 1 ? tr("de 1 foto analisada") : tr("de \(Format.photos(progress.total)) analisadas"))
        case .refining, .deciding, .writing:
            if isEditing { return (total, total == 1 ? tr("foto editada") : tr("fotos editadas")) }
            let number = max(total, analyzed, progress.phase == .writing ? progress.total : 0)
            return (number, number == 1 ? tr("foto analisada") : tr("fotos analisadas"))
        }
    }

    /// Presets mais usados até agora, com a fração de cada um.
    public var presetShares: [(name: String, share: Double)] {
        let total = Double(presetCounts.values.reduce(0, +))
        guard total > 0 else { return [] }
        return presetCounts
            .sorted { $0.value > $1.value }
            .prefix(4)
            .map { (name: $0.key, share: Double($0.value) / total) }
    }

    public static func == (lhs: LiveAnalysis, rhs: LiveAnalysis) -> Bool {
        lhs.line == rhs.line && lhs.analyzed == rhs.analyzed && lhs.recent == rhs.recent && lhs.pulses == rhs.pulses
            && lhs.summary == rhs.summary && lhs.copySpeed == rhs.copySpeed && lhs.total == rhs.total
    }
}
