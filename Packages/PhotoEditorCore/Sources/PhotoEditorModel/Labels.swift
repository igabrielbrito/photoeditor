import Foundation
import PhotoEditorCore

// Textos em português para os tipos do núcleo.

public extension CullReason {
    var label: String {
        switch self {
        case .blurry: return tr("Desfocada")
        case .eyesClosed: return tr("Olhos fechados")
        case .overexposed: return tr("Estourada")
        case .underexposed: return tr("Escura")
        case .duplicate: return tr("Repetida")
        case .badExpression: return tr("Careta")
        case .missedFocus: return tr("Foco no fundo")
        case .croppedFace: return tr("Rosto cortado")
        case .learned: return tr("Pelo seu critério")
        case .notChosen: return tr("Fora da prévia")
        }
    }

    var pluralLabel: String {
        switch self {
        case .blurry: return tr("Desfocadas")
        case .eyesClosed: return tr("Olhos fechados")
        case .overexposed: return tr("Estouradas")
        case .underexposed: return tr("Escuras")
        case .duplicate: return tr("Repetidas")
        case .badExpression: return tr("Caretas")
        case .missedFocus: return tr("Foco no fundo")
        case .croppedFace: return tr("Rostos cortados")
        case .learned: return tr("Pelo seu critério")
        case .notChosen: return tr("Fora da prévia")
        }
    }

    var symbol: String {
        switch self {
        case .blurry: return "camera.metering.unknown"
        case .eyesClosed: return "eye.slash"
        case .overexposed: return "sun.max"
        case .underexposed: return "moon"
        case .duplicate: return "square.on.square"
        case .badExpression: return "face.dashed"
        case .missedFocus: return "scope"
        case .croppedFace: return "crop"
        case .learned: return "person.crop.circle.badge.checkmark"
        case .notChosen: return "tray"
        }
    }
}

public extension FocusLevel {
    var label: String {
        switch self {
        case .off: return tr("Desligado")
        case .minimal: return tr("Mínimo")
        case .tolerant: return tr("Tolerante")
        case .normal: return tr("Normal")
        case .demanding: return tr("Exigente")
        case .strict: return tr("Máximo")
        }
    }

    var explanation: String {
        switch self {
        case .off: return tr("Não confere o foco.")
        case .minimal: return tr("Só tira as totalmente borradas. Fica quase tudo.")
        case .tolerant: return tr("Só tira as muito borradas. Bom para fotos de voluntários.")
        case .normal: return tr("Tira as que estão claramente fora de foco.")
        case .demanding: return tr("Só fica o que está bem focado.")
        case .strict: return tr("Só as muito nítidas.")
        }
    }
}

public extension FocusTarget {
    var label: String {
        switch self {
        case .eyes: return tr("No olho")
        case .face: return tr("No rosto")
        case .photo: return tr("Na foto")
        }
    }
}

/// Nome de cada ajuste do Lightroom.
public enum AdjustmentName {
    public static func label(_ key: String) -> String {
        switch key {
        case "Exposure2012": return tr("Exposição")
        case "Contrast2012": return tr("Contraste")
        case "Highlights2012": return tr("Realces")
        case "Shadows2012": return tr("Sombras")
        case "Whites2012": return tr("Brancos")
        case "Blacks2012": return tr("Pretos")
        case "Clarity2012": return tr("Claridade")
        case "Texture": return tr("Textura")
        case "Dehaze": return tr("Remover névoa")
        case "Vibrance": return tr("Vibratilidade")
        case "Saturation": return tr("Saturação")
        case "Sharpness": return tr("Nitidez")
        case "Temperature": return tr("Temperatura")
        case "Tint": return tr("Matiz")
        default: return key
        }
    }

    /// "+0,30 EV", "+12", "−8 mired"...
    public static func change(_ key: String, _ value: Double, temperatureInKelvin: Bool = false) -> String {
        let sign = value > 0 ? "+" : (value < 0 ? "−" : "")
        let magnitude = abs(value)
        switch key {
        case "Exposure2012": return sign + Format.decimal(magnitude) + " EV"
        case "Temperature":
            if temperatureInKelvin { return sign + "\(Int(magnitude.rounded())) K" }
            // Mired a mais = temperatura (K) mais baixa = foto mais fria.
            return value > 0 ? tr("mais fria") : tr("mais quente")
        default: return sign + "\(Int(magnitude.rounded()))"
        }
    }
}

public extension CorrectionSummary {
    /// Texto curto para o aviso depois de aprender.
    var text: String {
        guard photoCount > 0 else { return "" }
        var lines = [tr("Nas \(Format.photos(photoCount)) que o app tinha pré-editado:")]
        for change in changes.prefix(5) {
            lines.append(tr("• \(AdjustmentName.label(change.key)): \(AdjustmentName.change(change.key, change.mean, temperatureInKelvin: true)) em média (\(Format.photos(change.count)))"))
        }
        if presetChanged > 0 { lines.append(tr("• Preset trocado em \(Format.photos(presetChanged))")) }
        if toMonochrome > 0 { lines.append(tr("• \(Format.photos(toMonochrome)) passaram para P&B")) }
        if fromMonochrome > 0 { lines.append(tr("• \(Format.photos(fromMonochrome)) voltaram para cor")) }
        if lines.count == 1 { lines.append(tr("• Quase nada mudou: o app acertou.")) }
        lines.append(tr("O app vai usar essas correções nas próximas fotos parecidas."))
        return lines.joined(separator: "\n")
    }
}

