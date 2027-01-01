#if DEMO
import Foundation
import PhotoEditorCore
import PhotoEditorModel

/// Dados de exemplo para `--demo`: um cartão conectado, eventos com fotos
/// analisadas e um perfil com presets. Usado para capturas de tela e para
/// testar a interface sem cartão nem fotos de verdade. Só no canal Dev.
///
/// `--screen <tela>` escolhe a tela inicial (as telas estão em `open`), e
/// `--photos <n>`, o tamanho do evento principal.
@MainActor
enum DemoData {
    /// Mantém a simulação viva enquanto o app roda.
    private static var activeSimulator: AnalysisSimulator?

    static func install(_ model: AppModel) {
        // Só a pasta do modo demonstração (`AppInfo.place` é outro neste modo).
        try? FileManager.default.removeItem(at: model.place.support.appendingPathComponent("Sessions", isDirectory: true))

        guard let first = model.profiles.first else { return }
        installPresets(in: first, model: model)
        guard let profile = model.profiles.first else { return }
        let presets = model.presets[profile.id] ?? []

        let calendar = Calendar.current
        let sunday = calendar.nextDate(after: Date().addingTimeInterval(-8 * 86400), matching: DateComponents(hour: 19, minute: 30, weekday: 1), matchingPolicy: .nextTime) ?? Date()
        let wednesday = calendar.nextDate(after: sunday.addingTimeInterval(-7 * 86400), matching: DateComponents(hour: 20, minute: 0, weekday: 4), matchingPolicy: .nextTime) ?? Date()

        let main = makeSession(name: "Culto Domingo Noite", date: sunday, count: AppInfo.argument("--photos").flatMap(Int.init) ?? 640, seed: 1, cameras: DemoDay.cameras, reviewed: 0.38, profile: profile, presets: presets, in: model)
        let older = makeSession(name: "Culto Quarta Noite", date: wednesday, count: 36, seed: 7, reviewed: 1, profile: profile, presets: presets, in: model)
        var running = makeSession(name: "Conferência de Jovens", date: Date(), count: 48, seed: 13, reviewed: 0, profile: profile, presets: presets, in: model)
        running.status = .analyzing
        for index in running.photos.indices where index >= 28 {
            running.photos[index].analysis = nil
            running.photos[index].decision = nil
            running.photos[index].plan = nil
        }
        running.refreshSummary()

        model.sessions = [running, main, older]
        // O que o app aprendeu com as revisões (como depois de revisar alguns eventos).
        let demoModel = SelectionModel(ensemble: TreeEnsemble.fit(rows: [[0], [1]], targets: [0, 1]), threshold: 0.5, margin: 0.1, labels: 3016, kept: 1870, rejected: 1146, accuracy: 0.87, rulesAccuracy: 0.71)
        model.selectionLearning[profile.id] = SelectionLearningState(outcome: .trained(demoModel))
        // Fotos deste evento já editadas no Lightroom (mostra o aviso para aprender).
        model.lightroomEdits[main.id] = 12
        // Outros perfis (sem eventos ainda: capa com o ícone).
        if model.profiles.count == 1 {
            for (name, symbol, prefix) in [("Retratos em estúdio", "person.crop.square", "Ensaio"), ("Casamentos", "heart", "Casamento")] {
                var extra = model.addProfile()
                extra.name = name
                extra.symbol = symbol
                extra.eventNamePrefix = prefix
                model.save(extra)
            }
        }
        model.jobs[running.id] = JobProgress(phase: .analyzing, completed: 28, total: 48, phaseStartedAt: Date().addingTimeInterval(-40))

        let shot = Date().addingTimeInterval(-4 * 3600)
        model.cards = [CameraCard(
            volume: URL(fileURLWithPath: "/Volumes/EOS_DIGITAL"),
            name: "EOS_DIGITAL",
            contents: SourceContents(
                photos: 842, bytes: 21_400_000_000, newPhotos: 806, newBytes: 20_500_000_000,
                firstDate: shot, lastDate: shot.addingTimeInterval(2 * 3600), eventDate: shot,
                imported: [SourceContents.Imported(eventName: older.eventName, folderPath: older.folderPath, photos: 36, importedAt: wednesday)]
            )
        )]
        open(AppInfo.argument("--screen") ?? "home", in: model, main: main.id, running: running.id, profile: profile.id)
    }

