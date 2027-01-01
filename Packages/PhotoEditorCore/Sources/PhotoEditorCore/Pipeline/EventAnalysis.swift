import Foundation

/// Analisa o que falta num evento, escolhe, pré-edita e grava os XMP.
///
/// O que já foi analisado é guardado de tempos em tempos: pausar, fechar o app
/// ou uma trava no meio custam no máximo as últimas fotos. Rodar de novo
/// continua de onde parou, em qualquer etapa.
public struct EventAnalysis: Sendable {
    /// O perfil que vale no evento (ver `ImportSession.effectiveProfile`).
    public var profile: Profile
    public var knowledge: ProfileKnowledge
    public var analyzer: any PhotoAnalyzing
    /// Onde ficam as miniaturas do evento.
    public var thumbnails: URL
    /// Quantas fotos ao mesmo tempo, e com que prioridade.
    public var concurrency: Int
    public var priority: TaskPriority
    public var environment: JobEnvironment
    public var host: any JobHost

    public init(profile: Profile, knowledge: ProfileKnowledge, analyzer: any PhotoAnalyzing, thumbnails: URL, concurrency: Int, priority: TaskPriority, environment: JobEnvironment, host: any JobHost) {
        self.profile = profile
        self.knowledge = knowledge
        self.analyzer = analyzer
        self.thumbnails = thumbnails
        self.concurrency = max(1, concurrency)
        self.priority = priority
        self.environment = environment
        self.host = host
    }

    static let tooSlow = tr("demorou demais para responder")

    @discardableResult
    public func run() async throws -> SidecarBatch.Report {
        guard let session = await host.current() else { throw JobError.eventGone }
        await host.change { session in
            session.status = .analyzing
            session.isUnfinished = true
        }
        try await analyzeMissing(session)
        try await refineBursts()

        // Seleção e pré-edição com o evento inteiro.
        let decideStart = Date()
        await host.show(JobProgress(phase: .deciding))
        guard var decided = await host.current() else { throw JobError.eventGone }
        // Mandar editar não muda a sua seleção: ela só é refeita se chegaram fotos.
        let hasNew = decided.photos.contains { $0.analysis != nil && $0.decision == nil }
        if decided.editsChosen != true || hasNew {
            EventProcessor.decide(&decided, profile: profile, knowledge: knowledge)
        }
        try Task.checkCancellation()
        let photos = decided.photos, edited = await host.editsStaying(with: photos)
        let decideSeconds = Date().timeIntervalSince(decideStart)
        await host.change { session in
            session.merge(decided: photos, keeping: edited)
            session.addTimings { $0.decisionSeconds += decideSeconds }
        }
        guard let current = await host.current() else { throw JobError.eventGone }
        await host.show(.decided(EventProcessor.summary(of: current, presetNames: knowledge.presetNames)))
        await host.saveProgress()
        try await editChosen()

        // XMP.
        let writeStart = Date(), host = host
        let total = current.choosesFirst == true ? current.photos.filter { !current.isUntouched($0) }.count : current.photos.count
        await host.show(.writing)
        await host.show(JobProgress(phase: .writing, total: total, phaseStartedAt: writeStart))
        let report = await host.writeSidecars { done in
            guard done % 25 == 0 || done == total else { return }
            Task { await host.show(JobProgress(phase: .writing, completed: done, total: total, phaseStartedAt: writeStart)) }
        }
        environment.log("XMP: \(report.written) gravados, \(report.protected) com edição sua, \(report.failed) com erro")
        let writeSeconds = Date().timeIntervalSince(writeStart)
        await host.change { session in
            session.addTimings {
                $0.writeSeconds += writeSeconds
                $0.finishedAt = Date()
            }
            session.status = .ready
            session.isUnfinished = nil
            session.editsChosen = nil
        }
        await host.saveProgress()
        return report
    }

    // MARK: - Analisar

    private enum Outcome: Sendable {
        case analyzed(PhotoAnalysis)
        case failed(String)
        case hung
        case cancelled
    }

