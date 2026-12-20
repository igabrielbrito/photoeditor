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
    /// Seleção só deste evento, escolhida na importação (nil = a do perfil).
    var culling: CullingSettings? = nil
    /// Quanto do estilo do perfil vai para as fotos.
    var intensity: StyleIntensity = .full
    /// Recorte neste evento (nil = o do perfil).
    var cropping: CroppingMode? = nil
    /// Manter as fotos baixadas neste Mac (pasta no iCloud Drive).
    var keepDownloaded = false
    /// Análise rápida (pula pose, contorno das pessoas e nota estética).
    var quickAnalysis = false
    /// Deixa o app pôr fotos em preto e branco neste evento.
    var allowMonochrome = true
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
    /// O que o app aprendeu com as suas revisões (manter/rejeitar).
    let selection: SelectionModel?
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
                // Pasta no iCloud: as fotos ficam neste Mac enquanto você trabalha.
                if configuration.keepDownloaded, ICloud.contains(folder) {
                    ICloud.setPinned(folder, true)
                }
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
                if let culling = configuration.culling, culling != profile.culling { session.cullingOverride = culling }
                session.intensity = configuration.intensity == .full ? nil : configuration.intensity
                session.cropping = configuration.cropping
                session.quickAnalysis = configuration.quickAnalysis ? true : nil
                session.allowMonochrome = configuration.allowMonochrome ? nil : false
                if let exportRoot = configuration.exportRoot {
                    let exportFolder = exportRoot.appendingPathComponent(folder.lastPathComponent, isDirectory: true)
                    if (try? fileManager.createDirectory(at: exportFolder, withIntermediateDirectories: true)) != nil {
                        session.exportFolderPath = exportFolder.path
                    }
                }
            }
        }
        if configuration.keepDownloaded, ICloud.contains(folder) { session.keepDownloaded = true }
        session.status = .analyzing
        await checkpoint(session)

        // 3. Analisar (só as fotos que ainda não foram analisadas)
        var editing = profile.editing
        editing.enabled = configuration.edit && profile.editing.enabled
        editing.cropping = session.cropping ?? profile.editing.cropping
        let culling = session.cullingOverride ?? profile.culling
        let planner = EditPlanner(presets: presets, examples: examples, settings: editing, model: model, preferredMethod: preferredMethod, corrector: corrector, context: Self.planningContext(profile: profile, session: session))
        let pending = session.photos.filter { $0.analysis == nil }.map(\.id)
        // Fotos que já estavam na pasta podem estar só no iCloud: começam a
        // baixar todas agora (cada uma espera o seu download na análise).
        if ICloud.contains(folder) {
            let cloudOnly = ICloud.cloudOnly(in: folder, files: pending)
            if !cloudOnly.isEmpty { ICloud.download(folder, files: cloudOnly) }
        }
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
        var analyzer = PhotoAnalyzer(thumbnailsFolder: thumbnails)
        // Foco desligado (ou na foto inteira): pula a medida nos olhos, bem mais rápido.
        // Ao analisar de novo um evento, vale o foco do evento (mesmo que a
        // última importação tenha sido sem pré-seleção).
        analyzer.measureFocus = (configuration.cull || configuration.resumeOnly) && Self.measuresFocus(culling)
        // Fotos novas num evento seguem o modo do evento.
        analyzer.quick = configuration.appendTo != nil ? session.quickAnalysis == true : configuration.quickAnalysis
        let progress = self.progress
        let event = self.event
        let presetNames = Dictionary(presets.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        var blur = RunningBlurDetector()
        var runningAnalyses = session.photos.compactMap(\.analysis)
        // Só para a prévia ao vivo: as médias do evento mudam devagar.
        var liveBatch: BatchStats?
        let analyses = try await Self.analyzeAll(pending, in: folder, analyzer: analyzer, plan: configuration.analysis) { outcome, done in
            await progress(JobProgress(phase: .analyzing, completed: done, total: total, phaseStartedAt: analysisStart))
            guard let analysis = outcome.analysis else { return }
            runningAnalyses.append(analysis)
            let likelyBlurry = blur.add(analysis.subjectSharpness)
            if liveBatch == nil || runningAnalyses.count % 25 == 0 { liveBatch = BatchStats(photos: runningAnalyses) }
            let provisional = planner.plan(for: analysis, batch: liveBatch ?? BatchStats(photos: runningAnalyses))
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
        let bursts = analyzer.measureFocus ? Self.burstPhotos(session.photos.compactMap(\.analysis), settings: culling) : []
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
        Self.decide(&session, profile: profile, cull: configuration.cull, edit: configuration.edit, presets: presets, examples: examples, model: model, preferredMethod: preferredMethod, corrector: corrector, selection: selection)
        timings.decisionSeconds = Date().timeIntervalSince(decideStart)
        await event(.decided(Self.summary(of: session, presetNames: presetNames)))

        // 5. Gravar os XMP
        let writeStart = Date()
        await event(.writing)
        var state = JobProgress(phase: .writing, total: session.photos.count)
        await progress(state)
        let report = Self.writeSidecars(&session, profile: profile, presetNames: presetNames) { done in
            state.completed = done
        }
        // Mais fotos num evento que já estava no Lightroom: ele precisa ler de novo.
        if configuration.appendTo != nil, report.written > 0 { session.sidecarsUpdatedAt = Date() }
        if session.keepDownloaded == true { ICloud.setPinned(folder, true) }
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
        let qos = HeavyWork.qos(for: plan.priority)
        let work: @Sendable (String) async -> AnalysisOutcome = { id in
            let outcome = await HeavyWork.run(timeout: HeavyWork.photoTimeout, qos: qos) { () -> AnalysisOutcome in
                do {
                    let analysis = try analyzer.analyze(folder.appendingPathComponent(id), id: id)
                    return AnalysisOutcome(id: id, analysis: analysis, error: nil)
                } catch {
                    return AnalysisOutcome(id: id, analysis: nil, error: error.localizedDescription)
                }
            }
            // Uma foto que trava (arquivo ainda baixando, RAW estranho) não segura as outras.
            return outcome ?? AnalysisOutcome(id: id, analysis: nil, error: "A análise desta foto demorou demais.")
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
                // A próxima foto começa antes de mostrar esta na tela: os
                // núcleos não ficam parados esperando a interface.
                if let id = pending.first {
                    pending = pending.dropFirst()
                    group.addTask(priority: plan.priority) { await work(id) }
                }
                results[outcome.id] = outcome
                await onResult(outcome, results.count)
            }
        }
        return results
    }

    /// A seleção vai conferir o foco nos olhos ou no rosto (precisa da medida de detalhe)?
    static func measuresFocus(_ settings: CullingSettings) -> Bool {
        settings.enabled && settings.focusLevel != .off && settings.focusTarget != .photo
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
        let qos = HeavyWork.qos(for: plan.priority)
        let refine: @Sendable (PhotoAnalysis) async -> PhotoAnalysis? = { photo in
            let refined = await HeavyWork.run(timeout: HeavyWork.photoTimeout, qos: qos) { analyzer.refineFocus(folder.appendingPathComponent(photo.id), analysis: photo) }
            return refined ?? nil
        }
        try await withThrowingTaskGroup(of: PhotoAnalysis?.self) { group in
            for _ in 0..<max(1, plan.concurrency) {
                guard let photo = pending.first else { break }
                pending = pending.dropFirst()
                group.addTask(priority: plan.priority) { await refine(photo) }
            }
            while let outcome = try await group.next() {
                try Task.checkCancellation()
                done += 1
                if let outcome { results[outcome.id] = outcome }
                await onProgress(done)
                if let photo = pending.first {
                    pending = pending.dropFirst()
                    group.addTask(priority: plan.priority) { await refine(photo) }
                }
            }
        }
        return results
    }

    // MARK: - Etapas reaproveitadas pela revisão

    /// Estilos do perfil, preferência pelo recente e o evento (as suas
    /// correções neste evento pesam mais nele).
    static func planningContext(profile: Profile, session: ImportSession) -> PlanningContext {
        PlanningContext(styleBook: profile.styleBook, styleOverride: session.styleOverride, eventID: session.id, recency: profile.editing.recency, now: Date(), intensity: session.intensity ?? .full, allowMonochrome: session.allowMonochrome ?? true)
    }

    static func decide(_ session: inout ImportSession, profile: Profile, cull: Bool, edit: Bool, presets: [LightroomPreset], examples: [ExampleRecord], model: TrainedModel?, preferredMethod: PredictionMethod?, corrector: ResidualCorrector? = nil, selection: SelectionModel? = nil) {
        adoptLegacySidecars(&session)
        let analyses = session.photos.compactMap(\.analysis)
        // A seleção ajustada só para este evento tem prioridade sobre a do perfil.
        var culling = session.cullingOverride ?? profile.culling
        culling.enabled = cull && profile.culling.enabled
        var decisions = CullingEngine.evaluate(analyses, settings: culling, output: profile.output)
        // Como você escolheria (aprendido com as suas revisões), quando ele acerta mais que as regras.
        if culling.enabled, culling.useLearning, let selection {
            SelectionLearning.apply(selection, to: &decisions, photos: analyses)
        }

        var editing = profile.editing
        editing.enabled = edit && profile.editing.enabled
        editing.cropping = session.cropping ?? profile.editing.cropping
        let planner = EditPlanner(presets: presets, examples: examples, settings: editing, model: model, preferredMethod: preferredMethod, corrector: corrector, context: planningContext(profile: profile, session: session))
        // Pré-edição do evento inteiro, com a conferência de consistência por cena.
        let plans = planner.planAll(analyses, batch: BatchStats(photos: analyses))

        for index in session.photos.indices {
            guard let analysis = session.photos[index].analysis else { continue }
            session.photos[index].decision = decisions[analysis.id]
            session.photos[index].setPlan(plans[analysis.id])
        }
    }

    /// Eventos das versões antigas (até a 0.7) só guardavam o hash do XMP.
    /// Antes de trocar a pré-edição, o app lê o arquivo e guarda o que ele
    /// tem (com o plano que foi gravado nele), para reconhecer o arquivo
    /// depois, mesmo que o Lightroom tenha mudado a nota.
    static func adoptLegacySidecars(_ session: inout ImportSession) {
        for index in session.photos.indices {
            let photo = session.photos[index]
            guard photo.written == nil, let legacyHash = photo.writtenSidecarHash else { continue }
            let image = session.folderURL.appendingPathComponent(photo.id)
            let reference = photo.sidecarReference
            var found: (file: Sidecar, hash: String)?
            switch SidecarWriter.status(for: image, reference: reference) {
            case .unchanged:
                if let data = try? Data(contentsOf: Sidecar.sidecarURL(for: image)),
                   let xml = String(data: data, encoding: .utf8), let file = try? Sidecar.parse(xml) {
                    found = (file, legacyHash)
                }
            case let .appSettings(file, hash):
                found = (file, hash)
            default:
                break
            }
            if let found, let adopted = reference.adopting(found.file, hash: found.hash) {
                session.photos[index].recordWritten(adopted)
            }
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

    /// Resultado de uma gravação dos XMP.
    struct WriteReport {
        /// XMP gravados de verdade (os que não mudaram não são regravados).
        var written = 0
        /// Fotos com edições suas no Lightroom (o app não mexeu).
        var protected = 0
        /// Decisões que vieram da nota (ou do rótulo) que você deu no Lightroom.
        var fromLightroom: [(photoID: String, verdict: Verdict)] = []
    }

    /// Grava (ou regrava) os sidecars. Fotos que você editou no Lightroom
    /// nunca são tocadas; nas que você só classificou lá, a nota que você deu
    /// vira a decisão da foto aqui (menos nas que você acabou de decidir no
    /// app, em `decided`) e os ajustes ainda são atualizados.
    @discardableResult
    static func writeSidecars(_ session: inout ImportSession, profile: Profile, presetNames: [String: String] = [:], only ids: Set<String>? = nil, decided: Set<String> = [], onProgress: (Int) -> Void = { _ in }) -> WriteReport {
        var report = WriteReport()
        var done = 0
        let duplicates = profile.editing.alternativeOutput == .duplicate && !isOnRemovableVolume(session.folderURL)
        for index in session.photos.indices {
            let photo = session.photos[index]
            if let ids, !ids.contains(photo.id) { continue }
            done += 1
            onProgress(done)
            guard photo.analysis != nil else { continue }
            let imageURL = session.folderURL.appendingPathComponent(photo.id)
            let status = SidecarWriter.status(for: imageURL, reference: photo.sidecarReference)

            // A nota que você deu no Lightroom desde a última gravação.
            if let written = photo.written, let file = status.file {
                if !decided.contains(photo.id),
                   let verdict = SidecarComposer.verdictChange(from: (written.rating, written.label), to: file, output: profile.output),
                   verdict != photo.verdict {
                    // A nota do Lightroom é decisão sua (fica travada).
                    session.photos[index].override = verdict
                    report.fromLightroom.append((photo.id, verdict))
                }
                // Foto editada lá: a nota de agora vira a referência (não volta a valer depois).
                if !status.isAppOwned {
                    session.photos[index].written?.rating = file.rating
                    session.photos[index].written?.label = file.label
                }
            }
            guard status.isAppOwned else {
                report.protected += 1
                continue
            }
            let current = session.photos[index]
            let sidecar = SidecarComposer.compose(
                decision: current.effectiveDecision,
                plan: current.plan,
                output: profile.output,
                creatorTool: AppInfo.creatorTool,
                presetNames: presetNames
            )
            if let outcome = try? SidecarWriter.write(sidecar, for: imageURL, reference: current.sidecarReference, knownStatus: status, decidedHere: decided.contains(photo.id)) {
                if let record = outcome.record { session.photos[index].recordWritten(record) }
                if case .written = outcome { report.written += 1 }
            }
            if duplicates {
                writeAlternativeCopy(&session.photos[index], folder: session.folderURL, profile: profile, presetNames: presetNames)
            }
        }
        return report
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
        let reference = SidecarWriter.Reference(written: photo.alternativeWritten, legacyHash: photo.alternativeSidecarHash, legacySettings: alternative.settings)
        if let record = (try? SidecarWriter.write(sidecar, for: copy, reference: reference))?.record {
            photo.alternativeWritten = record
            photo.alternativeSidecarHash = record.hash
        }
    }

    /// O que o app sabe sobre o XMP da cópia com a versão alternativa.
    static func alternativeReference(_ photo: SessionPhoto) -> SidecarWriter.Reference? {
        guard photo.alternativeFile != nil else { return nil }
        let settings = photo.plan.flatMap { AlternativeFiles.candidate(in: $0)?.settings }
        return SidecarWriter.Reference(written: photo.alternativeWritten, legacyHash: photo.alternativeSidecarHash, legacySettings: settings)
    }

    static func isOnRemovableVolume(_ url: URL) -> Bool {
        let values = try? url.resourceValues(forKeys: [.volumeIsRemovableKey, .volumeIsEjectableKey, .volumeIsInternalKey])
        if values?.volumeIsInternal == true { return false }
        return values?.volumeIsRemovable == true || values?.volumeIsEjectable == true
    }
}


/// Trabalho pesado e síncrono (ImageIO, Core Image, Vision) fora das threads
/// do Swift Concurrency: com todas elas presas em fotos, o andamento e a
/// tela paravam. Cada foto tem um limite de tempo.
enum HeavyWork {
    static let photoTimeout: TimeInterval = 180

    static func qos(for priority: TaskPriority) -> DispatchQoS.QoSClass {
        if priority >= .userInitiated { return .userInitiated }
        if priority >= .medium { return .default }
        return .utility
    }

    /// nil se passar do limite (o trabalho continua, mas o resultado é ignorado).
    static func run<T>(timeout: TimeInterval, qos: DispatchQoS.QoSClass, _ body: @escaping @Sendable () -> T) async -> T? {
        await withCheckedContinuation { (continuation: CheckedContinuation<T?, Never>) in
            let gate = Gate()
            DispatchQueue.global(qos: qos).async {
                let value = body()
                if gate.close() { continuation.resume(returning: value) }
            }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) {
                if gate.close() { continuation.resume(returning: nil) }
            }
        }
    }

    private final class Gate: @unchecked Sendable {
        private let lock = NSLock()
        private var closed = false
        func close() -> Bool {
            lock.lock(); defer { lock.unlock() }
            if closed { return false }
            closed = true
            return true
        }
    }
}
