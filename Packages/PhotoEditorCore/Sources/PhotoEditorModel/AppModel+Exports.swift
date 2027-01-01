import Foundation
import PhotoEditorCore

// Conferir uma pasta de exportação: achar as fotos que saíram mais de uma vez e
// mandar as repetidas para o Lixo.
public extension AppModel {
    /// Escolhe a pasta e já confere.
    func checkExports(in folder: URL) {
        preferences.exportCheckPath = folder.path
        exports = ExportReview(folder: folder)
        exportCache = [:]
        exportFailures = []
        selection = .exports
        checkExports()
    }

    /// Confere a pasta escolhida. Só lê o que é novo ou mudou desde a última vez.
    func checkExports() {
        guard !place.isDemo, let folder = preferences.exportCheckFolder else { return }
        exportWork?.cancel()
        exportWork = Task { await readExports(in: folder) }
    }

    func stopCheckingExports() {
        exportWork?.cancel()
        exportWork = nil
        exports = ExportReview()
        exportCache = [:]
        exportFailures = []
        preferences.exportCheckPath = nil
    }

    /// Manda para o Lixo as que estão marcadas. Uma foto só sai se outra igual a
    /// ela continua na pasta, e se ninguém mexeu no arquivo desde a conferência.
    func trashExports() async {
        guard let folder = exports.folder, exports.stage == .ready, !isTrashingExports else { return }
        let plan = exports.groups.compactMap { group -> (out: [ExportedPhoto], kept: [ExportedPhoto])? in
            let out = exports.leaving(group), paths = Set(out.map(\.path))
            return out.isEmpty ? nil : (out, group.photos.filter { !paths.contains($0.path) })
        }
        let wanted = plan.reduce(0) { $0 + $1.out.count }
        guard wanted > 0 else { return }
        isTrashingExports = true
        defer { isTrashingExports = false }
        let tools = tools
        let (moved, gone, failure) = await Disk.run { () -> ([TrashedExport], Int, String?) in
            var moved: [TrashedExport] = [], gone = 0, failure: String?
            guard !tools.isOnCard(folder) else { return ([], 0, nil) }
            func isThere(_ photo: ExportedPhoto) -> Bool { ExportFile(folder.file(photo.path), path: photo.path).map(photo.isSame) ?? false }
            for (out, kept) in plan {
                guard let stays = kept.first(where: isThere) else { continue }
                for photo in out where isThere(photo) {
                    let file = folder.file(photo.path)
                    do {
                        if let trashed = try tools.trash(file) { moved.append(TrashedExport(file: file, trashed: trashed, kept: folder.file(stays.path))) }
                        gone += 1
                    } catch {
                        failure = error.localizedDescription
                    }
                }
            }
            return (moved, gone, failure)
        }
        log.write("exportações: \(gone) de \(wanted) foram para o Lixo" + (failure.map { " (\($0))" } ?? ""))
        if !moved.isEmpty {
            record(UndoStep(name: moved.count == 1 ? tr("Mover 1 Foto para o Lixo") : tr("Mover \(Format.number(moved.count)) Fotos para o Lixo"), change: .returnExports(moved)))
        }
        if gone < wanted {
            let left = wanted - gone
            alert = AppAlert(
                title: left == 1 ? tr("1 foto continua na pasta") : tr("\(Format.photos(left)) continuam na pasta"),
                message: failure.map { tr("O macOS não deixou mover para o Lixo: \($0)") } ?? tr("Os arquivos mudaram desde a conferência. O app vai olhar a pasta de novo.")
            )
        }
        if gone > 0 { flashWorkGlow() }
        await refreshExports(removed: moved.count)
    }
}

extension AppModel {
    /// Olha a pasta de novo, depois de mexer nela.
    func refreshExports(removed: Int) async {
        exports.removed = removed
        checkExports()
        await exportWork?.value
    }

    /// Traz do Lixo as que ainda estão lá, sem passar por cima de nada.
    func returnExports(_ files: [TrashedExport]) async -> [TrashedExport] {
        let back = await Disk.run {
            files.filter { item in
                guard !FileManager.default.fileExists(atPath: item.file.path) else { return false }
                try? FileManager.default.createDirectory(at: item.file.deletingLastPathComponent(), withIntermediateDirectories: true)
                return (try? FileManager.default.moveItem(at: item.trashed, to: item.file)) != nil
            }
        }
        Task { await refreshExports(removed: 0) }
        return back
    }

