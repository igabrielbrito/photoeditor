import Foundation

/// Um jeito de editar dentro do perfil ("Meu estilo", o seu nome, "Voluntários").
///
/// Cada estilo imita só as edições das fotos dele (preset, cor, contraste,
/// efeitos). A luz (balanço de branco) é aprendida com todas as fotos do
/// perfil, porque a luz do evento é a mesma para todo mundo.
public struct PhotoStyle: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var name: String

    public init(id: UUID = UUID(), name: String) {
        self.id = id
        self.name = name
    }
}

/// Quem fotografou: número de série do corpo, dono gravado na câmera e modelo.
public struct CameraIdentity: Equatable, Hashable, Codable, Sendable {
    public var model: String?
    public var serial: String?
    public var owner: String?

    public init(model: String?, serial: String? = nil, owner: String? = nil) {
        self.model = model?.trimmingCharacters(in: .whitespaces).nilIfEmpty
        self.serial = serial?.trimmingCharacters(in: .whitespaces).nilIfEmpty
        self.owner = owner?.trimmingCharacters(in: .whitespaces).nilIfEmpty
    }

    /// Chaves em ordem de precisão: série, dono, modelo.
    public var keys: [String] {
        var keys: [String] = []
        if let serial { keys.append("serial:\(serial)") }
        if let owner { keys.append("owner:\(owner)") }
        if let model { keys.append("model:\(model)") }
        return keys
    }

    /// Chave mais precisa (a usada ao ligar a câmera a um estilo).
    public var primaryKey: String? { keys.first }
    public var isKnown: Bool { !keys.isEmpty }
}

/// Os estilos do perfil e qual câmera segue cada um.
public struct StyleBook: Codable, Equatable, Sendable {
    public var styles: [PhotoStyle]
    /// Chave da câmera (`serial:`, `owner:` ou `model:`) → estilo.
    public var assignments: [String: UUID]

    public init(styles: [PhotoStyle] = [], assignments: [String: UUID] = [:]) {
        self.styles = styles
        self.assignments = assignments
    }

    /// Com um estilo só (ou nenhum), não há o que separar.
    public var isActive: Bool { styles.count > 1 }

    public var defaultStyle: PhotoStyle? { styles.first }

    public func style(_ id: UUID?) -> PhotoStyle? {
        guard let id else { return nil }
        return styles.first(where: { $0.id == id })
    }

    /// Estilo de uma câmera: pela série, senão pelo dono, senão pelo modelo;
    /// sem ligação, o primeiro estilo.
    public func styleID(for camera: CameraIdentity) -> UUID? {
        guard isActive else { return defaultStyle?.id }
        for key in camera.keys {
            if let id = assignments[key], style(id) != nil { return id }
        }
        return defaultStyle?.id
    }

    /// A câmera já foi ligada a um estilo (por alguma das chaves).
    public func isAssigned(_ camera: CameraIdentity) -> Bool {
        camera.keys.contains { key in assignments[key].map { style($0) != nil } ?? false }
    }
}

/// Quanto as edições recentes pesam mais que as antigas.
public enum RecencyPreference: String, Codable, CaseIterable, Sendable {
    case off
    case light
    case medium
    case strong

    /// Idade (em dias) em que uma edição passa a valer metade.
    public var halfLifeDays: Double? {
        switch self {
        case .off: return nil
        case .light: return 365
        case .medium: return 182
        case .strong: return 91
        }
    }
}

/// O que a pré-edição precisa saber além da foto: estilos, preferência pelo
/// recente e o evento em que a foto está.
public struct PlanningContext: Sendable {
    public var styleBook: StyleBook
    /// Estilo escolhido na importação (vale para todas as fotos dela).
    public var styleOverride: UUID?
    /// Evento da foto (as suas correções neste evento valem mais).
    public var eventID: UUID?
    public var recency: RecencyPreference
    public var now: Date
    /// Quanto do estilo do perfil vai para as fotos do evento.
    public var intensity: StyleIntensity
    /// false: nenhuma foto do evento vai para preto e branco (nem como sugestão).
    public var allowMonochrome: Bool

    public init(styleBook: StyleBook = StyleBook(), styleOverride: UUID? = nil, eventID: UUID? = nil, recency: RecencyPreference = .medium, now: Date = Date(), intensity: StyleIntensity = .full, allowMonochrome: Bool = true) {
        self.styleBook = styleBook
        self.styleOverride = styleOverride
        self.eventID = eventID
        self.recency = recency
        self.now = now
        self.intensity = intensity
        self.allowMonochrome = allowMonochrome
    }

    public static let neutral = PlanningContext(recency: .off)

    public func styleID(of photo: PhotoAnalysis) -> UUID? {
        if let styleOverride, styleBook.style(styleOverride) != nil { return styleOverride }
        return styleBook.styleID(for: photo.camera)
    }

    public func styleID(of example: ExampleRecord) -> UUID? {
        styleBook.styleID(for: example.camera)
    }
}

/// Pesos de cada exemplo, além da semelhança com a foto.
public enum ExampleWeighting {
    /// Nenhuma edição deixa de contar: a mais antiga ainda vale isto.
    public static let recencyFloor = 0.15
    /// Exemplo de outro estilo: vale pouco no estilo (preset, cor)...
    public static let otherStyleForLook = 0.12
    /// ...e quase normal na luz (balanço de branco).
    public static let otherStyleForLight = 0.7
    /// Correções suas no mesmo evento.
    public static let sameEventBoost = 3.0
    /// Edição de um evento com outra intensidade (natural × carregado): vale
    /// menos no visual, para um jeito não confundir o outro.
    public static let otherIntensity = 0.5

