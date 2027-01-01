import Foundation
import PhotoEditorCore

// Textos do tipo de evento, das partes dele e do recado para o fotógrafo.

public extension EventKind {
    var label: String {
        switch self {
        case .service: return tr("Culto")
        case .special: return tr("Culto especial ou conferência")
        case .wedding: return tr("Casamento")
        case .other: return tr("Outro")
        }
    }

    var symbol: String {
        switch self {
        case .service: return "music.mic"
        case .special: return "star.circle"
        case .wedding: return "heart.circle"
        case .other: return "calendar"
        }
    }

    /// O que muda com cada tipo.
    var explanation: String {
        switch self {
        case .service: return tr("Uma prévia enxuta, com foto de todos que falaram, músicos, adoração, pessoas e voluntários.")
        case .special: return tr("Uma prévia bem maior: quase todas as fotos boas.")
        case .wedding: return tr("Quase todas as boas, com pelo menos uma foto de cada pessoa que o app reconhecer.")
        case .other: return tr("Uma prévia com as melhores de cada momento.")
        }
    }
}

public extension PreviewSize {
    var label: String {
        switch self {
        case .compact: return tr("Enxuta")
        case .normal: return tr("Normal")
        case .large: return tr("Grande")
        }
    }

    var explanation: String {
        switch self {
        case .compact: return tr("Cerca de 1 em cada 5 fotos boas.")
        case .normal: return tr("Cerca de 2 em cada 5 fotos boas.")
        case .large: return tr("Quase todas as fotos boas.")
        }
    }
}

public extension PhotoCategory {
    var label: String {
        switch self {
        case .opening: return tr("Abertura")
        case .speaker: return tr("Preletores")
        case .musicians: return tr("Músicos")
        case .worship: return tr("Adoração")
        case .people: return tr("Pessoas")
        case .volunteers: return tr("Voluntários")
        case .stage: return tr("Altar")
        case .wide: return tr("Abertas")
        case .closeup: return tr("Fechadas")
        case .details: return tr("Detalhes")
        case .ceremony: return tr("Cerimônia")
        case .couple: return tr("Noivos")
        case .group: return tr("Protocolares")
        case .party: return tr("Festa")
        }
    }

    var symbol: String {
        switch self {
        case .opening: return "sunrise"
        case .speaker: return "music.mic"
        case .musicians: return "guitars"
        case .worship: return "hands.and.sparkles"
        case .people: return "person.2"
        case .volunteers: return "person.badge.key"
        case .stage: return "light.beacon.max"
        case .wide: return "pano"
        case .closeup: return "person.crop.square"
        case .details: return "camera.macro"
        case .ceremony: return "building.columns"
        case .couple: return "heart"
        case .group: return "person.3"
        case .party: return "party.popper"
        }
    }

    /// Como pedir ao fotógrafo: "Falta foto aberta".
    var missingText: String {
        switch self {
        case .opening: return tr("Falta foto do início.")
        case .speaker: return tr("Falta foto de quem está falando.")
        case .musicians: return tr("Falta foto dos músicos.")
        case .worship: return tr("Falta foto de pessoas adorando, com as mãos levantadas.")
        case .people: return tr("Falta foto de pessoas.")
        case .volunteers: return tr("Falta foto dos voluntários.")
        case .stage: return tr("Falta foto do altar.")
        case .wide: return tr("Falta foto aberta, com o lugar todo.")
        case .closeup: return tr("Falta foto fechada, de perto.")
        case .details: return tr("Falta foto de detalhes.")
        case .ceremony: return tr("Falta foto da cerimônia.")
        case .couple: return tr("Falta foto dos noivos.")
        case .group: return tr("Falta foto protocolar.")
        case .party: return tr("Falta foto da festa.")
        }
    }
}

public extension ManualCheck {
    var text: String {
        switch self {
        case .entrances: return tr("Todo mundo que entrou na cerimônia tem foto")
        case .parents: return tr("Os pais dos noivos têm foto")
        }
    }
}

public extension EventCoverage.Part {
    /// "12 na prévia" ou o que há de errado.
    var stateText: String? {
        switch state {
        case .ok: return nil
        case .missing: return tr("Nenhuma foto")
        case .onlyBad: return tr("Só fotos com problema")
        case .few: return good == 1 ? tr("Só 1 foto boa") : tr("Só \(Format.photos(good)) boas")
        }
    }
}

public extension EventCoverage.Tip {
    /// O recado, pronto para mandar.
    var text: String {
        switch self {
        case .speakerOutOfFocus: return tr("As fotos de quem está falando saíram sem foco. Precisa de mais, com o foco no olho.")
        case .speakerOtherAngle: return tr("Todas as fotos de quem está falando são do mesmo lado. Faz de outro ângulo.")
        case .speakerSmiling: return tr("Falta uma foto sorrindo de quem está falando.")
        case let .missing(category): return category.missingText
        case let .onlyBad(category): return tr("\(category.label): as que há saíram com problema. Precisa de mais.")
        case let .few(category, count):
            return count == 1 ? tr("\(category.label): só há 1 foto boa. Precisa de mais.") : tr("\(category.label): só há \(Format.photos(count)) boas. Precisa de mais.")
        case let .fasterShutter(camera, now, wanted):
            return Self.named(camera, tr("Com movimento, está saindo borrado a 1/\(now). Aumenta a velocidade para 1/\(wanted) ou mais."))
        case let .lowerISOWithShutter(camera, iso, now, wanted):
            return Self.named(camera, tr("O ISO está alto (\(Format.number(iso))). Dá para baixar usando 1/\(wanted) no lugar de 1/\(now)."))
        case let .lowerISOWithAperture(camera, iso, aperture):
            return Self.named(camera, tr("O ISO está alto (\(Format.number(iso))). Dá para baixar abrindo mais o diafragma, que está em f/\(Format.shortDecimal(aperture))."))
        case let .highISO(camera, iso):
            return Self.named(camera, tr("O ISO está alto (\(Format.number(iso))). Se der, procura lugares com mais luz."))
        case let .missesFocus(camera):
            return Self.named(camera, tr("Muitas fotos estão sem foco. Confere o ponto de foco e mira no olho."))
        case let .tooDark(camera):
            return Self.named(camera, tr("Muitas fotos estão escuras. Sobe um pouco a exposição."))
        case let .tooBright(camera):
            return Self.named(camera, tr("Muitas fotos estão estouradas. Baixa um pouco a exposição."))
        }
    }

    var symbol: String {
        switch self {
        case .speakerOutOfFocus, .missesFocus: return "scope"
        case .speakerOtherAngle: return "arrow.triangle.turn.up.right.diamond"
        case .speakerSmiling: return "face.smiling"
        case let .missing(category), let .onlyBad(category), let .few(category, _): return category.symbol
        case .fasterShutter: return "figure.run"
        case .lowerISOWithShutter, .lowerISOWithAperture, .highISO: return "camera.aperture"
        case .tooDark: return "moon"
        case .tooBright: return "sun.max"
        }
    }

    private static func named(_ camera: String?, _ text: String) -> String { camera.map { "\($0): \(text)" } ?? text }
}

public extension EventCoverage {
    /// O recado inteiro, para colar na conversa com o fotógrafo.
    var briefing: String { tips.map { "• " + $0.text }.joined(separator: "\n") }
}
