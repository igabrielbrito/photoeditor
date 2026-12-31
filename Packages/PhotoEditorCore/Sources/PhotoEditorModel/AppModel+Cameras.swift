import Foundation
import PhotoEditorCore

public extension AppModel {
    // MARK: - Quem fotografou

    /// O nome de quem fotografou com uma câmera neste evento: o que você deu
    /// (aqui ou, sem isso, da última vez), o dono gravado nela, ou o modelo.
    func photographer(_ camera: CameraIdentity, in session: ImportSession) -> String {
        if let key = camera.primaryKey {
            if let name = session.photographers[key] ?? preferences.photographers[key] { return name }
        }
        return Self.cameraName(camera, among: session.summary.cameras.map(\.identity))
    }

    /// Dá um nome a quem fotografou com esta câmera. Vale neste evento e nos
    /// próximos com ela; os de antes continuam com o nome que tinham.
    func setPhotographer(_ name: String, for camera: CameraIdentity, in id: UUID) {
        guard let key = camera.primaryKey, session(id) != nil else { return }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let old = preferences.photographers[key]
        guard session(id)?.photographers[key] ?? old ?? "" != name else { return }
        if let old, old != name {
            for event in sessions where event.id != id && event.photographers[key] == nil && event.summary.cameras.contains(where: { $0.id == key }) {
                update(event.id) { $0.photographers[key] = old }
            }
        }
        update(id) { $0.photographers[key] = name.isEmpty ? nil : name }
        preferences.photographers[key] = name.isEmpty ? nil : name
    }

    /// "Gabriel" (o dono gravado na câmera), "Canon EOS 6D" ou, com duas do
    /// mesmo modelo, "Canon EOS 6D (…1234)".
    static func cameraName(_ camera: CameraIdentity, among others: [CameraIdentity]) -> String {
        if let owner = camera.owner?.trimmingCharacters(in: .whitespacesAndNewlines), !owner.isEmpty { return owner }
        guard let model = camera.model else { return tr("Câmera sem nome") }
        let name = CameraNames.displayName(model)
        guard others.contains(where: { $0.primaryKey != camera.primaryKey && $0.model == model }), let serial = camera.serial else { return name }
        return "\(name) (…\(serial.suffix(4)))"
    }

    // MARK: - Relógios

    /// Acerta os relógios das câmeras do evento (segundos a somar à hora de cada uma).
    func setClocks(_ clocks: [String: Double], in id: UUID) {
        guard canEdit(id, orThen: { [weak self] in self?.setClocks(clocks, in: id) }) else { return }
        guard let session = session(id), session.isLoaded else { return }
        let before = session.clocks
        guard before != clocks.filter({ $0.value != 0 }) else { return }
        applyClocks(clocks, to: id)
        record(UndoStep(name: tr("Acertar Relógios"), event: id, change: .clocks(before)))
    }

    /// Compara as fotos de duas câmeras do evento e diz quanto o relógio de uma
    /// está diferente do da outra (nil = as fotos não dizem com segurança).
    func suggestClock(for camera: String, reference: String, in id: UUID) async -> ClockMatcher.Suggestion? {
        guard await loadPhotos(of: id), let session = session(id) else { return nil }
        let photos = session.photos
        let work = Task.detached(priority: .userInitiated) { () -> ClockMatcher.Suggestion? in
            var groups: [String: [PhotoAnalysis]] = [:]
            // Com a hora gravada em cada câmera: a sugestão é sempre em relação a ela.
            for analysis in photos.compactMap(\.analysis) { groups[analysis.camera.primaryKey ?? "?", default: []].append(analysis) }
            return ClockMatcher.suggest(reference: groups[reference] ?? [], other: groups[camera] ?? [])
        }
        return await work.value
    }
}

extension AppModel {
    /// Muda os relógios e a ordem das fotos. A seleção não muda: o app compara
    /// as fotos de cada câmera entre elas.
    func applyClocks(_ clocks: [String: Double], to id: UUID) {
        update(id) { event in
            event.setClocks(clocks)
            event.acceptsClocks = true
            event.lastActivityAt = Date()
        }
    }
}