public extension EquipmentInsight {
    /// "Textura +12 · Nitidez +8"
    var summary: String {
        adjustments.map { "\(AdjustmentName.label($0.key)) \(AdjustmentName.change($0.key, $0.value))" }.joined(separator: " · ")
    }
}

public extension SceneAction {
    var label: String {
        switch self {
        case .apply: return tr("Aplicar P&B")
        case .suggest: return tr("Sugerir P&B")
        case .ignore: return tr("Não fazer nada")
        }
    }
}

public extension AlternativeOutput {
    var label: String {
        switch self {
        case .keyword: return tr("Só no app")
        case .duplicate: return tr("Duplicar a foto")
        }
    }

    var explanation: String {
        switch self {
        case .keyword: return tr("A outra versão fica guardada no evento, para trocar com um clique.")
        case .duplicate: return tr("Também cria uma cópia do RAW com a outra versão (IMG_1234-PB.CR2) na pasta do evento. Ocupa espaço.")
        }
    }
}

public extension SceneCategory {
    var label: String {
        switch self {
        case .backstage: return tr("Bastidores")
        case .stage: return tr("Palco")
        case .worship: return tr("Adoração")
        case .portrait: return tr("Retrato")
        case .group: return tr("Grupo")
        case .detail: return tr("Detalhe")
        }
    }

    var symbol: String {
        switch self {
        case .backstage: return "video"
        case .stage: return "music.mic"
        case .worship: return "hands.and.sparkles"
        case .portrait: return "person.crop.square"
        case .group: return "person.3"
        case .detail: return "camera.macro"
        }
    }
}

public extension PlanNote {
    var label: String {
        switch self {
        case .exposureFromSubject: return tr("Exposição medida no rosto e nas pessoas")
        case .highlightGuard: return tr("Correção limitada para não estourar o assunto")
        case .darkBackground: return tr("Fundo escuro preservado")
        case .protectedBlacks: return tr("Pretos compensados")
        case .backstageMonochrome: return tr("Bastidores: preto e branco pela regra do perfil")
        case .strangeColorMonochrome: return tr("Cor estranha: preto e branco pela regra do perfil")
        case .learnedMonochrome: return tr("Você costuma deixar fotos assim em P&B")
        case .sceneConsistency: return tr("Mesmo preset das outras fotos da cena")
        case .methodsDisagree: return tr("Os dois métodos escolheram presets diferentes")
        case .lowConfidence: return tr("Pouca certeza na escolha do preset")
        case .historyOverrodeRule: return tr("Você deixa fotos assim coloridas: P&B só como sugestão")
        case .learnedCorrection: return tr("Ajuste aprendido para esta câmera, lente e luz")
        case .consistentWhiteBalance: return tr("A mesma temperatura das outras fotos da cena")
        case .consistentExposure: return tr("Exposição alinhada com as outras fotos da cena")
        case .eventTemplate: return tr("Igual à sua edição desta cena, com a exposição ajustada")
        case .leveled: return tr("Endireitada por uma versão anterior do app")
        case .framed: return tr("Recorte igual ao das suas fotos parecidas")
        case .softened: return tr("Mais natural que o perfil (intensidade do evento)")
        }
    }

    var symbol: String {
        switch self {
        case .exposureFromSubject: return "person.crop.circle.badge.checkmark"
        case .highlightGuard: return "sun.max.trianglebadge.exclamationmark"
        case .darkBackground: return "moon.stars"
        case .protectedBlacks: return "shadow"
        case .backstageMonochrome, .strangeColorMonochrome, .learnedMonochrome: return "circle.lefthalf.filled"
        case .sceneConsistency: return "rectangle.stack"
        case .methodsDisagree, .lowConfidence: return "questionmark.circle"
        case .historyOverrodeRule: return "clock.arrow.circlepath"
        case .learnedCorrection: return "camera.aperture"
        case .consistentWhiteBalance: return "thermometer.medium"
        case .consistentExposure: return "sun.max"
        case .eventTemplate: return "doc.on.doc"
        case .leveled: return "level"
        case .framed: return "crop"
        case .softened: return "dial.low"
        }
    }
}

public extension EditAlternative.Reason {
    var label: String {
        switch self {
        case .backstage: return tr("Bastidores: testar em P&B")
        case .strangeColor: return tr("Cor estranha: testar em P&B")
        case .learnedMonochrome: return tr("Você deixou parecidas em P&B")
        case .otherPreset: return tr("Outro preset provável")
        case .colorVersion: return tr("Versão colorida")
        case .original: return tr("Primeira escolha do app")
        }
    }
}

