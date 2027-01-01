import Foundation
import PhotoEditorCore

/// O que está escolhido na tela de importação. Começa com tudo sugerido: quase
/// sempre basta clicar em Importar.
public struct ImportDraft: Equatable, Sendable {
    public let request: ImportRequest
    public private(set) var profile: Profile
    /// O que há no cartão (nil = ainda lendo).
    public private(set) var contents: SourceContents?

    public var eventName = "" { didSet { suggestKind() } }
    public private(set) var eventDate = Date()
    /// Copia para uma pasta de evento. Num cartão, sempre.
    public var copies: Bool { didSet { if request.isCard { copies = true } } }
    public var skipsImported = true
    /// Evento que recebe as fotos (nil = um evento novo).
    public private(set) var target: ImportSession?
    public var options: EventOptions
    public var createsExportFolder = false
    public var ejects = false
    /// Manter as fotos neste Mac (só conta se a pasta estiver no iCloud).
    public var keepsDownloaded = true
    /// O nome que o app sugeriu: enquanto você não escreve outro, ele acompanha a data e o perfil.
    private var suggestedName = ""
    /// Você escolheu o tipo: o nome não muda mais ele.
    private var hasChosenKind = false
    /// O idioma dos eventos que já existem: "Culto Domingo Noite" continua assim
    /// com o app em inglês.
    private var namesLanguage = AppLanguage.current

    public init(request: ImportRequest, profile: Profile, quickAnalysis: Bool = false) {
        self.request = request
        self.profile = profile
        copies = request.isCard
        options = EventOptions(profile: profile, quickAnalysis: quickAnalysis)
    }

    // MARK: - Escolhas

    /// Troca o perfil: as opções do evento voltam a ser as dele.
    public mutating func use(_ profile: Profile) {
        self.profile = profile
        let old = options
        options = EventOptions(profile: profile, quickAnalysis: old.quickAnalysis)
        (options.kind, options.previewSize, options.choosesFirst) = (old.kind, old.previewSize, old.choosesFirst)
        suggestName()
    }

    /// O tipo do evento. Até você escolher, ele acompanha o nome.
    public var kind: EventKind {
        get { options.kind }
        set {
            hasChosenKind = true
            options.kind = newValue
        }
    }

    private mutating func suggestKind() {
        guard !hasChosenKind else { return }
        options.kind = EventKind.suggested(by: eventName) ?? usualKind
    }

    /// Você mudou alguma coisa nas opções (o tipo e o modo ficam na primeira tela).
    public var hasOwnOptions: Bool {
        var standard = EventOptions(profile: profile)
        (standard.kind, standard.choosesFirst) = (options.kind, options.choosesFirst)
        return options != standard
    }

    /// O tipo usado da última vez.
    public var usualKind: EventKind = .service { didSet { suggestKind() } }

    public mutating func setDate(_ date: Date) {
        eventDate = date
        suggestName()
    }

    /// Acrescenta as fotos a um evento que já existe (nil = evento novo).
    public mutating func add(to event: ImportSession?) {
        target = event
    }

    /// O cartão foi lido: sugere a data, o nome e, se ele ainda tem fotos de um
    /// evento importado há pouco, continuar nesse evento (a segunda metade do culto).
    public mutating func read(_ contents: SourceContents, events: [ImportSession], now: Date = Date()) {
        self.contents = contents
        if let date = contents.eventDate { eventDate = date }
        namesLanguage = events.namesLanguage
        suggestName()
        if request.isCard, contents.newPhotos > 0, let recent = contents.imported.first, now.timeIntervalSince(recent.importedAt) < 12 * 3600 {
            target = events.first { $0.folderPath == recent.folderPath }
        }
    }

    private mutating func suggestName() {
        let isUntouched = eventName.isEmpty || eventName == suggestedName
        suggestedName = request.isCard ? EventNaming.suggestedName(prefix: profile.eventNamePrefix, date: eventDate, language: namesLanguage) : request.title
        if isUntouched { eventName = suggestedName }
    }

    // MARK: - O que vai acontecer

    /// As já importadas ficam de fora? (Num evento que já existe, sempre.)
    public var skips: Bool { copies && (skipsImported || target != nil) }

    /// Quantas fotos entram (nil = ainda lendo).
    public var photos: Int? { contents.map { skips ? $0.newPhotos : $0.photos } }

    /// Quanto vai ser copiado (0 = nada: o evento é a própria pasta).
    public var bytesToCopy: Int64? { contents.map { copies ? (skips ? $0.newBytes : $0.bytes) : 0 } }

    public var name: String {
        let trimmed = eventName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? (suggestedName.isEmpty ? request.title : suggestedName) : trimmed
    }

    public var title: String {
        guard let photos, let contents else { return tr("Lendo \(request.title)…") }
        if photos > 0 { return tr("Importar \(Format.photos(photos))") }
        return contents.photos == 0 ? tr("Nenhuma foto RAW") : tr("Nenhuma foto nova")
    }

