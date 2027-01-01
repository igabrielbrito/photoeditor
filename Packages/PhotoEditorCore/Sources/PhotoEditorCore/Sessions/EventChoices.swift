import Foundation

/// As escolhas de um evento que dá para desfazer (a análise e o que está no
/// disco ficam como estão).
public struct EventChoices: Equatable, Sendable {
    public var profileID: UUID
    public var profileSnapshot: Profile?
    public var cullingOverride: CullingSettings?
    public var cullingEnabled: Bool?
    public var editingEnabled: Bool?
    public var styleOverride: UUID?
    public var intensity: StyleIntensity?
    public var cropping: CroppingMode?
    public var allowMonochrome: Bool?
    public var output: OutputSettings?
    public var kind: EventKind?
    public var previewSize: PreviewSize?
    /// Os relógios das câmeras. (Quem fotografou com cada uma fica de fora: um
    /// nome que você deu não some com o ⌘Z de outra coisa.)
    public var clocks: [String: Double]

    public init(_ session: ImportSession) {
        profileID = session.profileID
        profileSnapshot = session.profileSnapshot
        cullingOverride = session.cullingOverride
        cullingEnabled = session.cullingEnabled
        editingEnabled = session.editingEnabled
        styleOverride = session.styleOverride
        intensity = session.intensity
        cropping = session.cropping
        allowMonochrome = session.allowMonochrome
        output = session.output
        kind = session.kind
        previewSize = session.previewSize
        clocks = session.clocks
    }
}

/// A sua decisão numa foto (manter, rejeitar, ou nenhuma).
public struct PhotoDecision: Equatable, Sendable, Identifiable {
    public var id: String
    public var override: Verdict?
    public var inBulk: Bool?
    public var highlight: Bool?

    public init(_ photo: SessionPhoto) {
        id = photo.id
        override = photo.override
        inBulk = photo.reviewedInBulk
        highlight = photo.highlight
    }

    public func apply(to photo: inout SessionPhoto) {
        photo.override = override
        photo.reviewedInBulk = inBulk
        photo.highlight = highlight
    }
}

/// Um destaque escolhido (ou tirado) por você.
public struct PhotoHighlight: Equatable, Sendable, Identifiable {
    public var id: String
    /// nil = o app decide.
    public var highlight: Bool?

    public init(_ photo: SessionPhoto) {
        id = photo.id
        highlight = photo.highlight
    }

    public func apply(to photo: inout SessionPhoto) { photo.highlight = highlight }
}

/// A versão da edição em uso numa foto.
public struct PhotoVersion: Equatable, Sendable, Identifiable {
    public var id: String
    /// nil = a primeira escolha do app.
    public var reason: EditAlternative.Reason?
    /// Qual delas (duas versões podem ter o mesmo motivo).
    public var alternative: String?

    public init(_ photo: SessionPhoto) {
        id = photo.id
        reason = photo.preferredVersion
        alternative = photo.plan?.current.id
    }

    /// Volta para esta versão, na edição como ela está agora.
    public func apply(to photo: inout SessionPhoto) {
        photo.preferredVersion = reason
        if let alternative, photo.plan?.useAlternative(alternative) == true { return }
        photo.plan?.useVersion(reason)
    }
}

public extension ImportSession {
    mutating func restore(_ choices: EventChoices) {
        profileID = choices.profileID
        profileSnapshot = choices.profileSnapshot
        cullingOverride = choices.cullingOverride
        cullingEnabled = choices.cullingEnabled
        editingEnabled = choices.editingEnabled
        styleOverride = choices.styleOverride
        intensity = choices.intensity
        cropping = choices.cropping
        allowMonochrome = choices.allowMonochrome
        output = choices.output
        kind = choices.kind
        previewSize = choices.previewSize
        if clocks != choices.clocks { setClocks(choices.clocks) }
    }

