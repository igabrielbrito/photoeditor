import Foundation
import PhotoEditorCore

/// O que o app ocupa e guarda neste Mac (mostrado em Ajustes).
public struct StorageInfo: Equatable, Sendable {
    /// Cópias de segurança dos perfis, da mais nova para a mais antiga.
    public var backups: [DataSafety.Backup] = []
    public var backupBytes: Int64 = 0

    public init() {}
}

public extension AppModel {
    // MARK: - Exportar e restaurar

    /// Copia para uma pasta tudo o que o app aprendeu com você: perfis,
    /// presets, exemplos e revisões. Não leva fotos.
    func exportData(to folder: URL) {
        let safety = safety, name = "\(place.name) \(Self.day.string(from: Date()))"
        Task { [weak self] in
            let target = Self.free(folder.appendingPathComponent(name, isDirectory: true))
            let error = await Disk.run { () -> String? in
                do { try safety.export(to: target) } catch { return error.localizedDescription }
                return nil
            }
            if let error {
                self?.alert = AppAlert(title: tr("Não foi possível exportar"), message: error)
            } else {
                self?.alert = AppAlert(title: tr("Exportado"), message: tr("Os seus perfis, com presets, exemplos e revisões, estão em “\(target.lastPathComponent)”."))
            }
        }
    }

    /// Perfis que há numa cópia (automática ou exportada).
    func profiles(in backup: URL) async -> [Profile] {
        let safety = safety
        return await Disk.run { safety.profiles(in: backup) }
    }

    /// Traz de volta os perfis de uma cópia. Os de agora vão para uma cópia antes.
    func restoreProfiles(from backup: URL) {
        guard learning == nil, training == nil else {
            alert = AppAlert(title: tr("O app está aprendendo"), message: tr("Espere terminar para restaurar uma cópia."))
            return
        }
        let safety = safety, store = profileStore
        Task { [weak self] in
            let outcome = await Disk.run { Result { try safety.restoreProfiles(from: backup) } }
            guard let self else { return }
            switch outcome {
            case let .failure(error):
                self.alert = AppAlert(title: tr("Não foi possível restaurar"), message: error.localizedDescription)
            case let .success(found) where found.isEmpty:
                self.alert = AppAlert(title: tr("Não é uma cópia do app"), message: tr("Escolha uma pasta exportada em Ajustes ou uma das cópias automáticas."))
            case let .success(found):
                store.releaseCaches()
                self.profiles = await Disk.run { store.loadAll() }
                for profile in self.profiles { self.loadKnowledge(of: profile.id) }
                Task { await self.profilesCameBack(found.map(\.id)) }
                self.alert = AppAlert(title: tr("Cópia restaurada"), message: found.count == 1 ? tr("O perfil “\(found[0].name)” voltou ao que era.") : tr("\(found.count) perfis voltaram ao que eram."))
            }
        }
    }

    func storageInfo() async -> StorageInfo {
        let safety = safety
        return await Disk.run {
            var info = StorageInfo()
            info.backups = safety.backups()
            info.backupBytes = Self.size(of: safety.backupsFolder)
            return info
        }
    }

    // MARK: - Diagnóstico

    /// Nome sugerido para o arquivo do diagnóstico.
    var diagnosticsName: String { tr("Diagnóstico \(place.name) \(Self.day.string(from: Date())).zip") }

