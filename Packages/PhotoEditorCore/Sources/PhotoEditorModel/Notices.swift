import Foundation
import PhotoEditorCore

/// Um aviso do evento: aparece numa linha só, acima das fotos.
public enum EventNotice: Equatable, Sendable, Identifiable {
    /// Gravando o que faltava antes de abrir o Lightroom.
    case openingLightroom
    /// Fechando o Lightroom para abrir de novo (ou esperando você fechar).
    case reopeningLightroom(waitsForYou: Bool)
    /// A importação parou antes do fim.
    case stopped(left: Int)
    /// O app fechou no meio da cópia: pode haver fotos só no cartão.
    case unfinishedCard
    /// O evento está num cartão: o app não grava nele.
    case onCard
    /// A pasta do evento não está no lugar: os XMP esperam por ela.
    case folderGone(path: String)
    /// O que o seu critério mudaria nas fotos que você não revisou.
    case criterion(CriterionOffer)
    /// O Lightroom aberto ainda não leu os ajustes novos.
    case reopenLightroom
    case downloading(Int)
    case onlyInCloud(Int)
    case missingFiles([MissingFile])
    /// Fotos que não abriram na análise.
    case failed(Int)
    /// As horas das câmeras não combinam.
    case clocks(ClockGap)
    /// Gravadas por uma versão antiga com a lente em que o preset foi feito.
    case presetLens(Int)
    case lightroomEdits(Int)
    /// O evento terminou há alguns dias: vale para o perfil?
    case lesson(EventLesson)
    /// Analisadas por uma versão antiga do app.
    case outdated(Int)
    /// O evento foi concluído nesta versão: o app pergunta antes de mudar.
    case concluded(EventConclusion.Version)
    /// Você voltou a editar um evento concluído.
    case reopened(EventConclusion.Version)

    public var id: String {
        switch self {
        case .openingLightroom: return "openingLightroom"
        case .reopeningLightroom: return "reopeningLightroom"
        case .stopped: return "stopped"
        case .unfinishedCard: return "unfinishedCard"
        case .onCard: return "onCard"
        case .folderGone: return "folderGone"
        case .criterion: return "criterion"
        case .reopenLightroom: return "reopenLightroom"
        case .downloading: return "downloading"
        case .onlyInCloud: return "onlyInCloud"
        case .missingFiles: return "missingFiles"
        case .failed: return "failed"
        case .clocks: return "clocks"
        case .presetLens: return "presetLens"
        case .lightroomEdits: return "lightroomEdits"
        case .lesson: return "lesson"
        case .outdated: return "outdated"
        case .concluded: return "concluded"
        case .reopened: return "reopened"
        }
    }

    /// O app está trabalhando nisso agora.
    public var isWorking: Bool {
        switch self {
        case .openingLightroom, .downloading: return true
        case let .reopeningLightroom(waitsForYou): return !waitsForYou
        default: return false
        }
    }

    public var symbol: String {
        switch self {
        case .openingLightroom, .reopeningLightroom, .reopenLightroom: return "arrow.triangle.2.circlepath"
        case .stopped: return "pause.circle"
        case .onCard, .missingFiles, .unfinishedCard: return "sdcard"
        case .folderGone: return "folder.badge.questionmark"
        case .criterion, .lightroomEdits, .lesson: return "sparkles"
        case .downloading, .onlyInCloud: return "icloud.and.arrow.down"
        case .failed: return "exclamationmark.triangle"
        case .clocks: return "clock.badge.questionmark"
        case .presetLens: return "camera.aperture"
        case .outdated: return "sparkle.magnifyingglass"
        case .concluded: return "checkmark.seal"
        case .reopened: return "pencil.circle"
        }
    }