    private func analyzeMissing(_ session: ImportSession) async throws {
        var tried = Set<String>()
        var pending = session.photos.filter(\.isWaitingForAnalysis).map(\.id)
        guard !pending.isEmpty else { return }
        // Quem escolhe primeiro só vê a edição depois, nas escolhidas.
        let planner = session.choosesFirst == true ? nil : EventProcessor.planner(for: session, profile: profile, knowledge: knowledge)
        let usesExamples = planner?.canUseExamples == true
        await host.show(.analysisStarted(
            total: pending.count,
            exampleCount: usesExamples ? knowledge.examples.count : 0,
            method: usesExamples ? planner?.resolvedMethod : nil,
            presetName: planner == nil ? nil : defaultPresetName
        ))
        var preview = LivePreview(planner: planner, presetNames: knowledge.presetNames, thumbnails: thumbnails, known: session.photos.analyses)
        var done = 0
        let started = Date()
        // Fotos que chegarem durante a análise (outro cartão) entram na fila.
        while !pending.isEmpty {
            tried.formUnion(pending)
            environment.log("análise: \(pending.count) fotos, \(concurrency) por vez")
            try await analyze(pending, in: session.folderURL, done: &done, total: tried.count, started: started, preview: &preview)
            guard let now = await host.current() else { throw JobError.eventGone }
            pending = now.photos.filter { $0.isWaitingForAnalysis && !tried.contains($0.id) }.map(\.id)
        }
        environment.log("análise: \(done) fotos em \(Int(Date().timeIntervalSince(started))) s")
    }

    private func analyze(_ ids: [String], in folder: URL, done: inout Int, total: Int, started: Date, preview: inout LivePreview) async throws {
        // As que estão só no iCloud começam a baixar todas agora; cada uma
        // espera o seu download na análise.
        let inCloud = Set(environment.onlyInCloud(folder, ids))
        if !inCloud.isEmpty { environment.download(folder, Array(inCloud)) }

        var analyses: [String: PhotoAnalysis] = [:]
        var errors: [String: String] = [:]
        /// Travaram, e nenhuma foto respondeu depois delas.
        var hung: [String] = []
        var hangs = HangWatch(limit: environment.hangLimit)
        var checkpointAt = Date()
        await host.show(JobProgress(phase: .analyzing, completed: done, total: total, phaseStartedAt: started))

        func save() async {
            let ready = analyses, failed = errors
            guard !ready.isEmpty || !failed.isEmpty else { return }
            analyses = [:]
            errors = [:]
            let seconds = Date().timeIntervalSince(checkpointAt)
            checkpointAt = Date()
            await host.change { session in
                session.merge(analyses: ready, errors: failed)
                session.addTimings {
                    $0.analysisSeconds += seconds
                    $0.analyzedPhotos += ready.count
                }
            }
            await host.saveProgress()
        }

        var stopped = false
        await withTaskGroup(of: (String, Outcome).self) { group in
            var waiting = ids[...]
            func startNext() {
                guard let id = waiting.popFirst() else { return }
                let slow = inCloud.contains(id)
                group.addTask(priority: priority) { (id, await analyzeOne(id, in: folder, isInCloud: slow)) }
            }
            for _ in 0..<concurrency { startNext() }
            while let (id, outcome) = await group.next() {
                if case .cancelled = outcome { continue }
                if stopped || Task.isCancelled {
                    // Pausado: o que já terminou ainda vale.
                    if case let .analyzed(analysis) = outcome { analyses[id] = analysis }
                    continue
                }
                switch outcome {
                case let .analyzed(analysis):
                    analyses[id] = analysis
                case let .failed(reason):
                    errors[id] = reason
                    environment.log("análise: foto com erro (\(reason))")
                case .hung:
                    environment.log("análise: foto sem resposta")
                    if hung.isEmpty { environment.captureHang() }
                    hung.append(id)
                    if hangs.record(timedOut: true) {
                        stopped = true
                        group.cancelAll()
                        continue
                    }
                case .cancelled:
                    continue
                }
                if case .hung = outcome {} else {
                    // Outra foto respondeu: as que travaram eram o problema.
                    _ = hangs.record(timedOut: false)
                    for id in hung { errors[id] = Self.tooSlow }
                    hung = []
                }
                // A próxima começa antes de mostrar esta na tela: os núcleos
                // não ficam parados esperando a interface.
                startNext()
                done += 1
                await host.show(JobProgress(phase: .analyzing, completed: done, total: max(total, done), phaseStartedAt: started))
                if case let .analyzed(analysis) = outcome { await host.show(.analyzed(preview.activity(for: analysis))) }
                if analyses.count + errors.count >= environment.checkpoint { await save() }
            }
        }
        if stopped {
            // A culpa não é das fotos: elas continuam na fila.
            await save()
            environment.log("análise: parou depois de \(hung.count) fotos seguidas sem resposta")
            throw JobError.hanging
        }
        for id in hung { errors[id] = Self.tooSlow }
        await save()
        try Task.checkCancellation()
    }

    private func analyzeOne(_ id: String, in folder: URL, isInCloud: Bool) async -> Outcome {
        let analyzer = analyzer
        let limit = isInCloud ? environment.cloudTimeout : environment.photoTimeout
        let result = await HeavyWork.run(timeout: limit, quality: HeavyWork.quality(for: priority)) { () -> Outcome in
            do {
                return .analyzed(try analyzer.analyze(folder.file(id), id: id))
            } catch {
                return .failed(error.localizedDescription)
            }
        }
        switch result {
        case let .finished(outcome): return outcome
        case .timedOut: return .hung
        case .cancelled: return .cancelled
        }
    }