    /// Junta o registro, as versões e os relatórios de travas num arquivo .zip.
    /// Não leva fotos, nomes de eventos nem de pessoas.
    func saveDiagnostics(to file: URL) {
        let text = diagnosticsText(), log = log, place = place, archive = tools.archive
        Task { [weak self] in
            let error = await Disk.run { () -> String? in
                let fileManager = FileManager.default
                let folder = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent(file.deletingPathExtension().lastPathComponent, isDirectory: true)
                defer { try? fileManager.removeItem(at: folder.deletingLastPathComponent()) }
                do {
                    try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
                    try text.write(to: folder.appendingPathComponent("Resumo.txt"), atomically: true, encoding: .utf8)
                    log.flush()
                    for item in (try? fileManager.contentsOfDirectory(at: place.logs, includingPropertiesForKeys: nil)) ?? [] {
                        try? fileManager.copyItem(at: item, to: folder.appendingPathComponent(item.lastPathComponent))
                    }
                    for item in Self.crashReports(in: place.crashReports) {
                        try? fileManager.copyItem(at: item, to: folder.appendingPathComponent(item.lastPathComponent))
                    }
                    if fileManager.fileExists(atPath: file.path) { try fileManager.removeItem(at: file) }
                    try archive(folder, file)
                    return nil
                } catch {
                    return error.localizedDescription
                }
            }
            if let error {
                self?.alert = AppAlert(title: tr("Não foi possível salvar o diagnóstico"), message: error)
            } else {
                self?.alert = AppAlert(title: tr("Diagnóstico salvo"), message: tr("O arquivo “\(file.lastPathComponent)” não leva fotos nem nomes. Nada foi enviado: mande para quem cuida do app."))
            }
        }
    }
}

extension AppModel {
    private nonisolated static var day: DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }

    /// Um nome que ainda não existe ("Nome", "Nome 2"...).
    private nonisolated static func free(_ url: URL) -> URL {
        var target = url, number = 2
        while FileManager.default.fileExists(atPath: target.path) {
            target = url.deletingLastPathComponent().appendingPathComponent("\(url.lastPathComponent) \(number)", isDirectory: true)
            number += 1
        }
        return target
    }

    nonisolated static func size(of folder: URL) -> Int64 {
        guard let items = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in items { total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
        return total
    }

    /// Relatórios de falha deste app, dos últimos 30 dias.
    nonisolated private static func crashReports(in folder: URL?) -> [URL] {
        guard let folder, let items = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return [] }
        return items.filter { url in
            guard url.lastPathComponent.hasPrefix("PhotoEditor"), ["ips", "crash", "hang", "spin"].contains(url.pathExtension.lowercased()) else { return false }
            let date = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
            return date.map { $0 > Date().addingTimeInterval(-30 * 86_400) } ?? false
        }
    }

    /// Versões e quantidades, sem nomes.
    func diagnosticsText() -> String {
        var lines = [
            "\(place.name) \(place.version) (\(place.build))",
            ProcessInfo.processInfo.operatingSystemVersionString,
            place.machine,
            "",
            "Espaço livre: \(tools.freeSpace(place.support).map(Format.size) ?? "?")",
            "Tomada: \(power.onAC ? "sim" : "não") · Modo de Pouca Energia: \(power.lowPowerMode ? "sim" : "não")",
            "Velocidade: \(analysisPlan.label) (\(analysisPlan.concurrency) por vez) · Animação: \(glowPolicy.label)",
            "Lightroom aberto: \(lightroomRunning ? "sim" : "não")",
            "",
            "Perfis: \(profiles.count)",
        ]
        for profile in profiles {
            let id = profile.id
            lines.append("- \(id.uuidString.prefix(4)): \(presets[id]?.count ?? 0) presets, \(exampleCounts[id] ?? 0) exemplos, seleção \(selectionModels[id] == nil ? "pelas regras" : "aprendida")")
        }
        lines += ["", "Eventos: \(sessions.count)"]
        for session in sessions {
            let summary = session.summary, timings = session.timings
            lines.append("- \(session.id.uuidString.prefix(4)): \(session.status.rawValue), \(summary.photos) fotos, \(summary.analyzed) analisadas, \(summary.waiting) na fila, \(summary.failed) com erro, \(summary.reviewed) revisadas, \(session.missingFiles?.count ?? 0) não copiadas")
            if let timings {
                lines.append("  cópia \(Int(timings.copySeconds)) s, análise \(Int(timings.analysisSeconds)) s (\(timings.analyzedPhotos) fotos), decisão \(Int(timings.decisionSeconds)) s, XMP \(Int(timings.writeSeconds)) s, \(timings.analysisMode ?? "?"), animação \(timings.animation ?? "?")")
            }
        }
        return lines.filter { !$0.isEmpty || true }.joined(separator: "\n") + "\n"
    }
}
