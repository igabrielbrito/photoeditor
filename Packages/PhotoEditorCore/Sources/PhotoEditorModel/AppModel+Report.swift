import Foundation
import PhotoEditorCore

public extension AppModel {
    // MARK: - Relatório

    /// O relatório do evento, com as suas edições do Lightroom.
    func report(of id: UUID) async -> EventReport? {
        guard await loadPhotos(of: id), let session = session(id) else { return nil }
        let photos = session.photos, edited = lightroomEdited[id] ?? []
        return await Task.detached(priority: .userInitiated) { EventReport(photos, edited: edited) }.value
    }

    /// Quanto cada fotógrafo teve de aproveitado em todos os eventos da lista.
    var photographerTotals: [PhotographerTotal] {
        PhotographerTotal.sum(sessions) { camera, session in photographer(camera, in: session) }
    }

    /// Eventos salvos por uma versão antiga, sem as contagens de cada câmera.
    var eventsWithoutCameraResults: [UUID] { sessions.filter { $0.summary.lacksCameraResults }.map(\.id) }

    /// Conta o que falta, um evento por vez.
    func countCameraResults() async {
        for id in eventsWithoutCameraResults {
            guard !Task.isCancelled else { return }
            guard await loadPhotos(of: id) else { continue }
            // Abrir o evento já conta de novo; aqui a conta é salva.
            saveLater(id)
            releaseUnused()
        }
    }
}