public extension SceneClassifier {
    /// Nomes dos equipamentos reconhecidos.
    static func equipmentName(_ key: String) -> String {
        switch key {
        case "camera": return tr("câmera")
        case "tripod": return tr("tripé")
        case "computer": return tr("computador")
        case "screen": return tr("tela")
        case "soundDesk": return tr("mesa de som")
        case "keyboard": return tr("teclado")
        case "desk": return tr("mesa")
        case "projector": return tr("projetor")
        case "headphones": return tr("fone")
        case "electronics": return tr("eletrônicos")
        case "cables": return tr("cabos")
        case "studio": return tr("estúdio")
        default: return key
        }
    }
}

public extension Format {
    /// Nome da cor para um matiz (0–360°).
    static func hueName(_ hue: Double) -> String {
        switch hue {
        case ..<15, 345...: return tr("vermelho")
        case ..<40: return tr("laranja")
        case ..<70: return tr("amarelo")
        case ..<160: return tr("verde")
        case ..<200: return tr("ciano")
        case ..<255: return tr("azul")
        case ..<290: return tr("roxo")
        default: return tr("magenta")
        }
    }
}

public extension RuleAction {
    var label: String {
        switch self {
        case .reject: return tr("Rejeitar")
        case .flag: return tr("Só marcar")
        case .ignore: return tr("Ignorar")
        }
    }
}

/// As regras da pré-seleção, com o mesmo nome em todas as telas.
public enum SelectionRule: CaseIterable, Identifiable, Sendable {
    case blur, missedFocus, badExposure, duplicates, eyesClosed, expression, croppedFace

    public var id: Self { self }

    /// Os motivos que a regra gera nas fotos.
    public var reasons: [CullReason] {
        switch self {
        case .blur: return [.blurry]
        case .missedFocus: return [.missedFocus]
        case .badExposure: return [.overexposed, .underexposed]
        case .duplicates: return [.duplicate]
        case .eyesClosed: return [.eyesClosed]
        case .expression: return [.badExpression]
        case .croppedFace: return [.croppedFace]
        }
    }

    public var label: String {
        let names = reasons.map(\.pluralLabel)
        return Format.list(names.prefix(1) + names.dropFirst().map { $0.lowercased() }, or: true)
    }

    public var symbol: String { reasons.first?.symbol ?? "circle" }

    public var setting: WritableKeyPath<CullingSettings, RuleAction> & Sendable {
        switch self {
        case .blur: return \.blur
        case .missedFocus: return \.missedFocus
        case .badExposure: return \.badExposure
        case .duplicates: return \.duplicates
        case .eyesClosed: return \.eyesClosed
        case .expression: return \.expression
        case .croppedFace: return \.croppedFace
        }
    }
}

public extension Rigor {
    var label: String {
        switch self {
        case .gentle: return tr("Suave")
        case .balanced: return tr("Equilibrado")
        case .strict: return tr("Rigoroso")
        }
    }
}

public extension OutputSettings.RejectMarking {
    var label: String {
        switch self {
        case .oneStar: return tr("1 estrela")
        case .rejectRating: return tr("Marcar como rejeitada")
        case .redLabel: return tr("Rótulo vermelho")
        case .keywordOnly: return tr("Sem nenhuma marca")
        }
    }

    var explanation: String {
        switch self {
        case .oneStar: return tr("Rejeitadas ficam com 1 estrela, e as mantidas passam a ter pelo menos 2.")
        case .rejectRating: return tr("Usa a marca de rejeitada do Lightroom (a bandeira com X), sem estrelas. Para ver só as mantidas, filtre por 1 estrela ou mais.")
        case .redLabel: return tr("Rejeitadas ficam com o rótulo vermelho, sem estrelas.")
        case .keywordOnly: return tr("Rejeitadas ficam sem estrelas e sem nenhuma outra marca.")
        }
    }
}

public extension ImportSettings.FileTypes {
    var label: String {
        switch self {
        case .rawOnly: return tr("Só RAW")
        case .rawAndJPEG: return tr("RAW e JPEG")
        }
    }
}

public extension EditPlan.Source {
    var label: String {
        switch self {
        case .examples: return tr("Aprendido das suas edições")
        case .preset: return tr("Preset do perfil")
        case .none: return tr("Sem pré-edição")
        }
    }
}

public enum Format {}

public extension Format {
    /// "20,2 GB", "850 MB" (como no Finder: 1 GB = 1.000 MB).
    static func size(_ bytes: Int64) -> String {
        let value = Double(bytes.magnitude)
        if value < 1000 { return tr("\(bytes) bytes") }
        let units: [(name: String, size: Double)] = [("KB", 1e3), ("MB", 1e6), ("GB", 1e9), ("TB", 1e12)]
        // Pelo valor já arredondado: 999,7 MB é "1 GB".
        var unit = units[0]
        for next in units.dropFirst() where value >= next.size * 0.9995 { unit = next }
        let amount = value / unit.size
        let text = decimal(amount, digits: unit.size < 1e9 || amount >= 99.95 ? 0 : 1)
        return (bytes < 0 ? "−" : "") + withoutZero(text) + " " + unit.name
    }

