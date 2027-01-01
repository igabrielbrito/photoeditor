import Foundation
import PhotoEditorCore

/// Um cartão de câmera conectado.
public struct CameraCard: Identifiable, Equatable, Sendable {
    public var volume: URL
    public var name: String
    /// nil = ainda lendo.
    public var contents: SourceContents?

    public init(volume: URL, name: String, contents: SourceContents? = nil) {
        self.volume = volume
        self.name = name
        self.contents = contents
    }

    public var id: String { volume.path }
    public var dcim: URL { volume.appendingPathComponent("DCIM", isDirectory: true) }
}

/// O que muda num evento em relação ao perfil. Todo evento novo começa igual
/// ao perfil: a escolha feita num evento não passa para o próximo.
public struct EventOptions: Equatable, Sendable {
    /// nil = o estilo de cada câmera.
    public var styleOverride: UUID?
    /// Seleção (ligada ou não, foco, regras).
    public var culling: CullingSettings
    public var editingEnabled: Bool
    public var intensity: StyleIntensity
    public var cropping: CroppingMode
    /// false = nenhuma foto do evento em preto e branco.
    public var allowMonochrome: Bool
    /// Análise rápida (pula a pose, o contorno das pessoas e a nota estética).
    public var quickAnalysis: Bool
    public var kind: EventKind = .service
    /// nil = o do tipo de evento.
    public var previewSize: PreviewSize?
    /// Escolher primeiro e editar só as escolhidas.
    public var choosesFirst = false

    public init(profile: Profile, quickAnalysis: Bool = false) {
        styleOverride = nil
        culling = profile.culling
        editingEnabled = profile.editing.enabled
        intensity = profile.editing.intensity
        cropping = profile.editing.cropping
        allowMonochrome = profile.editing.allowMonochrome
        self.quickAnalysis = quickAnalysis
    }

    /// Guarda as escolhas no evento (só o que é diferente do perfil).
    func apply(to session: inout ImportSession, profile: Profile) {
        session.styleOverride = styleOverride.flatMap { id in profile.styleBook.styles.contains { $0.id == id } ? id : nil }
        var rules = culling
        rules.enabled = profile.culling.enabled
        session.cullingOverride = rules == profile.culling ? nil : rules
        // Sem pré-seleção não há o que escolher primeiro.
        session.cullingEnabled = culling.enabled || choosesFirst
        session.editingEnabled = editingEnabled
        session.intensity = intensity == .full ? nil : intensity
        session.cropping = cropping == profile.editing.cropping ? nil : cropping
        session.allowMonochrome = allowMonochrome ? nil : false
        session.quickAnalysis = quickAnalysis ? true : nil
        session.kind = kind
        session.previewSize = previewSize == kind.previewSize ? nil : previewSize
        session.choosesFirst = choosesFirst ? true : nil
    }
}

/// Uma importação pedida na tela.
public struct ImportOrder: Sendable {
    /// Pasta de onde vêm as fotos (DCIM do cartão ou uma pasta qualquer).
    public var source: URL
    public var volume: URL?
    /// Copia para a pasta do evento. false = o evento é a própria pasta (nunca num cartão).
    public var copies: Bool
    public var skipsImported: Bool
    /// Solta o cartão assim que a cópia estiver conferida.
    public var ejects: Bool
    /// Acrescenta as fotos a um evento que já existe.
    public var appendTo: UUID?

    // Só para um evento novo
    public var eventName: String
    public var eventDate: Date
    /// Pasta do evento novo.
    public var folder: URL
    public var profileID: UUID
    public var options: EventOptions
    /// Onde criar a pasta de exportação (nil = não cria).
    public var exportRoot: URL?
    /// Manter as fotos neste Mac (pasta no iCloud Drive).
    public var keepDownloaded: Bool

    public init(source: URL, volume: URL? = nil, copies: Bool = true, skipsImported: Bool = true, ejects: Bool = false, appendTo: UUID? = nil, eventName: String, eventDate: Date, folder: URL, profileID: UUID, options: EventOptions, exportRoot: URL? = nil, keepDownloaded: Bool = false) {
        self.source = source
        self.volume = volume
        self.copies = copies
        self.skipsImported = skipsImported
        self.ejects = ejects
        self.appendTo = appendTo
        self.eventName = eventName
        self.eventDate = eventDate
        self.folder = folder
        self.profileID = profileID
        self.options = options
        self.exportRoot = exportRoot
        self.keepDownloaded = keepDownloaded
    }
}
