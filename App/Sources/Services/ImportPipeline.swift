import Foundation
import PhotoEditorCore

/// Tudo o que foi escolhido no assistente de importação.
struct ImportConfiguration: Sendable {
    /// Pasta de onde vêm as fotos (DCIM do cartão ou uma pasta qualquer).
    var source: URL
    /// Volume do cartão, para ejetar no fim.
    var volume: URL?
    /// Copia para uma nova pasta de evento. Se falso, trabalha na própria pasta de origem.
    var copyToEventFolder: Bool
    var eventName: String
    var eventDate: Date
    var destinationRoot: URL
    var profile: Profile
    var cull: Bool
    var edit: Bool
    /// Onde criar a pasta de exportação (ex.: Google Drive). nil = não cria.
    var exportRoot: URL?
    var ejectWhenDone: Bool
    var skipPreviouslyImported: Bool
}

struct JobProgress: Equatable, Sendable {
    enum Phase: Equatable, Sendable {
        case scanning
        case copying
        case analyzing
        case writing
        case done
        case failed(String)
        case cancelled
    }

    var phase: Phase
    var completed = 0
    var total = 0
    var bytesDone: Int64 = 0
    var bytesTotal: Int64 = 0
    var phaseStartedAt = Date()

    var fraction: Double {
        if phase == .copying, bytesTotal > 0 { return Double(bytesDone) / Double(bytesTotal) }
        guard total > 0 else { return 0 }
        return Double(completed) / Double(total)
    }

    var isRunning: Bool {
        switch phase {
        case .scanning, .copying, .analyzing, .writing: return true
        default: return false
        }
    }

    /// Tempo restante estimado da fase atual.
    var remainingSeconds: Double? {
        let elapsed = Date().timeIntervalSince(phaseStartedAt)
        guard fraction > 0.03, elapsed > 3 else { return nil }
        return elapsed / fraction - elapsed
    }

    var title: String {
        switch phase {
        case .scanning: return "Procurando fotos…"
        case .copying: return "Copiando \(completed) de \(total)"
        case .analyzing: return "Analisando \(completed) de \(total)"
        case .writing: return "Gravando ajustes \(completed) de \(total)"
        case .done: return "Pronto"
        case let .failed(message): return message
        case .cancelled: return "Cancelado"
        }
    }
}

/// Executa uma importação completa: copiar → analisar → selecionar → pré-editar → gravar XMP.
struct ImportPipeline: Sendable {
    let configuration: ImportConfiguration
    let sessionID: UUID
    let presets: [LightroomPreset]
    let examples: [ExampleRecord]
    let progress: @Sendable (JobProgress) async -> Void
    let checkpoint: @Sendable (ImportSession) async -> Void

    func run() async throws -> ImportSession {
        let fileManager = FileManager.default
        let profile = configuration.profile
        await progress(JobProgress(phase: .scanning))

        // 1. Procurar fotos
        var files = ImportScanner.scan(configuration.source, extensions: profile.importing.extensions)
        if configuration.skipPreviouslyImported, configuration.copyToEventFolder {
            let ledger = ImportLedger.load(from: AppInfo.ledgerURL)
            let known = Set(ledger.previouslyImported(files).flatMap { $0.files.map(\.fingerprint) })
            files.removeAll { known.contains($0.fingerprint) }
        }
        guard !files.isEmpty else {
            throw PipelineError.noPhotos
        }

        // 2. Copiar (ou usar a pasta como está)
        let folder: URL
        var fileNames: [String] = []
        if configuration.copyToEventFolder {
            folder = configuration.destinationRoot.appendingPathComponent(
                EventNaming.folderName(eventName: configuration.eventName, date: configuration.eventDate),
                isDirectory: true
            )
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            let plan = ImportPlanner.plan(files: files, destinationFolder: folder, cameraTag: { file in
                guard profile.importing.resolveNameCollisionsWithCamera, let model = PhotoAnalyzer.cameraModel(of: file.url) else { return nil }
                return CameraNames.shortName(model)
            })
            fileNames += plan.alreadyPresent.map(\.fileName)

            var state = JobProgress(phase: .copying, total: plan.items.count, bytesTotal: plan.totalBytes)
            await progress(state)
            for item in plan.items {
                try Task.checkCancellation()
                try FileCopier.copyVerified(from: item.source.url, to: item.destination)
                fileNames.append(item.destination.lastPathComponent)
                state.completed += 1
                state.bytesDone += item.source.size
                await progress(state)
            }
            var ledger = ImportLedger.load(from: AppInfo.ledgerURL)
            ledger.record(files, eventName: configuration.eventName, folder: folder)
            try? ledger.save(to: AppInfo.ledgerURL)
        } else {
            folder = configuration.source
            fileNames = files.map { $0.url.path.replacingOccurrences(of: folder.path + "/", with: "") }
        }

        var session = ImportSession(
            id: sessionID,
            eventName: configuration.eventName,
            folderPath: folder.path,
            profileID: profile.id,
            eventDate: configuration.eventDate,
            status: .analyzing,
            photos: fileNames.map { SessionPhoto(id: $0) }
        )
        if let exportRoot = configuration.exportRoot {
            let exportFolder = exportRoot.appendingPathComponent(folder.lastPathComponent, isDirectory: true)
            if (try? fileManager.createDirectory(at: exportFolder, withIntermediateDirectories: true)) != nil {
                session.exportFolderPath = exportFolder.path
            }
        }
        await checkpoint(session)

        // 3. Analisar
        let analyzer = PhotoAnalyzer(thumbnailsFolder: AppInfo.thumbnailsDirectory(for: sessionID))
        var state = JobProgress(phase: .analyzing, total: session.photos.count)
        await progress(state)
        let progress = self.progress
        let total = session.photos.count
        let analyses = try await Self.analyzeAll(session.photos.map(\.id), in: folder, analyzer: analyzer) { done in
            await progress(JobProgress(phase: .analyzing, completed: done, total: total, phaseStartedAt: state.phaseStartedAt))
        }
        for index in session.photos.indices {
            guard let outcome = analyses[session.photos[index].id] else { continue }
            session.photos[index].analysis = outcome.analysis
            session.photos[index].error = outcome.error
        }

        // 4. Selecionar e pré-editar
        Self.decide(&session, profile: profile, cull: configuration.cull, edit: configuration.edit, presets: presets, examples: examples)

        // 5. Gravar os XMP
        state = JobProgress(phase: .writing, total: session.photos.count)
        await progress(state)
        Self.writeSidecars(&session, profile: profile) { done in
            state.completed = done
        }
        await progress(state)

        session.status = .ready
        await checkpoint(session)
        return session
    }