    /// Uma linha embaixo do título: de onde vem, quanto ocupa e se cabe.
    public func detail(freeSpace: Int64?) -> String {
        guard let photos, let bytesToCopy, let contents else { return tr("Vendo o que ainda não foi importado") }
        guard photos > 0 else {
            if contents.photos == 0 { return tr("\(request.title) não tem fotos RAW (CR2, CR3 e outras).") }
            let events = contents.imported.map(\.eventName).filter { !$0.isEmpty }.joined(separator: ", ")
            guard contents.photos > 1 else {
                return events.isEmpty ? tr("A foto de \(request.title) já foi importada.") : tr("A foto de \(request.title) já foi importada em \(events).")
            }
            let photos = Format.photos(contents.photos)
            return events.isEmpty ? tr("As \(photos) de \(request.title) já foram importadas.") : tr("As \(photos) de \(request.title) já foram importadas em \(events).")
        }
        guard bytesToCopy > 0 else { return tr("\(request.title) · as fotos ficam onde estão") }
        let size = Format.size(bytesToCopy)
        switch CopySpace.check(needed: bytesToCopy, available: freeSpace) {
        case .fits:
            guard let freeSpace else { return "\(request.title) · \(size)" }
            return tr("\(request.title) · \(size) · cabe neste Mac (\(Format.size(freeSpace)) livres)")
        case let .tight(remaining): return tr("\(request.title) · \(size) · cabe, mas sobram só \(Format.size(remaining))")
        case let .missing(bytes): return tr("\(request.title) · \(size) · não cabe: libere mais \(Format.size(bytes))")
        }
    }

    public func space(freeSpace: Int64?) -> CopySpace {
        CopySpace.check(needed: bytesToCopy ?? 0, available: freeSpace)
    }

    public func canStart(freeSpace: Int64?) -> Bool {
        guard let photos, photos > 0 else { return false }
        if case .missing = space(freeSpace: freeSpace) { return false }
        return true
    }

    /// O que este evento tem de diferente do perfil ("Como no perfil" = nada).
    public var optionsSummary: String {
        var parts: [String] = []
        if options.culling.enabled != profile.culling.enabled { parts.append(options.culling.enabled ? tr("com seleção") : tr("sem seleção")) }
        if options.editingEnabled != profile.editing.enabled { parts.append(options.editingEnabled ? tr("com pré-edição") : tr("sem pré-edição")) }
        if options.editingEnabled {
            if let style = profile.styleBook.styles.first(where: { $0.id == options.styleOverride }) { parts.append(tr("estilo \(style.name)")) }
            parts += EditingDefaults(intensity: options.intensity, cropping: options.cropping, allowMonochrome: options.allowMonochrome)
                .differences(from: EditingDefaults(profile.editing))
        }
        if options.culling.enabled {
            parts += options.culling.differences(from: profile.culling)
        }
        if let size = options.previewSize, size != options.kind.previewSize { parts.append(tr("prévia \(size.label.lowercased())")) }
        if options.quickAnalysis { parts.append(tr("análise rápida")) }
        guard let first = parts.first else { return tr("Como no perfil") }
        let shown = [first.prefix(1).uppercased() + first.dropFirst()] + parts.dropFirst().prefix(1)
        let hidden = parts.count - shown.count
        let text = shown.joined(separator: " · ")
        return hidden > 0 ? tr("\(text) e mais \(hidden)") : text
    }

    /// Tira as mudanças deste evento.
    public mutating func resetOptions() {
        let old = options
        options = EventOptions(profile: profile)
        (options.kind, options.choosesFirst) = (old.kind, old.choosesFirst)
    }

    /// O pedido pronto para o app.
    /// - Parameters:
    ///   - folder: a pasta do evento novo.
    ///   - event: juntar a um evento que já existe (além do escolhido na tela).
    public func order(folder: URL, exportRoot: URL?, joining event: UUID? = nil) -> ImportOrder {
        ImportOrder(
            source: request.source,
            volume: request.volume,
            copies: copies,
            skipsImported: skips || event != nil,
            ejects: ejects && request.isCard,
            appendTo: target?.id ?? event,
            eventName: name,
            eventDate: eventDate,
            folder: folder,
            profileID: profile.id,
            options: options,
            exportRoot: createsExportFolder ? exportRoot : nil,
            keepDownloaded: keepsDownloaded
        )
    }
}

public extension AppModel {
    /// A tela de importação com tudo sugerido.
    func draft(for request: ImportRequest) -> ImportDraft? {
        guard let profile = currentProfile else { return nil }
        var draft = ImportDraft(request: request, profile: profile, quickAnalysis: preferences.quickAnalysis)
        draft.createsExportFolder = preferences.createExportFolder && preferences.exportRootPath != nil
        draft.ejects = preferences.ejectAfterImport
        draft.keepsDownloaded = preferences.keepDownloaded
        draft.options.choosesFirst = preferences.choosesFirst
        if let kind = EventKind(rawValue: preferences.eventKind), kind != .wedding { draft.usualKind = kind }
        return draft
    }

    /// Começa a importação com o que foi escolhido e guarda o que vale para a
    /// próxima (onde exportar e se solta o cartão).
    @discardableResult
    func startImport(_ draft: ImportDraft, folder: URL, joining event: UUID? = nil) -> UUID? {
        preferences.createExportFolder = draft.createsExportFolder
        if draft.target == nil {
            preferences.choosesFirst = draft.options.choosesFirst
            preferences.eventKind = draft.options.kind.rawValue
        }
        if draft.request.isCard { preferences.ejectAfterImport = draft.ejects }
        return startImport(draft.order(folder: folder, exportRoot: preferences.exportRoot, joining: event))
    }
}

public extension Sequence where Element == ImportSession {
    /// O idioma do evento mais novo que diz o dia no nome; sem nenhum, o do app.
    var namesLanguage: AppLanguage {
        sorted { $0.eventDate > $1.eventDate }.lazy.compactMap { EventNaming.language(of: $0.eventName) }.first ?? .current
    }
}