    /// "a", "a e b", "a, b e c"
    static func list(_ names: some Collection<String>, or: Bool = false) -> String {
        let names = Array(names)
        guard let last = names.last, names.count > 1 else { return names.first ?? "" }
        // Em inglês, a vírgula também vai antes do "and".
        let rest = names.dropLast().joined(separator: ", ") + (names.count > 2 && AppLanguage.current == .english ? "," : "")
        return or ? tr("\(rest) ou \(last)") : tr("\(rest) e \(last)")
    }

    /// "3.016"
    static func number(_ value: Int) -> String {
        let digits = String(value.magnitude)
        var groups: [Substring] = []
        var rest = digits[...]
        while rest.count > 3 {
            groups.insert(rest.suffix(3), at: 0)
            rest = rest.dropLast(3)
        }
        return (value < 0 ? "−" : "") + ([rest] + groups).joined(separator: AppLanguage.current.groupMark)
    }

    /// "1 foto", "3.016 fotos"
    static func photos(_ count: Int) -> String { count == 1 ? tr("1 foto") : tr("\(number(count)) fotos") }
    static func kept(_ count: Int) -> String { count == 1 ? tr("1 mantida") : tr("\(number(count)) mantidas") }
    static func rejected(_ count: Int) -> String { count == 1 ? tr("1 rejeitada") : tr("\(number(count)) rejeitadas") }
    static func highlights(_ count: Int) -> String { count == 1 ? tr("1 destaque") : tr("\(number(count)) destaques") }
    static func moments(_ count: Int) -> String { count == 1 ? tr("1 momento") : tr("\(number(count)) momentos") }
    static func events(_ count: Int) -> String { count == 1 ? tr("1 evento") : tr("\(number(count)) eventos") }
    static func presets(_ count: Int) -> String { count == 1 ? tr("1 preset") : tr("\(number(count)) presets") }

    /// O que um perfil tem: "5 presets · 412 fotos de exemplo".
    static func contents(presets: Int, examples: Int) -> String {
        switch (presets, examples) {
        case (0, 0): return tr("Sem presets nem fotos de exemplo")
        case (0, _): return tr("Sem presets · \(photos(examples)) de exemplo")
        case (_, 0): return tr("\(self.presets(presets)) · sem fotos de exemplo")
        default: return tr("\(self.presets(presets)) · \(photos(examples)) de exemplo")
        }
    }

    static func day(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(locale))
    }

    static func shortDay(_ date: Date) -> String {
        date.formatted(.dateTime.day().month(.abbreviated).year().locale(locale))
    }

    static func time(_ date: Date) -> String {
        date.formatted(.dateTime.hour().minute().locale(locale))
    }

    /// "dom., 19:32", na linha do tempo de um evento de mais de um dia.
    static func weekdayAndTime(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.abbreviated).hour().minute().locale(locale))
    }

    /// "19:32:15", para comparar fotos da mesma sequência.
    static func exactTime(_ date: Date) -> String {
        date.formatted(.dateTime.hour().minute().second().locale(locale))
    }

    static func relative(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return tr("hoje, \(time(date))") }
        if calendar.isDateInYesterday(date) { return tr("ontem, \(time(date))") }
        return shortDay(date)
    }

    /// "hoje às 22:10", "ontem às 22:10", "em 12 de dez. de 2026 às 22:10"
    static func moment(_ date: Date) -> String {
        let calendar = Calendar.current, time = time(date)
        if calendar.isDateInToday(date) { return tr("hoje às \(time)") }
        if calendar.isDateInYesterday(date) { return tr("ontem às \(time)") }
        return tr("em \(shortDay(date)) às \(time)")
    }

    /// O mesmo, para começar uma linha: "Hoje às 22:10", "12 de dez. de 2026 às 22:10".
    static func momentTitle(_ date: Date) -> String {
        let calendar = Calendar.current, time = time(date)
        if calendar.isDateInToday(date) { return tr("Hoje às \(time)") }
        if calendar.isDateInYesterday(date) { return tr("Ontem às \(time)") }
        return tr("\(shortDay(date)) às \(time)")
    }

    /// Com maiúscula, para começar uma linha: "1 min 30 s adiantado", "Certo".
    static func sentenceStart(_ text: String) -> String {
        text.prefix(1).uppercased() + text.dropFirst()
    }

    /// "hoje", "ontem", "12 de dez. de 2026"
    static func relativeDay(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return tr("hoje") }
        if calendar.isDateInYesterday(date) { return tr("ontem") }
        return shortDay(date)
    }

    static func duration(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "" }
        if seconds < 60 { return tr("menos de 1 min") }
        let minutes = Int((seconds / 60).rounded())
        if minutes < 60 { return tr("cerca de \(minutes) min") }
        return tr("cerca de \(minutes / 60) h \(minutes % 60) min")
    }

    static func shutter(_ seconds: Double) -> String {
        if seconds >= 1 { return "\(decimal(seconds, digits: seconds.truncatingRemainder(dividingBy: 1) < 0.05 ? 0 : 1)) s" }
        return "1/\(Int((1 / seconds).rounded())) s"
    }

    static func exposure(_ value: Double) -> String {
        let text = decimal(value.magnitude)
        // "−0,00" não diz nada.
        guard text != decimal(0) else { return "\(text) EV" }
        return "\(value > 0 ? "+" : "−")\(text) EV"
    }
}