    /// Cada tela das capturas do CI.
    private static func open(_ screen: String, in model: AppModel, main: UUID, running: UUID, profile: UUID) {
        model.selection = .home
        UserDefaults.standard.set(screen == "lanes", forKey: "timelineLanes")
        // Um evento da semana passada que ainda não ensina o perfil.
        if let past = model.sessions.last(where: { $0.id != main && $0.id != running }), screen == "home" || screen == "lesson" {
            model.lessons = [EventLesson(
                id: past.id, eventName: past.eventName, profileName: model.profile(profile)?.name ?? "",
                reviews: 36, corrections: 14, selection: ["foco mínimo"], editing: ["sem P&B"]
            )]
        }
        switch screen {
        case "first":
            // Primeira vez: nada importado ainda.
            model.sessions = []
            model.cards = []
            model.jobs = [:]
            model.exampleCounts = [:]
        case "session":
            model.selection = .session(main)
        case "board", "part", "coverage", "event-profile":
            if let index = model.sessions.firstIndex(where: { $0.id == main }) {
                if screen != "event-profile" { chooseFirst(&model.sessions[index], profile: model.profile(profile)) }
                model.lightroomEdits[main] = nil
            }
            model.selection = .session(main)
            Demo.opensPart = screen == "part"
            if screen == "coverage" { Demo.sheet = .coverage }
            if screen == "event-profile" { Demo.sheet = .profile }
        case "timeline", "lanes":
            // O ponteiro em cima da linha do tempo.
            model.selection = .session(main)
            Demo.timelinePlace = screen == "lanes" ? 0.78 : 0.47
        case "clocks":
            // A segunda câmera com o relógio errado, como sai do cartão.
            if let index = model.sessions.firstIndex(where: { $0.id == main }) { model.sessions[index].setClocks([:]) }
            model.selection = .session(main)
            Demo.sheet = .clocks
        case "picks":
            model.selection = .session(main)
            Demo.sheet = .picks
        case "report", "report-all":
            model.selection = .session(main)
            Demo.sheet = .report
            Demo.reportPart = screen == "report" ? .event : .all
        case "conclude", "concluded":
            // Tudo revisado: só falta concluir.
            if let index = model.sessions.firstIndex(where: { $0.id == main }) {
                for photo in model.sessions[index].photos.indices where model.sessions[index].photos[photo].override == nil {
                    model.sessions[index].photos[photo].override = model.sessions[index].photos[photo].verdict
                }
                model.sessions[index].openedInLightroomAt = Date()
                model.sessions[index].refreshSummary()
            }
            model.lightroomEdits[main] = nil
            model.selection = .session(main)
            if screen == "conclude" { Demo.sheet = .conclude } else { Task { await model.conclude(main) } }
        case "lesson":
            Demo.opensLesson = true
        case "several":
            model.selection = .session(main)
            Demo.selectsSeveral = true
        case "selection":
            model.selection = .session(main)
            Demo.opensSelection = true
        case "edit":
            model.selection = .session(main)
            Demo.opensEditing = true
        case "lightroom":
            // O Lightroom aberto ainda não leu o que mudou, e há fotos só no iCloud.
            if let index = model.sessions.firstIndex(where: { $0.id == main }) {
                model.sessions[index].openedInLightroomAt = Date().addingTimeInterval(-1800)
                model.sessions[index].sidecarsUpdatedAt = Date().addingTimeInterval(-60)
            }
            model.lightroomRunning = true
            model.lightroomLaunchedAt = Date().addingTimeInterval(-3600)
            model.cloudOnly[main] = 18
            model.selection = .session(main)
        case "preview":
            model.selection = .session(main)
            Demo.opensPreview = true
        case "review":
            // Revisão (janela própria), com a tira de miniaturas e os atalhos.
            model.selection = .session(main)
            Demo.opensReview = true
            Demo.showsReviewKeys = true
        case "review-edit":
            model.selection = .session(main)
            Demo.opensReview = true
            Demo.showsEdit = true
        case "progress":
            model.selection = .session(running)
            // Importação simulada: a tela de análise e o brilho ficam vivos.
            let simulator = AnalysisSimulator(total: 72)
            simulator.loops = false
            simulator.onUpdate = { [weak model] progress, live in
                guard let model, progress.phase != .done else { return }
                model.jobs[running] = progress
                model.live[running] = live
            }
            simulator.start()
            activeSimulator = simulator
        case "done":
            // O "Pronto" da análise, com uma foto que não abriu.
            if let index = model.sessions.firstIndex(where: { $0.id == main }) {
                var live = LiveAnalysis()
                live.summary = EventProcessor.summary(of: model.sessions[index], presetNames: Dictionary((model.presets[profile] ?? []).map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first }))
                live.summary?.failures = ["arquivo com defeito": 1]
                model.live[main] = live
                model.jobs[main] = JobProgress(phase: .done, completed: model.sessions[index].summary.photos, total: model.sessions[index].summary.photos)
            }
            model.selection = .session(main)
        case "import", "import-options":
            Demo.importStep = screen == "import" ? 0 : 1
            if let card = model.cards.first { model.requestImport(card: card) }
        case "profiles":
            model.selection = .profiles
        case "exports":
            model.exports = demoExports()
            model.selection = .exports
        case "precision", "scenes":
            model.selection = .profiles
            Demo.scrollTarget = screen
        case "training":
            // Treino em andamento: o brilho da borda acende fora da tela de análise.
            model.selection = .profiles
            Demo.scrollTarget = "precision"
            model.training = TrainingState(profileID: profile, stage: "Treinando com as suas fotos", fraction: 0.45, startedAt: Date().addingTimeInterval(-30))
        case "training-hud":
            // Treino em segundo plano visto de outra tela.
            model.training = TrainingState(profileID: profile, stage: "Treinando com as suas fotos", fraction: 0.45, startedAt: Date().addingTimeInterval(-30))
        case "update":
            model.updater.showDemo()
        case "settings": Demo.settingsTab = .general
        case "settings-review": Demo.settingsTab = .review
        case "settings-analysis": Demo.settingsTab = .analysis
        case "settings-data": Demo.settingsTab = .data
        case "shortcuts":
            Demo.opensShortcuts = true
        default:
            break
        }
    }

    // MARK: - Sessões

    /// O evento como fica quando você escolhe primeiro: com a prévia, sem edição.
    private static func chooseFirst(_ session: inout ImportSession, profile: Profile?) {
        guard let profile else { return }
        session.kind = .service
        session.choosesFirst = true
        for index in session.photos.indices {
            session.photos[index].setPlan(nil)
            session.photos[index].override = nil
            session.photos[index].decision = nil
        }
        let decisions = EventProcessor.select(in: session, settings: profile.culling, output: profile.output, learned: nil)
        for index in session.photos.indices { session.photos[index].decision = decisions[session.photos[index].id] }
        session.refreshSummary()
    }

    /// Um evento com as fotos, as análises, as decisões e a pré-edição.
    /// - Parameter reviewed: quanto dele você já revisou, de 0 a 1.
    private static func makeSession(name: String, date: Date, count: Int, seed: UInt64, cameras: [DemoDay.Camera] = Array(DemoDay.cameras.prefix(1)), reviewed: Double, profile: Profile, presets: [LightroomPreset], in model: AppModel) -> ImportSession {
        var generator = SeededGenerator(seed: seed)
        let id = UUID()
        let thumbnails = model.place.thumbnails(for: id)
        try? FileManager.default.createDirectory(at: thumbnails, withIntermediateDirectories: true)

        let photos = DemoDay.shots(count, cameras: cameras, seed: seed).enumerated().map { index, shot -> SessionPhoto in
            let take = DemoDay.take(index, &generator)
            let look = take.isBlurry ? 10 : (take.isBlown ? 11 : (shot.moment * 3 + shot.burst) % 10)
            // Os desenhos se repetem (uma dúzia para cada parte do dia) e ficam guardados para a próxima vez.
            let drawing = SampleImages.drawing("dia-\(shot.part)-\(look)", hue: DemoDay.parts[shot.part].hue + Double(look % 5) * 0.018, brightness: take.isBlown ? 0.86 : 0.22 + Double(look % 4) * 0.06, blur: take.isBlurry, variant: look)
            try? FileManager.default.linkItem(at: drawing, to: thumbnails.appendingPathComponent(shot.name + ".jpg"))
            return SessionPhoto(id: shot.name, analysis: DemoDay.analysis(shot, index, take, start: date, &generator))
        }

        var session = ImportSession(
            id: id,
            eventName: name,
            folderPath: NSTemporaryDirectory() + EventNaming.folderName(eventName: name, date: date),
            profileID: profile.id,
            eventDate: date,
            status: .ready,
            photos: photos
        )
        for camera in cameras where cameras.count > 1 { session.photographers[camera.key] = camera.photographer }
        session.setClocks(Dictionary(uniqueKeysWithValues: cameras.filter { $0.clock != 0 }.map { ($0.key, -$0.clock) }))
        let analyses = session.photos.analyses
        let decisions = EventProcessor.select(analyses, settings: profile.culling, output: profile.output, learned: nil)
        // A pré-edição de verdade (preset do perfil, exposição pelo assunto, regras de cena).
        let plans = EditPlanner(presets: presets, examples: [], settings: profile.editing).planAll(analyses)
        for index in session.photos.indices {
            session.photos[index].decision = decisions[session.photos[index].id]
            var plan = plans[session.photos[index].id]
            // Conferência dupla: os dois métodos discordaram nesta foto.
            if index % 12 == 7, var disputed = plan, let other = presets.first(where: { $0.id != disputed.presetID && !Monochrome.isMonochrome($0) }) {
                disputed.needsReview = true
                disputed.notes = (disputed.notes ?? []) + [.methodsDisagree]
                disputed.alternatives = (disputed.alternatives ?? []) + [EditAlternative(reason: .otherPreset, presetID: other.id, settings: PresetTransfer.apply(disputed.settings, from: presets.first(where: { $0.id == disputed.presetID }), to: other), confidence: 0.41)]
                plan = disputed
            }
            session.photos[index].setPlan(plan)
        }
        // As primeiras fotos já revisadas (a revisão mostra o que falta).
        for index in session.photos.indices.prefix(Int(Double(count) * reviewed)) {
            session.photos[index].override = index % 9 == 3 ? .keep : session.photos[index].verdict
        }
        session.isLoaded = true
        session.refreshSummary()
        return session
    }

    // MARK: - Exportações

    /// Três entregas, com fotos que saíram mais de uma vez.
    private static func demoExports() -> ExportReview {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Exportadas", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        let start = Calendar.current.date(bySettingHour: 21, minute: 10, second: 0, of: Date().addingTimeInterval(-86400)) ?? Date()
        /// - Parameter light: outra luz é outra edição da mesma foto.
        func export(_ path: String, _ variant: Int, light: Double = 0.34, minute: Double, width: Int = 5472) -> ExportedPhoto? {
            let drawing = SampleImages.drawing("exporta-\(variant)-\(Int(light * 100))", hue: 0.08 + Double(variant) * 0.11, brightness: light, blur: false, variant: variant)
            let url = folder.appendingPathComponent(path)
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? FileManager.default.copyItem(at: drawing, to: url)
            guard let reading = PhotoAnalyzer.readExport(drawing) else { return nil }
            let date = start.addingTimeInterval(minute * 60)
            return ExportedPhoto(path: path, bytes: Int64(width) * 2100 + Int64(variant) * 90_000, createdAt: date, modifiedAt: date, width: width, height: width * 2 / 3,
                                 taken: String(format: "2026:12:27 19:%02d:%02d", 32 + variant, variant * 7 % 60), fraction: "4\(variant)", camera: "Canon EOS 6D", look: reading.look)
        }
        let photos = [
            export("Entrega 1/IMG_0214.jpg", 0, minute: 0), export("Entrega 2/IMG_0214.jpg", 0, minute: 42),
            export("Entrega 1/IMG_0231.jpg", 1, minute: 1), export("Entrega 2/IMG_0231.jpg", 1, minute: 42), export("Entrega 3/IMG_0231-2.jpg", 1, minute: 95),
            export("Entrega 2/IMG_0308.jpg", 2, minute: 43), export("Entrega 3/IMG_0308.jpg", 2, minute: 95),
            export("Entrega 1/IMG_0377.jpg", 3, light: 0.22, minute: 2), export("Entrega 3/IMG_0377.jpg", 3, light: 0.46, minute: 96),
            export("Entrega 1/IMG_0402.jpg", 4, minute: 2), export("Web/IMG_0402.jpg", 4, minute: 50, width: 2048)
        ].compactMap { $0 }
        var review = ExportReview(folder: folder)
        review.groups = ExportCheck.groups(photos)
        review.photos = 386
        review.stage = .ready
        return review
    }

    // MARK: - Presets

    private static func installPresets(in profile: Profile, model: AppModel) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("photoeditor-demo-presets", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let names = ["Palco Quente", "Palco Frio", "Louvor Suave", "Pregação Natural", "Preto e Branco"]
        for (index, name) in names.enumerated() {
            let xml = """
            <x:xmpmeta xmlns:x="adobe:ns:meta/">
             <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
              <rdf:Description rdf:about="" xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/"
               crs:PresetType="Normal" crs:UUID="DEMO\(index)" crs:ProcessVersion="15.4"
               crs:Contrast2012="+\(10 + index)" crs:Highlights2012="-40" crs:HasSettings="True"\(name == "Preto e Branco" ? " crs:ConvertToGrayscale=\"True\"" : "")>
               <crs:Name><rdf:Alt><rdf:li xml:lang="x-default">\(name)</rdf:li></rdf:Alt></crs:Name>
               <crs:Group><rdf:Alt><rdf:li xml:lang="x-default">Cultos</rdf:li></rdf:Alt></crs:Group>
              </rdf:Description>
             </rdf:RDF>
            </x:xmpmeta>
            """
            try? xml.write(to: folder.appendingPathComponent("\(name).xmp"), atomically: true, encoding: .utf8)
        }
        _ = try? model.profileStore.importPresets(from: [folder], into: profile.id)
        model.presets[profile.id] = model.profileStore.loadPresets(for: profile.id)
        installExamples(in: profile, model: model)
        if var updated = model.profile(profile.id) {
            updated.editing.defaultPresetID = "DEMO0"
            model.save(updated)
        }
    }
}