    public static func recency(_ example: ExampleRecord, context: PlanningContext) -> Double {
        guard let halfLife = context.recency.halfLifeDays else { return 1 }
        let age = context.now.timeIntervalSince(example.editDate) / 86_400
        guard age > 0 else { return 1 }
        return max(recencyFloor, pow(0.5, age / halfLife))
    }

    /// Quão típico é cada exemplo entre os que usaram o mesmo preset (0,25–1).
    /// Edições muito diferentes das outras (uma foto criativa, um teste) pesam menos.
    public static func typicality(_ examples: [ExampleRecord]) -> [String: Double] {
        let keys = ["Exposure2012", "Contrast2012", "Highlights2012", "Shadows2012", "Whites2012", "Blacks2012", "Clarity2012", "Vibrance", "Saturation", "Dehaze"]
        var result: [String: Double] = [:]
        let groups = Dictionary(grouping: examples, by: { "\($0.presetID ?? "-")|\($0.isMonochrome)" })
        for group in groups.values {
            guard group.count >= 6 else {
                for example in group { result[example.id] = 1 }
                continue
            }
            var stats: [String: (median: Double, spread: Double)] = [:]
            for key in keys {
                let values = group.compactMap { $0.settings.double(key) }
                guard values.count >= 6 else { continue }
                let scale = key.hasPrefix("Exposure") ? 0.15 : 6
                stats[key] = (Stats.median(values), max(Stats.robustSpread(values), scale))
            }
            let shifts = group.compactMap(\.miredShift)
            let shiftStats = shifts.count >= 6 ? (Stats.median(shifts), max(Stats.robustSpread(shifts), 8)) : nil
            for example in group {
                var zs: [Double] = []
                for (key, stat) in stats {
                    if let value = example.settings.double(key) { zs.append(abs(value - stat.median) / stat.spread) }
                }
                if let shiftStats, let shift = example.miredShift { zs.append(abs(shift - shiftStats.0) / shiftStats.1) }
                guard !zs.isEmpty else {
                    result[example.id] = 1
                    continue
                }
                // Média dos 3 desvios maiores: um ajuste fora do comum já conta.
                let top = zs.sorted(by: >).prefix(3)
                let z = top.reduce(0, +) / Double(top.count)
                result[example.id] = z <= 2 ? 1 : max(0.25, 1 / (1 + 0.6 * (z - 2) * (z - 2)))
            }
        }
        return result
    }
}

public extension PhotoAnalysis {
    var camera: CameraIdentity { CameraIdentity(model: cameraModel, serial: cameraSerial, owner: cameraOwner) }
}

public extension ExampleRecord {
    var camera: CameraIdentity { CameraIdentity(model: cameraModel, serial: cameraSerial, owner: cameraOwner) }

    /// Quando você editou (ou, sem essa informação, quando fotografou ou adicionou).
    var editDate: Date { editedAt ?? capturedAt ?? addedAt }

    /// Quanto você esquentou/esfriou em relação à câmera, em mired.
    var miredShift: Double? {
        guard let final = settings.double("Temperature"), let asShot = asShotTemperature, final > 0, asShot > 0 else { return nil }
        return Stats.mired(final) - Stats.mired(asShot)
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

/// Compara dois presets pelos ajustes (para saber se trocar um pelo outro importa).
public enum PresetSimilarity {
    static let keys: [(String, Double)] = [
        ("Exposure2012", 0.3), ("Contrast2012", 10), ("Highlights2012", 12), ("Shadows2012", 12),
        ("Whites2012", 10), ("Blacks2012", 10), ("Clarity2012", 8), ("Texture", 8), ("Dehaze", 6),
        ("Vibrance", 8), ("Saturation", 8), ("ParametricShadows", 10), ("ParametricDarks", 10),
        ("ParametricLights", 10), ("ParametricHighlights", 10), ("SplitToningShadowSaturation", 10),
        ("SplitToningHighlightSaturation", 10), ("ColorGradeGlobalSat", 10)
    ]

    /// Diferença média, em "passos perceptíveis" (0 = iguais).
    public static func distance(_ a: LightroomPreset, _ b: LightroomPreset) -> Double {
        var total = 0.0, count = 0.0
        for (key, scale) in keys {
            let x = a.settings.double(key), y = b.settings.double(key)
            guard x != nil || y != nil else { continue }
            total += min(3, abs((x ?? 0) - (y ?? 0)) / scale)
            count += 1
        }
        let look = a.settings.element("Look")?.attributes.first(where: { $0.name.hasSuffix("Name") })?.value
        let otherLook = b.settings.element("Look")?.attributes.first(where: { $0.name.hasSuffix("Name") })?.value
        let lookPenalty = look == otherLook ? 0.0 : 1.0
        return (count > 0 ? total / count : 0) + lookPenalty
    }

    public static func nearlyEqual(_ a: LightroomPreset?, _ b: LightroomPreset?) -> Bool {
        guard let a, let b else { return false }
        guard Monochrome.isMonochrome(a) == Monochrome.isMonochrome(b) else { return false }
        return distance(a, b) < 0.5
    }
}
