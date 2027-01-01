import Foundation

/// Uma escolha sua na revisão que contraria (ou confirma) a pré-seleção.
///
/// Guardada por perfil: é o que o app usa para aprender a selecionar como você.
public struct CullFeedback: Codable, Equatable, Sendable {
    public var sessionID: UUID
    public var photoID: String
    public var camera: String?
    /// O que o app tinha decidido.
    public var automatic: Verdict
    /// O que você escolheu.
    public var chosen: Verdict
    /// Motivos da rejeição automática (vazio quando o app manteve).
    public var reasons: [CullReason]
    /// Foco medido (0–1) e o mínimo exigido naquela foto, sem o que já tinha
    /// sido aprendido nas revisões (para as revisões não se somarem).
    public var focus: Double?
    public var focusThreshold: Double?
    public var date: Date

    public init(sessionID: UUID, photoID: String, camera: String?, automatic: Verdict, chosen: Verdict, reasons: [CullReason], focus: Double?, focusThreshold: Double?, date: Date = Date()) {
        self.sessionID = sessionID
        self.photoID = photoID
        self.camera = camera
        self.automatic = automatic
        self.chosen = chosen
        self.reasons = reasons
        self.focus = focus
        self.focusThreshold = focusThreshold
        self.date = date
    }

    /// Você salvou uma foto que o app tinha rejeitado.
    public var isRescue: Bool { automatic == .reject && chosen == .keep }
    /// Quanto o foco ficou acima (+) ou abaixo (−) do mínimo.
    public var focusMargin: Double? {
        guard let focus, let focusThreshold else { return nil }
        return focus - focusThreshold
    }
}

public extension CullFeedback {
    /// A sua escolha numa foto do evento (nil se a foto não passou pela pré-seleção).
    init?(photo: SessionPhoto, sessionID: UUID, chosen: Verdict, date: Date = Date()) {
        guard let decision = photo.decision else { return nil }
        self.init(
            sessionID: sessionID,
            photoID: photo.id,
            camera: photo.analysis?.cameraModel,
            automatic: decision.qualityVerdict,
            chosen: chosen,
            reasons: decision.qualityReasons,
            focus: decision.focus,
            focusThreshold: decision.baseFocusThreshold,
            date: date
        )
    }
}

/// O que as suas revisões ensinam sobre a pré-seleção.
public enum CullingCalibration {
    public struct Lesson: Equatable, Sendable {
        public enum Kind: Equatable, Sendable {
            /// O limite de foco desta câmera ficou mais tolerante (ou mais exigente).
            case focus(camera: String, offset: Double)
            /// Você costuma salvar as fotos rejeitadas por este motivo.
            case rescuedOften(reason: CullReason, rescued: Int, total: Int)
        }

        public var kind: Kind
    }

    public struct Result: Equatable, Sendable {
        /// Ajuste do limite de foco por câmera (negativo = mais tolerante).
        public var focusOffsets: [String: Double]
        public var lessons: [Lesson]
        /// Revisões consideradas.
        public var reviewed: Int
        public var rescued: Int
    }

    /// Revisões de foco por câmera necessárias para mexer no limite.
    public static let minimumPerCamera = 4
    /// Quanto o limite pode mudar (escala de foco 0–1).
    public static let maxLooser = 0.15
    public static let maxStricter = 0.06

    public static func compute(_ feedback: [CullFeedback]) -> Result {
        // Só a última escolha de cada foto conta.
        var latest: [String: CullFeedback] = [:]
        for item in feedback.sorted(by: { $0.date < $1.date }) {
            latest["\(item.sessionID.uuidString)/\(item.photoID)"] = item
        }
        let items = Array(latest.values)

        var offsets: [String: Double] = [:]
        var lessons: [Lesson] = []
        let focusItems = items.filter { $0.focusMargin != nil }
        let byCamera = Dictionary(grouping: focusItems, by: { $0.camera ?? "" })
        for camera in byCamera.keys.sorted() {
            guard let offset = focusOffset(byCamera[camera] ?? []) else { continue }
            offsets[camera] = offset
            lessons.append(Lesson(kind: .focus(camera: camera, offset: offset)))
        }

        // Motivos que você costuma desfazer (fora o foco, que já é ajustado acima).
        let rejected = items.filter { $0.automatic == .reject }
        for reason in CullReason.allCases where reason != .missedFocus && reason != .learned && reason != .notChosen {
            let withReason = rejected.filter { $0.reasons.contains(reason) }
            let rescued = withReason.filter(\.isRescue).count
            if withReason.count >= 8, Double(rescued) / Double(withReason.count) >= 0.6 {
                lessons.append(Lesson(kind: .rescuedOften(reason: reason, rescued: rescued, total: withReason.count)))
            }
        }

        return Result(focusOffsets: offsets, lessons: lessons, reviewed: items.count, rescued: items.filter(\.isRescue).count)
    }

    /// Escolhe o menor ajuste que acerta o máximo das suas escolhas:
    /// - salvas por você, com foco abaixo do limite → pediriam um limite menor;
    /// - rejeitadas por foco que você confirmou → não podem passar a ser mantidas;
    /// - mantidas pelo app que você rejeitou com o foco logo acima do limite →
    ///   pedem um limite um pouco maior.
    static func focusOffset(_ items: [CullFeedback]) -> Double? {
        let rescued = items.filter { $0.isRescue && $0.reasons.contains(.missedFocus) }.compactMap(\.focusMargin)
        let confirmed = items.filter { $0.automatic == .reject && $0.chosen == .reject && $0.reasons.contains(.missedFocus) }.compactMap(\.focusMargin)
        let dropped = items.filter { $0.automatic == .keep && $0.chosen == .reject }.compactMap(\.focusMargin).filter { $0 >= 0 && $0 < maxStricter }
        guard rescued.count + dropped.count >= minimumPerCamera else { return nil }

        func errors(_ offset: Double) -> Int {
            // Com o ajuste, a foto é rejeitada quando margem < offset.
            rescued.filter { $0 < offset }.count
                + confirmed.filter { $0 >= offset }.count
                + dropped.filter { $0 >= offset }.count
        }
        let baseline = errors(0)
        var best = 0.0
        var bestErrors = baseline
        var candidate = -maxLooser
        while candidate <= maxStricter + 1e-9 {
            let value = (candidate * 100).rounded() / 100
            let e = errors(value)
            // Mais acertos ganham; no empate, o menor ajuste.
            if e < bestErrors || (e == bestErrors && abs(value) < abs(best)) {
                best = value
                bestErrors = e
            }
            candidate += 0.01
        }
        // Só muda quando melhora de verdade (pelo menos 2 escolhas a mais).
        guard baseline - bestErrors >= 2, best != 0 else { return nil }
        return best
    }
}
