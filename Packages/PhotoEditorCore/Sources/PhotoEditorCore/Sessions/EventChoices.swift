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
    }

    /// Traz de volta a decisão e a edição que as fotos tinham (a análise e o
    /// que foi gravado no XMP continuam os de agora). Devolve como elas
    /// estavam, para refazer.
    @discardableResult
    mutating func restore(_ old: [SessionPhoto]) -> [SessionPhoto] {
        let versions = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return editPhotos(Set(versions.keys)) { photo in
            guard let version = versions[photo.id] else { return }
            photo.decision = version.decision
            photo.plan = version.plan
            photo.override = version.override
            photo.reviewedInBulk = version.reviewedInBulk
            photo.preferredVersion = version.preferredVersion
        }
    }

    /// As fotos em que a decisão ou a edição mudou desde a cópia: o que
    /// guardar para desfazer.
    func versions(changedSince before: [SessionPhoto]) -> [SessionPhoto] {
        let now = Dictionary(photos.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return before.filter { old in
            guard let photo = now[old.id] else { return false }
            return photo.override != old.override || photo.decision != old.decision || photo.reviewedInBulk != old.reviewedInBulk
                || photo.preferredVersion != old.preferredVersion || photo.plan != old.plan
        }
    }
}