    enum PipelineError: LocalizedError {
        case noPhotos

        var errorDescription: String? {
            switch self {
            case .noPhotos: return "Nenhuma foto nova encontrada"
            }
        }
    }

    struct AnalysisOutcome: Sendable {
        var id: String
        var analysis: PhotoAnalysis?
        var error: String?
    }

    /// Analisa em paralelo, usando quase todos os núcleos do Mac.
    static func analyzeAll(_ ids: [String], in folder: URL, analyzer: PhotoAnalyzer, onProgress: (Int) async -> Void) async throws -> [String: AnalysisOutcome] {
        let width = max(2, ProcessInfo.processInfo.activeProcessorCount - 2)
        let work: @Sendable (String) async -> AnalysisOutcome = { id in
            do {
                let analysis = try await analyzer.analyze(folder.appendingPathComponent(id), id: id)
                return AnalysisOutcome(id: id, analysis: analysis, error: nil)
            } catch {
                return AnalysisOutcome(id: id, analysis: nil, error: error.localizedDescription)
            }
        }
        var results: [String: AnalysisOutcome] = [:]
        var pending = ids[...]
        try await withThrowingTaskGroup(of: AnalysisOutcome.self) { group in
            for _ in 0..<width {
                guard let id = pending.first else { break }
                pending = pending.dropFirst()
                group.addTask { await work(id) }
            }
            while let outcome = try await group.next() {
                try Task.checkCancellation()
                results[outcome.id] = outcome
                await onProgress(results.count)
                if let id = pending.first {
                    pending = pending.dropFirst()
                    group.addTask { await work(id) }
                }
            }
        }
        return results
    }

    // MARK: - Etapas reaproveitadas pela revisão

    static func decide(_ session: inout ImportSession, profile: Profile, cull: Bool, edit: Bool, presets: [LightroomPreset], examples: [ExampleRecord]) {
        let analyses = session.photos.compactMap(\.analysis)
        var culling = profile.culling
        culling.enabled = cull && profile.culling.enabled
        let decisions = CullingEngine.evaluate(analyses, settings: culling, output: profile.output)

        var editing = profile.editing
        editing.enabled = edit && profile.editing.enabled
        let planner = EditPlanner(presets: presets, examples: examples, settings: editing)
        let batch = BatchStats(photos: analyses)

        for index in session.photos.indices {
            guard let analysis = session.photos[index].analysis else { continue }
            session.photos[index].decision = decisions[analysis.id]
            session.photos[index].plan = planner.plan(for: analysis, batch: batch)
        }
    }

    /// Grava (ou regrava) os sidecars. Fotos que já foram editadas no
    /// Lightroom nunca são tocadas.
    @discardableResult
    static func writeSidecars(_ session: inout ImportSession, profile: Profile, only ids: Set<String>? = nil, onProgress: (Int) -> Void = { _ in }) -> Int {
        var written = 0
        var done = 0
        for index in session.photos.indices {
            let photo = session.photos[index]
            if let ids, !ids.contains(photo.id) { continue }
            done += 1
            onProgress(done)
            guard photo.analysis != nil else { continue }
            let sidecar = SidecarComposer.compose(
                decision: photo.effectiveDecision,
                plan: photo.plan,
                output: profile.output,
                creatorTool: AppInfo.creatorTool
            )
            let imageURL = session.folderURL.appendingPathComponent(photo.id)
            if case let .written(hash)? = try? SidecarWriter.write(sidecar, for: imageURL, previousHash: photo.writtenSidecarHash) {
                session.photos[index].writtenSidecarHash = hash
                written += 1
            }
        }
        return written
    }
}
