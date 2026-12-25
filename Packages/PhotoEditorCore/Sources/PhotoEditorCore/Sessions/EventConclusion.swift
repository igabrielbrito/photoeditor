import Foundation

/// O evento foi concluído: o que está nele fica guardado, e para mudar alguma
/// coisa o app pergunta antes. Dá para voltar a editar, concluir de novo e
/// trazer de volta qualquer versão guardada.
public struct EventConclusion: Equatable, Sendable {
    /// Uma versão guardada, com os números dela (as fotos ficam em outro arquivo).
    public struct Version: Identifiable, Equatable, Sendable {
        public var id: UUID
        public var date: Date
        public var photos: Int
        public var kept: Int
        public var highlights: Int

        public init(id: UUID = UUID(), date: Date = Date(), photos: Int = 0, kept: Int = 0, highlights: Int = 0) {
            self.id = id
            self.date = date
            self.photos = photos
            self.kept = kept
            self.highlights = highlights
        }

        public init(of summary: EventSummary, date: Date = Date()) {
            self.init(date: date, photos: summary.photos, kept: summary.kept, highlights: summary.highlights)
        }
    }

    /// Quantas versões o app guarda de cada evento.
    public static let maximumVersions = 10

    /// Da mais antiga para a mais nova.
    public private(set) var versions: [Version]
    /// A versão em que o evento foi fechado pela última vez.
    public private(set) var currentID: UUID?
    /// Quando você voltou a editar (nil = o evento está fechado).
    public private(set) var reopenedAt: Date?

    public init(versions: [Version] = [], currentID: UUID? = nil, reopenedAt: Date? = nil) {
        self.versions = versions
        self.currentID = currentID ?? versions.last?.id
        self.reopenedAt = reopenedAt
    }

    /// A versão em que o evento está fechado (ou estava, quando você voltou a editar).
    public var current: Version? { currentID.flatMap(version) ?? versions.last }
    /// Nada muda sem você confirmar.
    public var isLocked: Bool { reopenedAt == nil && current != nil }

    public func version(_ id: UUID) -> Version? { versions.first { $0.id == id } }

    /// Conclui (de novo). Devolve as versões que deixaram de caber.
    public mutating func add(_ version: Version) -> [Version] {
        versions.append(version)
        close(at: version.id)
        let old = versions.dropLast(Self.maximumVersions)
        versions = Array(versions.suffix(Self.maximumVersions))
        return Array(old)
    }

    /// Você voltou a editar.
    public mutating func reopen(at date: Date = Date()) { reopenedAt = date }

    /// O evento está igual a esta versão, e fechado.
    public mutating func close(at id: UUID) {
        currentID = id
        reopenedAt = nil
    }

    /// Fechado em qual versão, ou aberto de novo desde quando.
    public struct State: Equatable, Sendable {
        var currentID: UUID?
        var reopenedAt: Date?
        public var isOpen: Bool { reopenedAt != nil }
    }

    /// Trocar o estado não mexe nas versões guardadas.
    public var state: State {
        get { State(currentID: currentID, reopenedAt: reopenedAt) }
        set { (currentID, reopenedAt) = (newValue.currentID, newValue.reopenedAt) }
    }
}

extension EventConclusion.Version: Codable {
    enum CodingKeys: String, CodingKey { case id, date, photos, kept, highlights }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decode(UUID.self, forKey: .id),
            date: try c.decode(Date.self, forKey: .date),
            photos: c.value(.photos, or: 0),
            kept: c.value(.kept, or: 0),
            highlights: c.value(.highlights, or: 0)
        )
    }
}

extension EventConclusion: Codable {
    enum CodingKeys: String, CodingKey { case versions, currentID, reopenedAt }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(versions: c.items(.versions) ?? [], currentID: c.optional(.currentID), reopenedAt: c.optional(.reopenedAt))
    }
}

public extension ImportSession {
    /// O evento foi concluído e está fechado para mudanças.
    var isConcluded: Bool { conclusion?.isLocked == true }

    /// O evento foi concluído alguma vez, e você voltou a editar.
    var isReopened: Bool { conclusion.map { !$0.isLocked && $0.current != nil } ?? false }

    /// Tudo o que você e o app escolheram neste evento agora: serve para
    /// guardar e para voltar (a análise e o que está nos XMP ficam de fora).
    var wholeVersion: EventVersion { EventVersion(choices: EventChoices(self), photos: photos, isWhole: true) }
}

/// O arquivo de uma versão concluída.
struct ConcludedFile: Codable {
    /// O evento sem as fotos: os ajustes, os relógios e os nomes.
    var event: ImportSession
    var choices: [String: PhotoChoice]
    var work: WorkChunk
    /// Para os formatos que vierem depois.
    var format = 1

    init(_ session: ImportSession) {
        var light = session.withoutPhotos
        light.conclusion = nil
        light.pending = nil
        event = light
        choices = [:]
        for photo in session.photos { if let choice = PhotoChoice(photo) { choices[photo.id] = choice } }
        // O que está nos XMP é do momento: não faz parte da versão.
        work = WorkChunk(session.photos.map { photo in
            var photo = photo
            photo.written = nil
            photo.alternativeWritten = nil
            photo.writtenSidecarHash = nil
            photo.alternativeSidecarHash = nil
            photo.error = nil
            photo.needsAnalysis = nil
            return photo
        })
    }

    var version: EventVersion {
        let photos = work.photos.map { packed in
            var photo = SessionPhoto(id: packed.id)
            packed.apply(to: &photo, table: work.table)
            choices[packed.id]?.apply(to: &photo)
            return photo
        }
        return EventVersion(choices: EventChoices(event), photos: photos, isWhole: true)
    }

    enum CodingKeys: String, CodingKey { case event, choices, work, format }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        event = try c.decode(ImportSession.self, forKey: .event)
        choices = try c.decode([String: Lossy<PhotoChoice>].self, forKey: .choices).compactMapValues(\.value)
        work = try c.decode(WorkChunk.self, forKey: .work)
        format = c.value(.format, or: 1)
    }
}