    public var text: String {
        switch self {
        case .openingLightroom:
            return tr("Gravando os últimos ajustes antes de abrir o Lightroom…")
        case let .reopeningLightroom(waitsForYou):
            return waitsForYou
                ? tr("O Lightroom não fechou. Feche ele, e o app abre de novo neste evento.")
                : tr("Fechando o Lightroom para ele ler os ajustes novos…")
        case let .stopped(left):
            switch left {
            case ..<1: return tr("A importação parou antes do fim. Falta terminar a seleção e a edição.")
            case 1: return tr("A importação parou antes do fim. Falta 1 foto.")
            default: return tr("A importação parou antes do fim. Faltam \(Format.photos(left)).")
            }
        case .unfinishedCard:
            return tr("A cópia do cartão parou antes do fim. Não formate o cartão: conecte e importe de novo neste evento. O que já chegou é pulado.")
        case .onCard:
            return tr("As fotos deste evento estão num cartão, e o app não grava nele. Copie para o Mac para ter os ajustes no Lightroom.")
        case .folderGone:
            return tr("A pasta deste evento não está no lugar. O que você mudar aqui é gravado quando ela voltar.")
        case let .criterion(offer):
            return tr("Pelo que você revisou, \(Self.changes(offer)).")
        case .reopenLightroom:
            return tr("Reabra o Lightroom para ver os ajustes novos.")
        case let .downloading(count):
            return tr("Baixando \(Format.photos(count)) do iCloud…")
        case let .onlyInCloud(count):
            return count == 1
                ? tr("1 foto está só no iCloud, e o Lightroom espera o download para mostrar.")
                : tr("\(Format.photos(count)) estão só no iCloud, e o Lightroom espera o download para mostrar.")
        case let .missingFiles(files):
            return files.count == 1 ? tr("1 foto do cartão não foi copiada.") : tr("\(Format.photos(files.count)) do cartão não foram copiadas.")
        case let .failed(count):
            return count == 1 ? tr("1 foto não abriu e ficou sem análise.") : tr("\(Format.photos(count)) não abriram e ficaram sem análise.")
        case let .clocks(gap):
            return tr("As horas das câmeras não combinam: \(Self.hours(gap.main, with: gap.other)), \(Self.hours(gap.other, with: gap.main)).")
        case let .presetLens(count):
            return count == 1
                ? tr("1 foto ainda usa a correção da lente do preset, e não a da lente da foto.")
                : tr("\(Format.photos(count)) ainda usam a correção da lente do preset, e não a da lente da foto.")
        case let .lightroomEdits(count):
            return count == 1
                ? tr("Você editou 1 foto no Lightroom. O app pode aprender com ela.")
                : tr("Você editou \(Format.photos(count)) no Lightroom. O app pode aprender com elas.")
        case let .lesson(lesson):
            return tr("O que você ensinou aqui ainda vale só para este evento, e não para o perfil \(lesson.profileName).")
        case let .outdated(count):
            return count == 1 ? tr("1 foto foi analisada por uma versão antiga do app.") : tr("\(Format.photos(count)) foram analisadas por uma versão antiga do app.")
        case let .concluded(version):
            return tr("Evento concluído \(Format.moment(version.date)).")
        case let .reopened(version):
            return tr("Você está editando um evento concluído \(Format.moment(version.date)).")
        }
    }

    /// O botão do aviso (nil = só informa).
    public var action: String? {
        switch self {
        case .openingLightroom, .downloading, .folderGone, .unfinishedCard: return nil
        case let .reopeningLightroom(waitsForYou): return waitsForYou ? tr("Cancelar") : nil
        case .clocks: return tr("Acertar…")
        case .stopped: return tr("Continuar")
        case .onCard: return tr("Copiar para o Mac…")
        case .criterion: return tr("Aplicar")
        case .reopenLightroom: return tr("Reabrir")
        case .onlyInCloud: return tr("Manter neste Mac")
        case .missingFiles: return tr("Ver Quais")
        case .failed: return tr("Tentar de Novo")
        case .presetLens: return tr("Corrigir")
        case .lightroomEdits: return tr("Aprender")
        case .lesson: return tr("Decidir…")
        case .outdated: return tr("Analisar de Novo")
        case .concluded: return tr("Editar")
        case .reopened: return tr("Concluir de Novo")
        }
    }

    /// O segundo botão: tira o aviso sem fazer nada ou, num evento que você
    /// voltou a editar, deixa como estava.
    public var dismissal: String? {
        switch self {
        case .criterion: return tr("Agora Não")
        case .missingFiles, .clocks, .unfinishedCard: return tr("Entendi")
        case .reopened: return tr("Voltar à Versão Concluída")
        default: return nil
        }
    }

    /// Mais sobre o aviso, ao parar o ponteiro nele.
    public var help: String {
        switch self {
        case .reopenLightroom: return tr("O Lightroom só lê o que mudou aqui quando é aberto de novo. Reabrir fecha o Lightroom (como o ⌘Q) e abre de novo neste evento.")
        case .criterion: return tr("As fotos que você já revisou não mudam, e dá para desfazer com ⌘Z.")
        case .onlyInCloud: return tr("Baixa as fotos e não deixa o macOS tirá-las do Mac enquanto você trabalha.")
        case .presetLens: return tr("O Lightroom passa a escolher a correção pela lente de cada foto. O resto da edição não muda.")
        case .lightroomEdits: return tr("Nas próximas fotos parecidas, o app chega mais perto do seu resultado.")
        case let .lesson(lesson): return lesson.text
        case .outdated: return tr("Analisa só essas fotos e refaz a seleção e a edição. O que você decidiu e editou continua.")
        case .failed: return tr("As fotos continuam na pasta do evento.")
        case let .folderGone(path): return tr("Ela foi movida ou apagada, ou está num disco que não está conectado. O app procurou em \(path).")
        case .clocks: return tr("Se o relógio de uma delas estiver errado, as fotos do mesmo momento ficam longe umas das outras. Acertar muda só a ordem aqui no app.")
        case let .concluded(version): return tr("Ficaram \(Format.kept(version.kept)) de \(Format.photos(version.photos)). Para mudar alguma coisa, o app pergunta antes.")
        case let .reopened(version): return tr("A versão concluída, com \(Format.kept(version.kept)), continua guardada.")
        default: return text
        }
    }