    private var defaultPresetName: String? { knowledge.presets.first { $0.id == profile.editing.defaultPresetID }?.name }

    // MARK: - Editar as escolhidas

    /// Mede a luz no RAW das escolhidas que ainda não têm edição (a parte que a
    /// primeira análise deixou para depois) e edita só elas.
    private func editChosen() async throws {
        guard let session = await host.current() else { throw JobError.eventGone }
        guard session.choosesFirst == true else { return }
        let chosen = session.editsChosen == true ? session.photosToEdit : []
        // Uma editada que foi analisada de novo também perdeu a medida.
        let dark = session.photos.filter { ($0.plan != nil || chosen.contains($0.id)) && ($0.analysis?.meteringVersion ?? 0) < 2 }.analyses
        let isEditing = !chosen.isEmpty
        guard isEditing || !dark.isEmpty else { return }

        let planner = EventProcessor.planner(for: session, profile: profile, knowledge: knowledge), started = Date()
        if isEditing {
            await host.show(.editingStarted(
                total: chosen.count,
                exampleCount: planner.canUseExamples ? knowledge.examples.count : 0,
                method: planner.canUseExamples ? planner.resolvedMethod : nil,
                presetName: defaultPresetName
            ))
        }
        await host.show(JobProgress(phase: .editing, total: dark.count, phaseStartedAt: started))
        try await measureLight(dark, in: session, planner: planner, started: started)

        guard var edited = await host.current() else { throw JobError.eventGone }
        // As que você escolheu (ou tirou) enquanto isso contam.
        let ids = session.editsChosen == true ? edited.photosToEdit : []
        if ids.isEmpty {
            EventProcessor.decide(&edited, profile: profile, knowledge: knowledge, selecting: false)
        } else {
            EventProcessor.edit(ids, in: &edited, profile: profile, knowledge: knowledge)
        }
        try Task.checkCancellation()
        let photos = edited.photos, seconds = Date().timeIntervalSince(started)
        await host.change { session in
            session.mergeEdits(photos)
            session.addTimings { $0.decisionSeconds += seconds }
        }
        environment.log("edição: \(ids.count) escolhidas em \(Int(seconds)) s")
        await host.saveProgress()
    }

    private func measureLight(_ photos: [PhotoAnalysis], in session: ImportSession, planner: EditPlanner, started: Date) async throws {
        let folder = session.folderURL, ids = photos.map(\.id)
        let inCloud = Set(environment.onlyInCloud(folder, ids))
        if !inCloud.isEmpty { environment.download(folder, Array(inCloud)) }
        var preview = LivePreview(planner: planner, presetNames: knowledge.presetNames, thumbnails: thumbnails, known: [])
        var ready: [String: PhotoAnalysis] = [:]
        var done = 0, stopped = false
        var hangs = HangWatch(limit: environment.hangLimit)

        func save() async {
            guard !ready.isEmpty else { return }
            let measured = ready
            ready = [:]
            await host.change { $0.merge(analyses: measured) }
            await host.saveProgress()
        }

        await withTaskGroup(of: (PhotoAnalysis, HeavyWork.Result<PhotoAnalysis?>).self) { group in
            var waiting = photos[...]
            func startNext() {
                guard let photo = waiting.popFirst() else { return }
                let limit = inCloud.contains(photo.id) ? environment.cloudTimeout : environment.photoTimeout
                group.addTask(priority: priority) {
                    let analyzer = analyzer
                    return (photo, await HeavyWork.run(timeout: limit, quality: HeavyWork.quality(for: priority)) {
                        analyzer.measureLight(folder.file(photo.id), analysis: photo)
                    })
                }
            }
            for _ in 0..<concurrency { startNext() }
            while let (photo, result) = await group.next() {
                var measured = photo
                switch result {
                case let .finished(light):
                    _ = hangs.record(timedOut: false)
                    if let light {
                        ready[photo.id] = light
                        measured = light
                    }
                case .timedOut:
                    if hangs.record(timedOut: true) {
                        stopped = true
                        group.cancelAll()
                    }
                case .cancelled:
                    continue
                }
                guard !stopped, !Task.isCancelled else { continue }
                startNext()
                done += 1
                await host.show(JobProgress(phase: .editing, completed: done, total: photos.count, phaseStartedAt: started))
                await host.show(.analyzed(preview.activity(for: measured)))
                if ready.count >= environment.checkpoint { await save() }
            }
        }
        await save()
        if stopped { throw JobError.hanging }
        try Task.checkCancellation()
    }

