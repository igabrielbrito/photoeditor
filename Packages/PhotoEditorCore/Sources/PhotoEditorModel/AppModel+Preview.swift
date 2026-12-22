import Foundation
import PhotoEditorCore

public extension AppModel {
    /// Como a foto fica com a edição que está ao lado dela: a do app ou, se
    /// você já mexeu nela no Lightroom, a sua. nil = foto sem edição.
    ///
    /// Só é calculada quando você pede: a revisão nunca espera por ela.
    func editPreview(of photo: SessionPhoto, in id: UUID) async -> EditPreview? {
        guard let session = session(id) else { return nil }
        let file = Sidecar.sidecarURL(for: session.folderURL.appendingPathComponent(photo.id))
        let isYours = lightroomEdited[id]?.contains(photo.id) == true
        return await Task.detached(priority: .userInitiated) { () -> EditPreview? in
            var settings = photo.plan?.settings ?? .empty
            if isYours || settings.isEmpty, let text = try? String(contentsOf: file, encoding: .utf8), let written = try? Sidecar.parse(text) {
                settings = written.settings
            }
            return settings.isEmpty ? nil : EditPreview(settings, photo: photo.analysis)
        }.value
    }
}