public extension PredictionMethod {
    var label: String {
        switch self {
        case .automatic: return tr("Automático")
        case .neighbors: return tr("Fotos parecidas")
        case .model: return tr("Modelo treinado")
        case .combined: return tr("Combinado")
        }
    }

    var explanation: String {
        switch self {
        case .automatic: return tr("Usa o método que acertou mais na última avaliação com as suas fotos.")
        case .neighbors: return tr("Procura as fotos mais parecidas que você já editou e repete o que fez nelas.")
        case .model: return tr("Um modelo treinado no Mac prevê o preset e os ajustes de cada foto.")
        case .combined: return tr("A média das fotos parecidas com o modelo treinado.")
        }
    }
}

public extension AnalysisAnimation {
    var label: String {
        switch self {
        case .full: return tr("Completa")
        case .simple: return tr("Simples")
        case .off: return tr("Desligada")
        }
    }
}

public extension GestureSensitivity {
    /// Do que pede mais movimento da mão ao que pede menos.
    var label: String {
        switch self {
        case .veryFirm: return tr("Muito Firme")
        case .firm: return tr("Firme")
        case .balanced: return tr("Média")
        case .light: return tr("Leve")
        case .veryLight: return tr("Muito Leve")
        }
    }
}

public extension EventReport.Habit {
    /// "Fecha mais nos rostos: 42% das fotos, e os outros 20%."
    var sentence: String {
        let mine = Format.percent(share), rest = Format.percent(others)
        switch kind {
        case .closeUps: return tr("Fecha mais nos rostos: \(mine) das fotos, e os outros \(rest).")
        case .scenes: return tr("Mostra mais o ambiente: \(mine) das fotos sem ninguém de frente, e os outros \(rest).")
        case .groups: return tr("Faz mais fotos de grupo: \(mine) das fotos, e os outros \(rest).")
        case .portrait: return tr("Fotografa mais em pé: \(mine) das fotos, e os outros \(rest).")
        case .focus: return tr("Perde mais fotos por foco: \(mine), e os outros \(rest).")
        case .expressions: return tr("Perde mais fotos por olhos fechados e caretas: \(mine), e os outros \(rest).")
        case .light: return tr("Perde mais fotos pela luz: \(mine), e os outros \(rest).")
        case .repeats: return tr("Repete mais a mesma foto: \(mine) saíram por isso, e dos outros \(rest).")
        }
    }
}

public extension AnalysisSpeed {
    var label: String {
        switch self {
        case .automatic: return tr("Automática")
        case .maximum: return tr("Máxima")
        case .economic: return tr("Econômica")
        }
    }
}

public extension Format {
    /// Datas e nomes de meses no idioma do app. Em inglês, com os costumes do Mac
    /// (hora de 12 ou de 24 horas), quando ele também está em inglês.
    static var locale: Locale {
        switch AppLanguage.current {
        case .portuguese: return portuguese
        case .english: return AppLanguage(code: Locale.current.identifier) == .english ? .current : english
        }
    }

    private static let portuguese = Locale(identifier: "pt_BR"), english = Locale(identifier: "en_US")

    /// "2,8", "4" (e não "4,0")
    static func shortDecimal(_ value: Double) -> String { withoutZero(decimal(value, digits: 1)) }

    private static func withoutZero(_ text: String) -> String {
        text.hasSuffix(AppLanguage.current.decimalMark + "0") ? String(text.dropLast(2)) : text
    }

    /// "112 MB/s"
    static func speed(_ bytesPerSecond: Double) -> String {
        size(Int64(bytesPerSecond)) + "/s"
    }

    /// "87%"
    static func percent(_ value: Double) -> String {
        value.isFinite ? "\(number(Int((value * 100).rounded())))%" : "–"
    }

    /// "0,35"
    static func decimal(_ value: Double, digits: Int = 2) -> String {
        guard value.isFinite else { return "–" }
        let text = String(format: "%.\(max(0, digits))f", locale: Locale(identifier: "en_US_POSIX"), abs(value))
        let parts = text.split(separator: ".")
        let whole = Int(parts[0]).map(number) ?? String(parts[0])
        let isZero = !text.contains { $0 != "0" && $0 != "." }
        return (value < 0 && !isZero ? "−" : "") + whole + (parts.count > 1 ? AppLanguage.current.decimalMark + parts[1] : "")
    }

