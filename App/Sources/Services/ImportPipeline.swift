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
    /// Acrescenta as fotos a um evento que já existe (culto importado em partes).
    var appendTo: ImportSession? = nil
    /// Só analisa o que falta num evento interrompido (não copia nada).
    var resumeOnly = false
    var analysis = AnalysisPlan(concurrency: 4, priority: .userInitiated, label: "Máxima")
    var animationLabel: String? = nil
    /// Estilo escolhido para esta importação (nil = o de cada câmera).
    var styleOverride: UUID? = nil
}

struct JobProgress: Equatable, Sendable {
    enum Phase: Equatable, Sendable {
        case scanning
        case copying
        case analyzing
        /// Segunda passada: foco das rajadas em resolução máxima.
        case refining
        case deciding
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
        if phase == .deciding { return 1 }
        guard total > 0 else { return 0 }
        return Double(completed) / Double(total)
    }

    var isRunning: Bool {
        switch phase {
        case .scanning, .copying, .analyzing, .refining, .deciding, .writing: return true
        default: return false
        }
    }

    /// Tempo restante estimado da fase atual.
    var remainingSeconds: Double? {
        let elapsed = Date().timeIntervalSince(phaseStartedAt)
        guard fraction > 0.03, fraction < 1, elapsed > 3 else { return nil }
        return elapsed / fraction - elapsed
    }

    var title: String {
        switch phase {
        case .scanning: return "Procurando fotos…"
        case .copying: return "Copiando \(completed) de \(total)"
        case .analyzing: return "Analisando \(completed) de \(total)"
        case .refining: return "Conferindo rajadas \(completed) de \(total)"
        case .deciding: return "Selecionando e escolhendo ajustes"
        case .writing: return "Gravando ajustes \(completed) de \(total)"
        case .done: return "Pronto"
        case let .failed(message): return message
        case .cancelled: return "Cancelado"
        }
    }