    /// "Canon R50 das 06:10 às 08:55" (com o dia, quando não é o mesmo)
    private static func hours(_ camera: CameraCount, with other: CameraCount) -> String {
        let name = camera.identity.model.map(CameraNames.displayName) ?? tr("câmera sem nome")
        guard let first = camera.first, let last = camera.last else { return name }
        let sameDay = other.first.map { Calendar.current.isDate($0, inSameDayAs: first) } ?? true
        let from = Format.time(first), to = Format.time(last)
        return sameDay ? tr("\(name) das \(from) às \(to)") : tr("\(name) das \(from) às \(to) de \(Format.shortDay(first))")
    }

    /// "14 das 120 fotos que faltam mudariam: 10 rejeitadas e 4 mantidas"
    private static func changes(_ offer: CriterionOffer) -> String {
        var parts: [String] = []
        if offer.toReject > 0 { parts.append(Format.rejected(offer.toReject)) }
        if offer.toKeep > 0 { parts.append(Format.kept(offer.toKeep)) }
        let remaining = Format.photos(offer.remaining), list = Format.list(parts)
        return offer.changes == 1
            ? tr("1 das \(remaining) que faltam mudaria: \(list)")
            : tr("\(Format.number(offer.changes)) das \(remaining) que faltam mudariam: \(list)")
    }
}

public extension AppModel {
    /// Os avisos do evento, do mais importante para o menos.
    func notices(for session: ImportSession) -> [EventNotice] {
        let id = session.id, summary = session.summary
        var notices: [EventNotice] = []
        if reopeningLightroom == id {
            notices.append(.reopeningLightroom(waitsForYou: waitingLightroomQuit))
        } else if openingLightroom == id {
            notices.append(.openingLightroom)
        }
        guard !isBusy(id) else { return notices }
        // (Com a cópia ainda na memória, Continuar termina ela.)
        if session.unfinishedCards?.isEmpty == false, unfinishedCopies[id]?.isEmpty != false { notices.append(.unfinishedCard) }
        if session.canContinue { notices.append(.stopped(left: summary.waiting)) }
        if eventsOnCard.contains(id) { notices.append(.onCard) }
        if foldersGone.contains(id) { notices.append(.folderGone(path: session.folderPath)) }
        if let offer = criterionOffers[id], offer.changes > 0 { notices.append(.criterion(offer)) }
        if reopeningLightroom != id, lightroomNeedsReopen(session) { notices.append(.reopenLightroom) }
        if let missing = cloudOnly[id], missing > 0 {
            notices.append(cloudDownloads.contains(id) ? .downloading(missing) : .onlyInCloud(missing))
        }
        if let files = session.missingFiles, !files.isEmpty { notices.append(.missingFiles(files)) }
        guard session.status == .ready else { return notices }
        if let version = session.conclusion?.current { notices.append(session.isConcluded ? .concluded(version) : .reopened(version)) }
        // Num evento concluído, só o que não pede mudança nas fotos.
        let isOpen = !session.isConcluded
        if isOpen, summary.failed > 0 { notices.append(.failed(summary.failed)) }
        if isOpen, session.acceptsClocks != true, let gap = ClockGap.find(in: summary.cameras) { notices.append(.clocks(gap)) }
        if isOpen, let photos = presetLens[id], !photos.isEmpty { notices.append(.presetLens(photos.count)) }
        if let lesson = lessons.first(where: { $0.id == id }) {
            notices.append(.lesson(lesson))
        } else if let edits = lightroomEdits[id], edits > 0, learning == nil {
            notices.append(.lightroomEdits(edits))
        }
        if isOpen, summary.outdated > 0 { notices.append(.outdated(summary.outdated)) }
        return notices
    }

    /// Você viu o aviso dos relógios: ele não volta neste evento.
    func acceptClocks(_ id: UUID) { update(id) { $0.acceptsClocks = true } }

    /// Troca a correção da lente do preset pela da lente de cada foto (só nas
    /// que uma versão antiga do app gravou assim).
    func fixPresetLens(_ id: UUID) {
        guard canEdit(id, orThen: { [weak self] in self?.fixPresetLens(id) }) else { return }
        guard let photos = presetLens.removeValue(forKey: id), !photos.isEmpty else { return }
        log.write("\(ActivityLog.label(id)): correção de lente em \(photos.count) fotos")
        queueSidecars(id, ids: photos, delay: .zero) { [weak self] _ in self?.checkLightroomEdits(id) }
    }
}