    static func seconds(_ value: Double) -> String {
        let total = Int(value.rounded())
        if total < 60 { return "\(total) s" }
        return "\(total / 60) min \(String(format: "%02d", total % 60)) s"
    }
}

public extension LearningReport {
    /// Resumo curto para avisos.
    var shortSummary: String {
        var parts: [String] = []
        if let accuracy = best?.presetAccuracy { parts.append(tr("preset certo em \(Format.percent(accuracy)) das fotos")) }
        if let exposure = best?.exposureError { parts.append(tr("exposição com erro médio de \(Format.decimal(exposure)) EV")) }
        if let temperature = best?.temperatureError {
            let mired = best?.temperatureMiredError.map { " (\(Int($0.rounded())) mired)" } ?? ""
            parts.append(tr("temperatura com erro médio de \(Int(temperature.rounded())) K\(mired)"))
        }
        let photos = Format.photos(evaluatedCount), method = bestMethod.label.lowercased()
        guard !parts.isEmpty else { return tr("Avaliado em \(photos). Melhor método: \(method).") }
        return tr("Avaliado em \(photos). Melhor método: \(method): \(parts.joined(separator: ", ")).")
    }

    /// Com o que a precisão foi medida, e quanto dá para confiar nela.
    var measurementNote: String {
        let photos = Format.photos(evaluatedCount), day = Format.shortDay(createdAt)
        if isOutdated { return tr("Medida com \(photos) em \(day), por uma versão antiga do app. Ele mede de novo sozinho.") }
        if groupedByEvent { return tr("Medida com \(photos) de \(Format.number(eventCount)) eventos, em \(day). Cada evento foi editado sem o app ter visto as suas edições dele.") }
        return eventCount <= 1
            ? tr("Medida com \(photos) em \(day). São de um evento só: num evento novo, o acerto deve ser um pouco menor.")
            : tr("Medida com \(photos) em \(day). Cada evento ainda tem poucas fotos: num evento novo, o acerto deve ser um pouco menor.")
    }

    /// Relatório completo em texto (só números, sem fotos), para quem cuida do
    /// app: por isso não acompanha o idioma.
    var technicalText: String {
        var lines: [String] = []
        lines.append("Relatório de aprendizado do PhotoEditor — \(createdAt.formatted(.dateTime.day().month().year().hour().minute().locale(Format.locale)))")
        lines.append("Exemplos: \(exampleCount) · avaliados: \(evaluatedCount) · partes: \(folds)\(groupedByEvent ? " (separadas por evento, \(eventCount) eventos)" : "") · medida: \(isOutdated ? "uma etapa" : "resultado final")")
        if unrecognizedPresetCount > 0 { lines.append("Fotos sem preset reconhecido: \(unrecognizedPresetCount)") }
        lines.append("Melhor método: \(bestMethod.label)")
        lines.append("")
        func row(_ title: String, _ metrics: LearningMetrics) -> String {
            var columns = [title]
            columns.append("preset \(metrics.presetAccuracy.map(Format.percent) ?? "—")")
            columns.append("exposição \(metrics.exposureError.map { Format.decimal($0) + " EV" } ?? "—")")
            columns.append("temperatura \(metrics.temperatureError.map { "\(Int($0.rounded())) K" } ?? "—") / \(metrics.temperatureMiredError.map { "\(Int($0.rounded())) mired" } ?? "—")")
            columns.append("tint \(metrics.tintError.map { Format.decimal($0, digits: 1) } ?? "—")")
            if let denoise = metrics.denoiseAccuracy { columns.append("denoise \(Format.percent(denoise))") }
            if let monochrome = metrics.monochromeAccuracy { columns.append("P&B \(Format.percent(monochrome))") }
            return columns.joined(separator: " · ")
        }
        for result in results { lines.append(row(result.method.label, result.metrics)) }
        lines.append(row("Só o preset padrão", baseline))
        if let errors = best?.parameterErrors, !errors.isEmpty {
            lines.append("")
            lines.append("Outros ajustes (erro médio): " + errors.sorted { $0.key < $1.key }.map { "\($0.key) \(Format.decimal($0.value, digits: 1))" }.joined(separator: ", "))
        }
        if !perPreset.isEmpty {
            lines.append("")
            lines.append("Por preset: " + perPreset.map { "\($0.name) \(Format.percent($0.accuracy)) (\($0.count))" }.joined(separator: ", "))
        }
        if let recent, let recentEventCount {
            lines.append(row("Eventos recentes (\(recentEventCount))", recent))
        }
        if let styles, !styles.isEmpty {
            lines.append("")
            for style in styles { lines.append(row("Estilo \(style.name)", style.metrics)) }
        }
        if let confusions, !confusions.isEmpty {
            lines.append("")
            lines.append("Presets trocados: " + confusions.map { "\($0.actualName) → \($0.predictedName) \($0.count)×\($0.nearlyEqual ? " (quase iguais)" : "")" }.joined(separator: ", "))
        }
        lines.append("")
        lines.append("Pesos da comparação: vizinhos \(weights.neighbors) · ISO \(Format.decimal(weights.iso, digits: 3)) · brilho \(Format.decimal(weights.luma, digits: 2)) · temperatura \(Format.decimal(weights.whiteBalance, digits: 4)) · assunto \(Format.decimal(weights.subject, digits: 2)) · cor \(Format.decimal(weights.color, digits: 2)) · cena \(Format.decimal(weights.scene, digits: 2)) · adaptação da exposição \(Format.percent(weights.exposureAdaptation))")
        if let deep = deepExampleCount { lines.append("Exemplos com a análise nova (assunto, cor, cena): \(deep) de \(exampleCount)") }
        if let current = currentExampleCount { lines.append("Exemplos com a análise da versão atual (lente, luz): \(current) de \(exampleCount)") }
        if let monochrome = monochromeExampleCount, monochrome > 0 { lines.append("Exemplos em P&B: \(monochrome)") }
        return lines.joined(separator: "\n")
    }
}