    func trashAgain(_ files: [TrashedExport]) async -> [TrashedExport] {
        let tools = tools
        let moved = await Disk.run {
            files.compactMap { item -> TrashedExport? in
                guard FileManager.default.fileExists(atPath: item.kept.path), !tools.isOnCard(item.file), let trashed = try? tools.trash(item.file) else { return nil }
                return TrashedExport(file: item.file, trashed: trashed, kept: item.kept)
            }
        }
        Task { await refreshExports(removed: moved.count) }
        return moved
    }

    private enum Found: Sendable { case photo(ExportedPhoto), unreadable(ExportFile), stopped }

    private func readExports(in folder: URL) async {
        let tools = tools
        if exports.folder != folder { exports = ExportReview(folder: folder) }
        if exports.stage == .empty || exports.stage == .missing { exports.stage = .reading(done: 0, total: 0) }
        let cache = exportCache, failures = exportFailures
        let (isOnCard, files, onlyInCloud) = await Disk.run { () -> (Bool, [ExportFile]?, Int) in
            guard !tools.isOnCard(folder) else { return (true, nil, 0) }
            guard let all = ExportFile.list(folder) else { return (false, nil, 0) }
            let here = all.filter { cache[$0.path]?.isSame(as: $0) == true || !tools.isOnlyInCloud(folder.file($0.path)) }
            return (false, here, all.count - here.count)
        }
        guard !Task.isCancelled else { return }
        guard let files else {
            exports = ExportReview(folder: folder)
            exports.stage = isOnCard ? .onCard : .missing
            return
        }

        var ready: [String: ExportedPhoto] = [:], waiting: [ExportFile] = []
        for file in files where !failures.contains(file) {
            if let known = exportCache[file.path], known.isSame(as: file) { ready[file.path] = known } else { waiting.append(file) }
        }
        var unreadable = files.filter(failures.contains), done = 0
        if waiting.isEmpty, ready.count == cache.count, unreadable.count == failures.count, exports.onlyInCloud == onlyInCloud, exports.stage == .ready { return }

        let total = waiting.count
        if total > 0 {
            exports.removed = 0
            exports.stage = .reading(done: 0, total: total)
            await withTaskGroup(of: Found.self) { group in
                var rest = waiting[...]
                func next() {
                    guard let file = rest.popFirst() else { return }
                    group.addTask { await Self.read(file, in: folder, with: tools) }
                }
                for _ in 0..<max(2, min(8, ProcessInfo.processInfo.activeProcessorCount - 2)) { next() }
                while let found = await group.next() {
                    switch found {
                    case let .photo(photo): ready[photo.path] = photo
                    case let .unreadable(file): unreadable.append(file)
                    case .stopped: break
                    }
                    if Task.isCancelled { continue }
                    done += 1
                    if done % 8 == 0 || done == total { exports.stage = .reading(done: done, total: total) }
                    next()
                }
            }
        }
        // O que já foi lido vale para a próxima vez, mesmo parando no meio.
        if exports.folder == folder { exportCache.merge(ready) { _, new in new } }
        guard !Task.isCancelled else { return }
        exportCache = ready
        exportFailures = unreadable
        let photos = Array(ready.values)
        let groups = await Disk.run {
            ExportCheck.groups(photos) { FileManager.default.contentsEqual(atPath: folder.file($0.path).path, andPath: folder.file($1.path).path) }
        }
        guard !Task.isCancelled else { return }
        exports.show(groups)
        exports.photos = photos.count
        exports.onlyInCloud = onlyInCloud
        exports.unreadable = unreadable.count
        exports.stage = .ready
        log.write("exportações: \(photos.count) fotos (\(total) lidas agora), \(exports.copies.count) repetidas, \(exports.questions.count) para escolher")
    }

    private nonisolated static func read(_ file: ExportFile, in folder: URL, with tools: MacTools) async -> Found {
        let result = await HeavyWork.run(timeout: 60, quality: .userInitiated) { () -> Found in
            tools.readExport(folder.file(file.path)).map { .photo(ExportedPhoto(file, in: folder, reading: $0)) } ?? .unreadable(file)
        }
        switch result {
        case let .finished(found): return found
        case .timedOut: return .unreadable(file)
        case .cancelled: return .stopped
        }
    }
}
