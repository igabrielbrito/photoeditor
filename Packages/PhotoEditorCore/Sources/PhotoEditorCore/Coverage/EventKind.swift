import Foundation

/// Que tipo de evento é. Diz o que não pode faltar na entrega e o tamanho da
/// prévia; o perfil continua dizendo como as fotos são editadas.
public enum EventKind: String, Codable, CaseIterable, Sendable {
    /// Um culto comum: a entrega é enxuta.
    case service
    /// Conferência, musical, culto de fim de ano: a entrega é maior.
    case special
    case wedding
    case other

    /// As partes em que as fotos são separadas, na ordem em que aparecem.
    public var categories: [PhotoCategory] { needs.map(\.category) }

    /// O que a entrega precisa ter, e pelo menos quantas de cada.
    public var needs: [EventNeed] {
        switch self {
        case .service:
            return [
                EventNeed(.opening, 2), EventNeed(.speaker, 6), EventNeed(.musicians, 4), EventNeed(.worship, 4), EventNeed(.people, 6),
                EventNeed(.volunteers, 2), EventNeed(.stage, 2), EventNeed(.wide, 3), EventNeed(.closeup, 3), EventNeed(.details, 0)
            ]
        case .special:
            return [
                EventNeed(.opening, 4), EventNeed(.speaker, 12), EventNeed(.musicians, 10), EventNeed(.worship, 10), EventNeed(.people, 14),
                EventNeed(.volunteers, 4), EventNeed(.stage, 6), EventNeed(.wide, 8), EventNeed(.closeup, 8), EventNeed(.details, 0)
            ]
        case .wedding:
            return [
                EventNeed(.ceremony, 10), EventNeed(.couple, 12), EventNeed(.group, 6), EventNeed(.party, 10), EventNeed(.people, 12),
                EventNeed(.details, 6), EventNeed(.wide, 5), EventNeed(.closeup, 6)
            ]
        case .other:
            return [EventNeed(.people, 4), EventNeed(.group, 0), EventNeed(.wide, 2), EventNeed(.closeup, 2), EventNeed(.details, 0)]
        }
    }

    /// O tamanho da prévia, enquanto você não escolhe outro.
    public var previewSize: PreviewSize {
        switch self {
        case .service, .other: return .normal
        case .special, .wedding: return .large
        }
    }

    /// O app diz o que pedir ao fotógrafo enquanto o evento ainda acontece. Num
    /// casamento, o cartão só chega ao Mac depois que acabou.
    public var hasBriefing: Bool { self != .wedding }

    /// Todo rosto precisa aparecer na entrega, mesmo que a foto não esteja perfeita.
    public var needsEveryone: Bool { self == .wedding }

    /// O que o app não sabe reconhecer: você confere.
    public var checks: [ManualCheck] { self == .wedding ? [.entrances, .parents] : [] }

    /// O tipo que o nome do evento sugere (nil = não dá para dizer).
    public static func suggested(by name: String) -> EventKind? {
        let words = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
        func has(_ list: [String]) -> Bool { list.contains { words.contains($0) } }
        if has(["casamento", "wedding", "noiv"]) { return .wedding }
        if has(["conferenc", "congresso", "musical", "virada", "fim de ano", "natal", "pascoa", "especial", "conference", "christmas", "easter", "new year"]) { return .special }
        if has(["culto", "service", "celebracao"]) { return .service }
        return nil
    }
}

/// Algo que a entrega precisa ter.
public struct EventNeed: Equatable, Sendable {
    public var category: PhotoCategory
    /// 0 = bom ter, mas não faz falta.
    public var minimum: Int

    public init(_ category: PhotoCategory, _ minimum: Int) {
        self.category = category
        self.minimum = minimum
    }
}

/// O que você confere com os próprios olhos.
public enum ManualCheck: String, CaseIterable, Sendable {
    case entrances, parents
}

/// Quanto das fotos boas entra na prévia.
public enum PreviewSize: String, Codable, CaseIterable, Sendable {
    case compact, normal, large

    public var share: Double {
        switch self {
        case .compact: return 0.2
        case .normal: return 0.4
        case .large: return 0.85
        }
    }
}

/// Uma parte do evento. A mesma foto pode servir para mais de uma.
public enum PhotoCategory: String, Codable, CaseIterable, Sendable {
    /// Os primeiros minutos.
    case opening
    /// Quem está com o microfone.
    case speaker
    case musicians
    /// Mãos levantadas, olhos fechados.
    case worship
    /// Gente fora do palco.
    case people
    /// Quem está trabalhando: câmera, som, projeção.
    case volunteers
    /// O altar (o palco).
    case stage
    case wide
    case closeup
    /// Sem ninguém: decoração, objetos.
    case details
    case ceremony
    case couple
    /// Pessoas posando juntas.
    case group
    case party
}