public extension CullingCalibration.Lesson {
    var text: String {
        switch kind {
        case let .focus(camera, offset):
            let name = camera.isEmpty ? tr("câmera sem nome") : camera
            return offset < 0
                ? tr("Foco da \(name): mais tolerante, pelas suas revisões")
                : tr("Foco da \(name): mais exigente, pelas suas revisões")
        case let .rescuedOften(reason, rescued, total):
            return tr("Você salvou \(rescued) de \(total) fotos rejeitadas por \(reason.label.lowercased())")
        }
    }

    /// A regra que você costuma desfazer (para oferecer "Só marcar").
    var rescuedReason: CullReason? {
        if case let .rescuedOften(reason, _, _) = kind { return reason }
        return nil
    }
}

public extension CullingSettings {
    /// A regra do perfil que gera cada motivo de rejeição.
    func action(for reason: CullReason) -> RuleAction {
        switch reason {
        case .blurry: return blur
        case .eyesClosed: return eyesClosed
        case .overexposed, .underexposed: return badExposure
        case .duplicate: return duplicates
        case .badExpression: return expression
        case .missedFocus: return missedFocus
        case .croppedFace: return croppedFace
        case .learned, .notChosen: return .reject
        }
    }

    mutating func setAction(_ action: RuleAction, for reason: CullReason) {
        switch reason {
        case .blurry: blur = action
        case .eyesClosed: eyesClosed = action
        case .overexposed, .underexposed: badExposure = action
        case .duplicate: duplicates = action
        case .badExpression: expression = action
        case .missedFocus: missedFocus = action
        case .croppedFace: croppedFace = action
        case .learned, .notChosen: break
        }
    }
}

public enum Remaining {
    /// "~40 s", "~3 min" (nil enquanto não dá para estimar).
    public static func estimate(fraction: Double, startedAt: Date, now: Date = Date()) -> String? {
        let elapsed = now.timeIntervalSince(startedAt)
        guard fraction > 0.04, fraction < 1, elapsed > 2 else { return nil }
        let left = elapsed / fraction * (1 - fraction)
        if left < 60 { return "~\(max(5, Int((left / 5).rounded()) * 5)) s" }
        return "~\(Int((left / 60).rounded())) min"
    }
}

public extension RecencyPreference {
    var label: String {
        switch self {
        case .off: return tr("Não")
        case .light: return tr("Pouco (1 ano)")
        case .medium: return tr("Médio (6 meses)")
        case .strong: return tr("Muito (3 meses)")
        }
    }

    var explanation: String {
        switch self {
        case .off: return tr("Todas as edições valem igual, antigas e novas.")
        case .light: return tr("Uma edição de 1 ano atrás vale metade de uma de hoje. Nenhuma deixa de contar.")
        case .medium: return tr("Uma edição de 6 meses atrás vale metade de uma de hoje. Nenhuma deixa de contar.")
        case .strong: return tr("Uma edição de 3 meses atrás vale metade de uma de hoje: o seu jeito de agora manda.")
        }
    }
}

public extension CroppingMode {
    var label: String {
        switch self {
        case .off: return tr("Não mexer")
        case .frame: return tr("Enquadrar como nas suas fotos")
        }
    }

    var explanation: String {
        switch self {
        case .off: return tr("O recorte fica como saiu da câmera. O app nunca gira nem endireita as fotos.")
        case .frame: return tr("Repete o recorte que você fez nas fotos parecidas: a pessoa no mesmo lugar e do mesmo tamanho (ex.: dentro do painel, sem a borda do fundo). Nunca gira nem mexe na perspectiva.")
        }
    }
}

public extension StyleIntensity {
    var label: String {
        switch self {
        case .natural: return tr("Natural")
        case .balanced: return tr("Equilibrada")
        case .full: return tr("Completa")
        }
    }