    var phaseName: String {
        switch phase {
        case .scanning: return "Lendo"
        case .copying: return "Copiando"
        case .analyzing: return "Analisando"
        case .refining: return "Conferindo"
        case .deciding: return "Selecionando"
        case .writing: return "Gravando"
        case .done: return "Pronto"
        case .failed: return "Interrompido"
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
    let model: TrainedModel?
    let preferredMethod: PredictionMethod?
    let corrector: ResidualCorrector?
    let progress: @Sendable (JobProgress) async -> Void
    let event: @Sendable (PipelineEvent) async -> Void
    let checkpoint: @Sendable (ImportSession) async -> Void

    func run() async throws -> ImportSession {
        let fileManager = FileManager.default
        let profile = configuration.profile
        let startedAt = Date()
        var timings = ImportTimings(startedAt: startedAt, analysisMode: configuration.analysis.label, animation: configuration.animationLabel)
        await progress(JobProgress(phase: .scanning))

        var session: ImportSession
        let folder: URL

        if configuration.resumeOnly, let existing = configuration.appendTo {
            session = existing
            folder = existing.folderURL
        } else {
            // 1. Procurar fotos
            var files = ImportScanner.scan(configuration.source, extensions: profile.importing.extensions)
            if configuration.skipPreviouslyImported, configuration.copyToEventFolder {
                let ledger = ImportLedger.load(from: AppInfo.ledgerURL)
                let known = Set(ledger.previouslyImported(files).flatMap { $0.files.map(\.fingerprint) })
                files.removeAll { known.contains($0.fingerprint) }
            }
            guard !files.isEmpty else { throw PipelineError.noPhotos }

            // 2. Copiar (ou usar a pasta como está)
            var fileNames: [String] = []
            if configuration.copyToEventFolder {
                if let existing = configuration.appendTo {
                    folder = existing.folderURL
                } else {
                    folder = configuration.destinationRoot.appendingPathComponent(
                        EventNaming.folderName(eventName: configuration.eventName, date: configuration.eventDate),
                        isDirectory: true
                    )
                }
                try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
                let plan = ImportPlanner.plan(files: files, destinationFolder: folder, cameraTag: { file in
                    guard profile.importing.resolveNameCollisionsWithCamera, let model = PhotoAnalyzer.cameraModel(of: file.url) else { return nil }
                    return CameraNames.shortName(model)
                })
                fileNames += plan.alreadyPresent.map(\.fileName)

                let copyStart = Date()
                var state = JobProgress(phase: .copying, total: plan.items.count, bytesTotal: plan.totalBytes)
                await progress(state)
                for item in plan.items {
                    try Task.checkCancellation()
                    let elapsed = Date().timeIntervalSince(copyStart)
                    await event(.copying(fileName: item.destination.lastPathComponent, bytesPerSecond: elapsed > 1 ? Double(state.bytesDone) / elapsed : nil))
                    try FileCopier.copyVerified(from: item.source.url, to: item.destination)
                    fileNames.append(item.destination.lastPathComponent)
                    state.completed += 1
                    state.bytesDone += item.source.size
                    await progress(state)
                }
                timings.copySeconds = Date().timeIntervalSince(copyStart)
                timings.copiedFiles = plan.items.count
                timings.copiedBytes = plan.totalBytes
                var ledger = ImportLedger.load(from: AppInfo.ledgerURL)
                ledger.record(files, eventName: configuration.appendTo?.eventName ?? configuration.eventName, folder: folder)
                try? ledger.save(to: AppInfo.ledgerURL)
            } else {
                folder = configuration.source
                fileNames = files.map { $0.url.path.replacingOccurrences(of: folder.path + "/", with: "") }
            }

            if var existing = configuration.appendTo {
                let known = Set(existing.photos.map(\.id))
                existing.photos += fileNames.filter { !known.contains($0) }.map { SessionPhoto(id: $0) }
                existing.status = .analyzing
                session = existing
            } else {
                session = ImportSession(
                    id: sessionID,
                    eventName: configuration.eventName,
                    folderPath: folder.path,
                    profileID: profile.id,
                    eventDate: configuration.eventDate,
                    status: .analyzing,
                    photos: fileNames.map { SessionPhoto(id: $0) }
                )
                session.styleOverride = configuration.styleOverride
                if let exportRoot = configuration.exportRoot {
                    let exportFolder = exportRoot.appendingPathComponent(folder.lastPathComponent, isDirectory: true)
                    if (try? fileManager.createDirectory(at: exportFolder, withIntermediateDirectories: true)) != nil {
                        session.exportFolderPath = exportFolder.path
                    }
                }
            }
        }
        session.status = .analyzing
        await checkpoint(session)

        // 3. Analisar (só as fotos que ainda não foram analisadas)
        var editing = profile.editing
        editing.enabled = configuration.edit && profile.editing.enabled
        let planner = EditPlanner(presets: presets, examples: examples, settings: editing, model: model, preferredMethod: preferredMethod, corrector: corrector, context: Self.planningContext(profile: profile, session: session))
        let pending = session.photos.filter { $0.analysis == nil }.map(\.id)
        let analysisStart = Date()
        let total = pending.count
        let defaultPresetName = presets.first(where: { $0.id == profile.editing.defaultPresetID })?.name
        await event(.analysisStarted(
            total: total,
            exampleCount: planner.canUseExamples ? examples.count : 0,
            method: planner.canUseExamples ? planner.resolvedMethod : nil,
            presetName: defaultPresetName
        ))
        await progress(JobProgress(phase: .analyzing, total: total))

        let thumbnails = AppInfo.thumbnailsDirectory(for: session.id)
        let analyzer = PhotoAnalyzer(thumbnailsFolder: thumbnails)
        let progress = self.progress
        let event = self.event
        let presetNames = Dictionary(presets.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        var blur = RunningBlurDetector()
        var runningAnalyses = session.photos.compactMap(\.analysis)
        let analyses = try await Self.analyzeAll(pending, in: folder, analyzer: analyzer, plan: configuration.analysis) { outcome, done in
            await progress(JobProgress(phase: .analyzing, completed: done, total: total, phaseStartedAt: analysisStart))
            guard let analysis = outcome.analysis else { return }
            runningAnalyses.append(analysis)
            let likelyBlurry = blur.add(analysis.subjectSharpness)
            let provisional = planner.plan(for: analysis, batch: BatchStats(photos: runningAnalyses))
            let scene = SceneClassifier.assess(analysis)
            let prominent = analysis.prominentFaces()
            await event(.analyzed(PhotoActivity(
                id: analysis.id,
                thumbnail: thumbnails.appendingPathComponent(analysis.id + ".jpg"),
                faces: analysis.faces.count,
                iso: analysis.iso,
                likelyBlurry: likelyBlurry,
                overexposed: (analysis.subject?.highlightClip ?? analysis.exposure.highlightClip) > 0.2,
                presetName: provisional.presetID.flatMap { presetNames[$0] },
                reference: provisional.referenceFiles.first,
                exposure: provisional.settings.double("Exposure2012"),
                denoise: provisional.denoiseSuggested == true,
                scene: scene.primary,
                equipment: scene.equipment.first,
                monochrome: provisional.isMonochrome,
                suggestion: !provisional.suggestions.isEmpty,
                smiling: prominent.contains { ($0.smile ?? 0) >= 0.5 },
                handsRaised: (analysis.handsRaised ?? 0) > 0,
                subjectExposure: provisional.notes?.contains(.exposureFromSubject) ?? false,
                protectedBlacks: provisional.notes?.contains(.protectedBlacks) ?? false
            )))
        }
        for index in session.photos.indices {
            guard let outcome = analyses[session.photos[index].id] else { continue }
            session.photos[index].analysis = outcome.analysis
            session.photos[index].error = outcome.error
        }
        // 3b. Segunda passada: nas rajadas com rostos, o foco dos olhos em
        // resolução máxima decide qual foto fica.
        let culling = session.cullingOverride ?? profile.culling
        let bursts = Self.burstPhotos(session.photos.compactMap(\.analysis), settings: culling)
        if !bursts.isEmpty {
            await event(.refining(total: bursts.count))
            let refineStart = Date()
            await progress(JobProgress(phase: .refining, total: bursts.count, phaseStartedAt: refineStart))
            let refined = try await Self.refineAll(bursts, in: folder, analyzer: analyzer, plan: configuration.analysis) { done in
                await progress(JobProgress(phase: .refining, completed: done, total: bursts.count, phaseStartedAt: refineStart))
            }
            for index in session.photos.indices {
                if let updated = refined[session.photos[index].id] { session.photos[index].analysis = updated }
            }
        }
        timings.analysisSeconds = Date().timeIntervalSince(analysisStart)
        timings.analyzedPhotos = analyses.values.filter { $0.analysis != nil }.count

        // 4. Selecionar e pré-editar (com o evento inteiro)
        let decideStart = Date()
        await progress(JobProgress(phase: .deciding))
        Self.decide(&session, profile: profile, cull: configuration.cull, edit: configuration.edit, presets: presets, examples: examples, model: model, preferredMethod: preferredMethod, corrector: corrector)
        timings.decisionSeconds = Date().timeIntervalSince(decideStart)
        await event(.decided(Self.summary(of: session, presetNames: presetNames)))

        // 5. Gravar os XMP
        let writeStart = Date()
        await event(.writing)
        var state = JobProgress(phase: .writing, total: session.photos.count)
        await progress(state)
        Self.writeSidecars(&session, profile: profile, presetNames: presetNames) { done in
            state.completed = done
        }
        await progress(state)
        timings.writeSeconds = Date().timeIntervalSince(writeStart)
        timings.finishedAt = Date()

        session.timings = session.timings.map { $0.adding(timings) } ?? timings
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

    /// Analisa em paralelo, com a quantidade de núcleos e a prioridade escolhidas.
    static func analyzeAll(_ ids: [String], in folder: URL, analyzer: PhotoAnalyzer, plan: AnalysisPlan, onResult: (AnalysisOutcome, Int) async -> Void) async throws -> [String: AnalysisOutcome] {
        let width = max(1, plan.concurrency)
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
                group.addTask(priority: plan.priority) { await work(id) }
            }
            while let outcome = try await group.next() {
                try Task.checkCancellation()
                results[outcome.id] = outcome
                await onResult(outcome, results.count)
                if let id = pending.first {
                    pending = pending.dropFirst()
                    group.addTask(priority: plan.priority) { await work(id) }
                }
            }
        }
        return results
    }

    /// Fotos de rajadas (sequências com rosto) que valem a segunda passada.
    static func burstPhotos(_ analyses: [PhotoAnalysis], settings: CullingSettings) -> [PhotoAnalysis] {
        guard settings.focusLevel != .off, settings.focusTarget != .photo else { return [] }
        let byID = Dictionary(analyses.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let groups = SequenceGrouper.group(analyses, maxGapSeconds: settings.sequenceMaxGapSeconds, maxDistance: settings.sequenceMaxDistance)
        return groups.filter { $0.count > 1 }.flatMap { group in
            group.compactMap { byID[$0] }.filter { photo in
                photo.fullFocus == nil && photo.prominentFaces().contains { $0.leftEyeBounds != nil || $0.rightEyeBounds != nil }
            }
        }
    }

    /// Mede o foco em resolução máxima em paralelo.
    static func refineAll(_ photos: [PhotoAnalysis], in folder: URL, analyzer: PhotoAnalyzer, plan: AnalysisPlan, onProgress: (Int) async -> Void) async throws -> [String: PhotoAnalysis] {
        var results: [String: PhotoAnalysis] = [:]
        var pending = photos[...]
        var done = 0
        try await withThrowingTaskGroup(of: PhotoAnalysis?.self) { group in
            for _ in 0..<max(1, plan.concurrency) {
                guard let photo = pending.first else { break }
                pending = pending.dropFirst()
                group.addTask(priority: plan.priority) { analyzer.refineFocus(folder.appendingPathComponent(photo.id), analysis: photo) }
            }
            while let outcome = try await group.next() {
                try Task.checkCancellation()
                done += 1
                if let outcome { results[outcome.id] = outcome }
                await onProgress(done)
                if let photo = pending.first {
                    pending = pending.dropFirst()
                    group.addTask(priority: plan.priority) { analyzer.refineFocus(folder.appendingPathComponent(photo.id), analysis: photo) }
                }
            }
        }
        return results
    }

    // MARK: - Etapas reaproveitadas pela revisão

    /// Estilos do perfil, preferência pelo recente e o evento (as suas
    /// correções neste evento pesam mais nele).
    static func planningContext(profile: Profile, session: ImportSession) -> PlanningContext {
        PlanningContext(styleBook: profile.styleBook, styleOverride: session.styleOverride, eventID: session.id, recency: profile.editing.recency, now: Date())
    }

    static func decide(_ session: inout ImportSession, profile: Profile, cull: Bool, edit: Bool, presets: [LightroomPreset], examples: [ExampleRecord], model: TrainedModel?, preferredMethod: PredictionMethod?, corrector: ResidualCorrector? = nil) {
        let analyses = session.photos.compactMap(\.analysis)
        // A seleção ajustada só para este evento tem prioridade sobre a do perfil.
        var culling = session.cullingOverride ?? profile.culling
        culling.enabled = cull && profile.culling.enabled
        let decisions = CullingEngine.evaluate(analyses, settings: culling, output: profile.output)

        var editing = profile.editing
        editing.enabled = edit && profile.editing.enabled
        let planner = EditPlanner(presets: presets, examples: examples, settings: editing, model: model, preferredMethod: preferredMethod, corrector: corrector, context: planningContext(profile: profile, session: session))
        // Pré-edição do evento inteiro, com a conferência de consistência por cena.
        let plans = planner.planAll(analyses, batch: BatchStats(photos: analyses))

        for index in session.photos.indices {
            guard let analysis = session.photos[index].analysis else { continue }
            session.photos[index].decision = decisions[analysis.id]
            session.photos[index].setPlan(plans[analysis.id])
        }
    }

    static func summary(of session: ImportSession, presetNames: [String: String]) -> DecisionSummary {
        var reasons: [CullReason: Int] = [:]
        var usage: [String: Int] = [:]
        var sequences = Set<Int>()
        var denoise = 0, monochrome = 0, suggestions = 0, review = 0
        for photo in session.photos {
            guard let decision = photo.decision else { continue }
            for reason in decision.allReasons { reasons[reason, default: 0] += 1 }
            if let sequence = decision.sequenceID { sequences.insert(sequence) }
            if let id = photo.plan?.presetID { usage[presetNames[id] ?? "Preset", default: 0] += 1 }
            if photo.plan?.denoiseSuggested == true { denoise += 1 }
            guard photo.verdict == .keep, let plan = photo.plan else { continue }
            if plan.isMonochrome { monochrome += 1 }
            if !plan.suggestions.isEmpty { suggestions += 1 }
            if plan.needsReview == true { review += 1 }
        }
        return DecisionSummary(
            kept: session.keptCount,
            rejected: session.rejectedCount,
            reasons: reasons,
            sequences: sequences.count,
            presetUsage: usage,
            denoiseSuggested: denoise,
            monochrome: monochrome,
            suggestions: suggestions,
            needsReview: review
        )
    }

    /// Grava (ou regrava) os sidecars. Fotos que já foram editadas no
    /// Lightroom nunca são tocadas.
    @discardableResult
    static func writeSidecars(_ session: inout ImportSession, profile: Profile, presetNames: [String: String] = [:], only ids: Set<String>? = nil, onProgress: (Int) -> Void = { _ in }) -> Int {
        var written = 0
        var done = 0
        let duplicates = profile.editing.alternativeOutput == .duplicate && !isOnRemovableVolume(session.folderURL)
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
                creatorTool: AppInfo.creatorTool,
                presetNames: presetNames
            )
            let imageURL = session.folderURL.appendingPathComponent(photo.id)
            if case let .written(hash)? = try? SidecarWriter.write(sidecar, for: imageURL, previousHash: photo.writtenSidecarHash) {
                session.photos[index].writtenSidecarHash = hash
                written += 1
            }
            if duplicates {
                writeAlternativeCopy(&session.photos[index], folder: session.folderURL, profile: profile, presetNames: presetNames)
            }
        }
        return written
    }

    static let alternativeKeyword = "\(SidecarComposer.keywordPrefix): versão alternativa"

    /// Cria (uma vez) a cópia do RAW com a versão alternativa e grava o XMP dela.
    /// A cópia fica na pasta do evento, nunca no cartão. No APFS a cópia é um
    /// clone: só ocupa espaço de verdade se um dos arquivos mudar.
    static func writeAlternativeCopy(_ photo: inout SessionPhoto, folder: URL, profile: Profile, presetNames: [String: String]) {
        guard photo.verdict == .keep, let plan = photo.plan, let alternative = AlternativeFiles.candidate(in: plan) else { return }
        let name = photo.alternativeFile ?? AlternativeFiles.fileName(for: photo.id, tag: AlternativeFiles.tag(for: alternative))
        let original = folder.appendingPathComponent(photo.id)
        let copy = folder.appendingPathComponent(name)
        let fileManager = FileManager.default
        if !fileManager.fileExists(atPath: copy.path) {
            guard (try? fileManager.copyItem(at: original, to: copy)) != nil else { return }
        }
        photo.alternativeFile = name

        var version = plan
        version.settings = alternative.settings
        version.presetID = alternative.presetID
        version.alternatives = nil
        version.needsReview = nil
        var decision = photo.effectiveDecision
        decision?.isHighlight = false
        var sidecar = SidecarComposer.compose(decision: decision, plan: version, output: profile.output, creatorTool: AppInfo.creatorTool, presetNames: presetNames)
        if profile.output.writeKeywords { sidecar.keywords.append(alternativeKeyword) }
        if case let .written(hash)? = try? SidecarWriter.write(sidecar, for: copy, previousHash: photo.alternativeSidecarHash) {
            photo.alternativeSidecarHash = hash
        }
    }

    static func isOnRemovableVolume(_ url: URL) -> Bool {
        let values = try? url.resourceValues(forKeys: [.volumeIsRemovableKey, .volumeIsEjectableKey, .volumeIsInternalKey])
        if values?.volumeIsInternal == true { return false }
        return values?.volumeIsRemovable == true || values?.volumeIsEjectable == true
    }
}