    // MARK: - Rajadas

    /// Segunda passada: nas rajadas com rostos, o foco dos olhos em resolução
    /// máxima decide qual foto fica.
    private func refineBursts() async throws {
        guard let session = await host.current() else { throw JobError.eventGone }
        let photos = EventProcessor.burstPhotos(session.photos.analyses, settings: EventProcessor.culling(for: session, profile: profile))
        guard !photos.isEmpty else { return }
        let started = Date(), folder = session.folderURL
        await host.show(.refining(total: photos.count))
        await host.show(JobProgress(phase: .refining, total: photos.count, phaseStartedAt: started))
        var refined: [String: PhotoAnalysis] = [:]
        var done = 0
        var hangs = HangWatch(limit: environment.hangLimit)
        var stopped = false

        await withTaskGroup(of: HeavyWork.Result<PhotoAnalysis?>.self) { group in
            var waiting = photos[...]
            func startNext() {
                guard let photo = waiting.popFirst() else { return }
                group.addTask(priority: priority) {
                    let analyzer = analyzer
                    return await HeavyWork.run(timeout: environment.photoTimeout, quality: HeavyWork.quality(for: priority)) {
                        analyzer.refineFocus(folder.file(photo.id), analysis: photo)
                    }
                }
            }
            for _ in 0..<concurrency { startNext() }
            while let result = await group.next() {
                switch result {
                case let .finished(photo):
                    _ = hangs.record(timedOut: false)
                    if let photo { refined[photo.id] = photo }
                case .timedOut:
                    if hangs.record(timedOut: true) {
                        stopped = true
                        group.cancelAll()
                    }
                case .cancelled:
                    continue
                }
                guard !stopped, !Task.isCancelled else { continue }
                startNext()
                done += 1
                await host.show(JobProgress(phase: .refining, completed: done, total: photos.count, phaseStartedAt: started))
            }
        }
        let ready = refined, seconds = Date().timeIntervalSince(started)
        await host.change { session in
            session.merge(analyses: ready)
            session.addTimings { $0.analysisSeconds += seconds }
        }
        await host.saveProgress()
        try Task.checkCancellation()
        // O foco das rajadas é um extra: sem ele, a seleção usa a medida normal.
        if stopped { environment.log("rajadas: parou por falta de resposta") }
    }
}

/// O que a tela mostra de cada foto enquanto o evento é analisado (uma
/// primeira ideia: a decisão de verdade vem no fim, com o evento inteiro).
struct LivePreview {
    /// nil = só a análise, sem mostrar como ficaria a edição.
    let planner: EditPlanner?
    let presetNames: [String: String]
    let thumbnails: URL
    private var known: [PhotoAnalysis]
    private var blur = RunningBlurDetector()
    private var batch: BatchStats?

    init(planner: EditPlanner?, presetNames: [String: String], thumbnails: URL, known: [PhotoAnalysis]) {
        self.planner = planner
        self.presetNames = presetNames
        self.thumbnails = thumbnails
        self.known = known
    }

    mutating func activity(for analysis: PhotoAnalysis) -> PhotoActivity {
        known.append(analysis)
        let likelyBlurry = blur.add(analysis.subjectSharpness)
        // As médias do evento mudam devagar.
        if planner != nil, batch == nil || known.count % 25 == 0 { batch = BatchStats(photos: known) }
        let plan = planner?.plan(for: analysis, batch: batch ?? BatchStats(photos: known))
        let scene = SceneClassifier.assess(analysis)
        return PhotoActivity(
            id: analysis.id,
            thumbnail: thumbnails.file(analysis.id + ".jpg"),
            faces: analysis.faces.count,
            iso: analysis.iso,
            likelyBlurry: likelyBlurry,
            overexposed: (analysis.subject?.highlightClip ?? analysis.exposure.highlightClip) > 0.2,
            presetName: plan?.presetID.flatMap { presetNames[$0] },
            reference: plan?.referenceFiles.first,
            exposure: plan?.settings.double("Exposure2012"),
            denoise: plan?.denoiseSuggested == true,
            scene: scene.primary,
            equipment: scene.equipment.first,
            monochrome: plan?.isMonochrome == true,
            suggestion: plan?.hasSuggestions == true,
            smiling: analysis.prominentFaces().contains { ($0.smile ?? 0) >= 0.5 },
            handsRaised: (analysis.handsRaised ?? 0) > 0,
            subjectExposure: plan?.has(.exposureFromSubject) == true,
            protectedBlacks: plan?.has(.protectedBlacks) == true
        )
    }
}