    /// Traz de volta a seleção automática e a edição que as fotos tinham (a
    /// análise, as suas decisões e o que foi gravado no XMP continuam os de
    /// agora). Devolve como elas estavam, para refazer.
    /// - Parameters:
    ///   - edited: as que ficam mantidas ou rejeitadas como estão (ver `edited(among:)`).
    ///   - isWhole: volta também o que você decidiu em cada foto.
    @discardableResult
    mutating func restore(_ old: [SessionPhoto], keeping edited: Set<String> = [], isWhole: Bool = false) -> [SessionPhoto] {
        let versions = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return editPhotos(Set(versions.keys)) { photo in
            guard let version = versions[photo.id] else { return }
            if isWhole {
                // As estrelas que você deu no Lightroom continuam no arquivo: se
                // dizem o mesmo que a versão, continuam sendo decisão sua.
                if photo.written?.hasYourStars != true || photo.override != version.verdict {
                    photo.override = version.override
                    photo.reviewedInBulk = version.reviewedInBulk
                }
                photo.highlight = version.highlight
                // Uma foto analisada depois não perde a decisão que já tem.
                if version.decision != nil || photo.analysis == nil { photo.decision = version.decision }
                guard version.plan != nil || photo.analysis == nil else { return }
            } else {
                photo.takeDecision(from: version, keepingSide: edited.contains(photo.id))
            }
            photo.plan = version.plan
            photo.preferredVersion = version.preferredVersion
        }
    }

    /// Os XMP que você tinha editado no Lightroom voltaram ao que eram: volta
    /// também o que o app sabia sobre eles (senão a nota do arquivo pareceria
    /// uma mudança sua de agora).
    mutating func restoreSidecarRecords(of ids: Set<String>, from old: [SessionPhoto]) {
        let versions = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        editPhotos(ids) { photo in
            guard let version = versions[photo.id] else { return }
            photo.written = version.written
            photo.writtenSidecarHash = version.writtenSidecarHash
        }
    }

    /// As fotos em que a seleção automática ou a edição mudou desde a cópia: o
    /// que guardar para desfazer.
    func versions(changedSince before: [SessionPhoto]) -> [SessionPhoto] {
        let now = Dictionary(photos.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return before.filter { old in
            guard let photo = now[old.id] else { return false }
            return photo.decision != old.decision || photo.preferredVersion != old.preferredVersion || photo.plan != old.plan
        }
    }
}

/// Um evento como estava antes de uma ação sua: o que o ⌘Z traz de volta.
public struct EventVersion: Sendable, Equatable {
    /// O que fazer com os XMP que você tinha editado no Lightroom e mandou o app trocar.
    public enum Edits: Sendable, Equatable {
        /// Desfazer: os arquivos de antes estão guardados nessa pasta.
        case restore(Set<String>, from: URL)
        /// Refazer: trocar de novo.
        case replace(Set<String>)
    }

    public var choices: EventChoices
    /// Só as fotos que mudaram.
    public var photos: [SessionPhoto]
    public var edits: Edits?
    /// Traz de volta também o que você decidiu em cada foto (uma versão concluída).
    public var isWhole: Bool
    /// O evento também fecha (ou abre) como estava (nil = continua como está).
    public var conclusion: EventConclusion.State?

    public init(choices: EventChoices, photos: [SessionPhoto], edits: Edits? = nil, isWhole: Bool = false, conclusion: EventConclusion.State? = nil) {
        self.choices = choices
        self.photos = photos
        self.edits = edits
        self.isWhole = isWhole
        self.conclusion = conclusion
    }

    /// Dois passos seguidos viram um: vale o mais antigo de cada foto.
    public func merged(with newer: EventVersion) -> EventVersion {
        let known = Set(photos.map(\.id))
        var result = self
        result.photos += newer.photos.filter { !known.contains($0.id) }
        if result.edits == nil { result.edits = newer.edits }
        return result
    }
}

public extension ImportSession {
    /// O evento volta ao que era. Devolve como ele estava, para refazer.
    mutating func apply(_ version: EventVersion, keeping edited: Set<String> = []) -> EventVersion {
        var inverse = EventVersion(choices: EventChoices(self), photos: [], isWhole: version.isWhole)
        if let state = version.conclusion {
            inverse.conclusion = conclusion?.state
            conclusion?.state = state
        }
        restore(version.choices)
        inverse.photos = restore(version.photos, keeping: edited, isWhole: version.isWhole)
        return inverse
    }
}