    var explanation: String {
        switch self {
        case .natural: return tr("Metade do visual do perfil (contraste, cor, curva, textura). Exposição e balanço de branco continuam certos.")
        case .balanced: return tr("Três quartos do visual do perfil. Exposição e balanço de branco continuam certos.")
        case .full: return tr("O visual do perfil inteiro, como nas suas edições.")
        }
    }
}

public extension JobProgress {
    /// O que está acontecendo, em uma linha.
    var title: String {
        switch phase {
        case .scanning: return tr("Procurando fotos…")
        case .copying: return tr("Copiando \(Format.number(min(completed + 1, max(total, 1)))) de \(Format.number(total))")
        case .analyzing: return tr("Analisando \(Format.number(completed)) de \(Format.number(total))")
        case .refining: return tr("Conferindo rajadas: \(Format.number(completed)) de \(Format.number(total))")
        case .editing: return tr("Editando \(Format.number(completed)) de \(Format.number(total))")
        case .deciding: return tr("Selecionando e escolhendo ajustes…")
        case .writing: return tr("Gravando ajustes: \(Format.number(completed)) de \(Format.number(total))")
        case .done: return tr("Pronto")
        case let .failed(reason): return reason
        }
    }

    /// Uma palavra, para onde o espaço é pequeno.
    var phaseName: String {
        switch phase {
        case .scanning: return tr("Lendo")
        case .copying: return tr("Copiando")
        case .analyzing: return tr("Analisando")
        case .refining: return tr("Conferindo")
        case .editing: return tr("Editando")
        case .deciding: return tr("Selecionando")
        case .writing: return tr("Gravando")
        case .done: return tr("Pronto")
        case .failed: return tr("Interrompido")
        }
    }
}

public extension DecisionSummary {
    /// "3 fotos não abriram: arquivo incompleto (2), sem resposta (1)"
    var failureText: String? {
        guard failed > 0 else { return nil }
        let reasons = failures.sorted { ($1.value, $0.key) < ($0.value, $1.key) }
        let list = reasons.count == 1
            ? reasons[0].key
            : reasons.map { "\($0.key) (\(Format.number($0.value)))" }.joined(separator: ", ")
        return failed == 1 ? tr("1 foto não abriu: \(list)") : tr("\(Format.photos(failed)) não abriram: \(list)")
    }
}

public extension DataProblem {
    /// O que aconteceu com o arquivo, para o aviso.
    var text: String {
        if let restoredFrom { return tr("\(what): voltou da cópia de segurança de \(Format.shortDay(restoredFrom)).") }
        switch (recovered ?? 0, lost ?? 0) {
        case (0, _): return tr("\(what): não deu para recuperar.")
        case let (saved, 0): return tr("\(what): recuperado (\(Format.number(saved))).")
        case let (saved, lost): return tr("\(what): \(Format.number(saved)) recuperados e \(Format.number(lost)) perdidos.")
        }
    }
}

public extension SelectionLearningState {
    /// O que o app aprendeu com as suas revisões, e quanto ele acerta.
    /// - Parameter changedHere: fotos do evento em que ele decidiu diferente das regras.
    static func text(_ state: SelectionLearningState?, changedHere: Int = 0) -> String {
        if state?.training == true, state?.outcome == nil { return tr("Aprendendo com as suas revisões…") }
        switch state?.outcome {
        case let .trained(model)?:
            var text = tr("Aprendeu com \(Format.photos(model.labels)) revisadas: acerta \(Format.percent(model.accuracy)) das suas escolhas (só com as regras, \(Format.percent(model.rulesAccuracy))).")
            if let lost = model.lostGood, let rulesLost = model.rulesLostGood, Format.percent(lost) != Format.percent(rulesLost) {
                text += tr(" Das fotos que você mantém, deixaria de fora \(Format.percent(lost)) (as regras, \(Format.percent(rulesLost))).")
            }
            return changedHere == 0 ? text : text + tr(" Neste evento, decidiu \(Format.photos(changedHere)) diferente das regras.")
        case let .notBetter(labels, accuracy, rules)?:
            let numbers = accuracy < rules ? " (\(Format.percent(accuracy)) contra \(Format.percent(rules)))" : ""
            return tr("Com \(Format.photos(labels)) revisadas, ainda não escolhe melhor que as regras\(numbers). Por enquanto valem as regras.")
        case let .notEnough(labels, kept, rejected)?:
            let missing = max(SelectionLearning.minimumLabels - labels, 0)
            if missing > 0 { return tr("Revise mais \(Format.photos(missing)) para o app começar a aprender o seu critério. Até lá valem as regras.") }
            let needed = Format.photos(max(SelectionLearning.minimumPerClass - min(kept, rejected), 1))
            return kept < rejected
                ? tr("Para aprender, faltam mais \(needed) mantidas nas suas revisões. Até lá valem as regras.")
                : tr("Para aprender, faltam mais \(needed) rejeitadas nas suas revisões. Até lá valem as regras.")
        case nil:
            return tr("Revise as fotos para o app aprender o seu critério. Até lá valem as regras.")
        }
    }
}