extension DemoData {
    /// Exemplos sintéticos (para a seção de precisão aparecer preenchida no modo demonstração).
    static func installExamples(in profile: Profile, model: AppModel) {
        let presets = model.profileStore.loadPresets(for: profile.id)
        guard !presets.isEmpty else { return }
        var generator = SeededGenerator(seed: 5)
        let sources = ["Culto Domingo Manhã", "Culto Domingo Noite", "Culto Quarta Noite", "Conferência"]
        var examples: [ExampleRecord] = []
        for index in 0..<120 {
            let preset = presets[index % min(3, presets.count)]
            var print = [Float](repeating: 0, count: 32)
            print[index % min(3, presets.count)] = 3
            for j in print.indices { print[j] += Float(Double.random(in: -0.3...0.3, using: &generator)) }
            let luma = Double.random(in: 0.15...0.5, using: &generator)
            let asShot = Double.random(in: 3600...5400, using: &generator)
            let iso = [800.0, 1600, 3200, 6400][index % 4]
            // Estilo por equipamento: textura na 6D, contraste nas teles, menos claridade na 35 mm.
            let camera = (index / 3) % 3 == 0 ? "Canon EOS 6D" : "Canon EOS 5D Mark III"
            let lens = ["EF35mm f/1.4L USM", "EF70-200mm f/2.8L IS II USM", "EF135mm f/2L USM", "EF50mm f/1.4 USM"][(index / 2) % 4]
            let noise = Double.random(in: -2...2, using: &generator)
            var settings = preset.settings
            settings.setNumber("Exposure2012", (preset.settings.double("Exposure2012") ?? 0) + 0.7 - 1.6 * luma + Double.random(in: -0.08...0.08, using: &generator))
            settings["WhiteBalance"] = "Custom"
            settings.setNumber("Temperature", Stats.kelvin(fromMired: Stats.mired(asShot) + 25))
            settings.setNumber("Tint", 8)
            settings.setNumber("Texture", (camera.hasSuffix("6D") ? 14 : 2) + noise)
            settings.setNumber("Contrast2012", (preset.settings.double("Contrast2012") ?? 0) + (lens.hasPrefix("EF70") || lens.hasPrefix("EF135") ? 9 : 0) + noise)
            settings.setNumber("Clarity2012", (lens.hasPrefix("EF35") ? 2 : 10) + noise)
            var example = ExampleRecord(
                id: "demo-\(index)",
                fileName: String(format: "IMG_%04ld.CR2", 1000 + index),
                featurePrint: print,
                iso: iso,
                meanLuma: luma,
                asShotTemperature: asShot,
                asShotTint: 3,
                cameraModel: camera,
                presetID: preset.id,
                settings: settings,
                source: sources[index % sources.count],
                usedDenoise: iso >= 3200
            )
            example.lensModel = lens
            example.aperture = lens.hasPrefix("EF35") || lens.hasPrefix("EF50") ? 1.4 : 2.8
            example.focalLength = lens.hasPrefix("EF35") ? 35 : (lens.hasPrefix("EF50") ? 50 : 135)
            // Eventos em datas diferentes (a avaliação separa os mais recentes).
            example.editedAt = Date().addingTimeInterval(-Double(index % sources.count) * 45 * 86_400)
            examples.append(example)
        }
        try? model.profileStore.saveExamples(examples, for: profile.id)
        model.exampleCounts[profile.id] = examples.count
        model.exampleCameras[profile.id] = CameraCount.merged([examples.map { CameraCount(identity: CameraIdentity(model: $0.cameraModel), count: 1) }])
        // Dois estilos: o seu (5D) e o dos voluntários (6D).
        let mine = PhotoStyle(name: "Meu estilo")
        let team = PhotoStyle(name: "Voluntários")
        let book = StyleBook(styles: [mine, team], assignments: ["model:Canon EOS 5D Mark III": mine.id, "model:Canon EOS 6D": team.id])
        if var updated = model.profile(profile.id) {
            updated.styleBook = book
            model.save(updated)
        }
        let context = PlanningContext(styleBook: book, recency: profile.editing.recency, now: Date())
        if let outcome = LearningTrainer.run(examples: examples, presets: presets, settings: profile.editing, context: context) {
            try? model.profileStore.saveModel(outcome.model, for: profile.id)
            try? model.profileStore.saveReport(outcome.report, for: profile.id)
            try? model.profileStore.saveCorrector(outcome.corrector, for: profile.id)
            model.reports[profile.id] = outcome.report
        }
    }
}
#endif
