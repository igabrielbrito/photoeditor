#if DEMO
import AppKit
import PhotoEditorCore
import PhotoEditorModel

/// `--import-test <pasta>`: usa o app de verdade, do cartão ao XMP, e anota o
/// que aconteceu em `resultado.txt`, nessa pasta. Os dados também ficam nela.
///
/// O CI faz o papel da pessoa (`scripts/importacao.sh`): liga um cartão de
/// mentira quando o app pede, abre o app de novo e confere os arquivos. São
/// três partes, uma por vez que o app abre:
/// 1. evento novo: copiar, soltar o cartão, analisar, escolher, gravar os XMP,
///    desfazer, ver com a edição, salvar o diagnóstico e revisar com as teclas,
///    o mouse e o trackpad;
/// 2. o mesmo cartão, agora com mais fotos, vai para o mesmo evento, e o app
///    cai no meio da análise;
/// 3. a análise continua de onde parou.
///
/// Um build em que isso falha não é publicado.
@MainActor
enum ImportTest {
    struct Problem: LocalizedError {
        var errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    private static let start = Date()
    private static var file: FileHandle?
    /// Todo aviso leva o ícone do app, e quem o entrega é um serviço do macOS que
    /// não responde nos Macs com Intel do GitHub: o teste ficaria parado no
    /// primeiro aviso. Com o nome do ícone, o macOS usa esta imagem.
    private static let icon = NSImage(contentsOf: SampleImages.drawing("icone", hue: 0.6, brightness: 0.8, blur: false, variant: 1))
    static var model: AppModel { .shared }

    static func startIfRequested() {
        guard let folder = AppInfo.testFolder else { return }
        let path = folder.appendingPathComponent("resultado.txt").path
        if !FileManager.default.fileExists(atPath: path) { _ = FileManager.default.createFile(atPath: path, contents: nil) }
        file = FileHandle(forWritingAtPath: path)
        _ = try? file?.seekToEnd()
        icon?.setName(NSImage.applicationIconName)
        Task {
            do {
                try await run(in: folder)
                note("fim")
                NSApp.terminate(nil)
            } catch {
                // Continua aberto: o CI fotografa a tela antes de fechar.
                note("FALHOU: \(error.localizedDescription)")
            }
        }
    }

    private static func run(in folder: URL) async throws {
        try await wait(30, for: "o app abrir") { model.isReady }
        model.preferences.destinationRootPath = folder.appendingPathComponent("Fotos", isDirectory: true).path
        guard let event = model.sessions.first else { return try await newEvent(in: folder) }
        if event.canContinue { try await continueAnalysis(of: event.id) } else { try await morePhotos(for: event.id) }
    }

    // MARK: - 1. Evento novo

    private static func newEvent(in folder: URL) async throws {
        note("parte 1: evento novo")
        let profile = try unwrap(model.currentProfile, "o app abriu sem perfil")
        let presets = folder.appendingPathComponent("Presets", isDirectory: true)
        try FileManager.default.createDirectory(at: presets, withIntermediateDirectories: true)
        try preset(named: "Palco", "crs:Contrast2012=\"+40\" crs:Vibrance=\"+23\" crs:Exposure2012=\"+0.30\"")
            .write(to: presets.appendingPathComponent("Palco.xmp"), atomically: true, encoding: .utf8)
        model.importPresets([presets], into: profile.id)
        try await wait(20, for: "o preset") { model.presets[profile.id]?.isEmpty == false && model.alert != nil }
        // Fecha o aviso, como quem clica em OK: com ele aberto, a tela de
        // importação não aparece.
        await pause(500)
        model.alert = nil
        await pause(500)

        let card = try await cardConnected(photos: 12, new: 12)
        let id = try await importPhotos(from: card, named: "Culto de Teste")
        try await analysisEnded(id, after: card)

        let session = try unwrap(model.session(id), "o evento sumiu")
        for photo in session.photos.sorted(by: { $0.id < $1.id }) { describe(photo) }
        try check(session.photos.count == 12, "o evento devia ter 12 fotos, e tem \(session.photos.count)")
        try check(Set(session.photos.map { $0.id.lowercased() }).count == 12, "duas fotos ficaram com o mesmo nome")
        try check(session.summary.failed == 1, "só o arquivo com defeito devia falhar, e falharam \(session.summary.failed)")
        try checkAnalysis(session)
        try await checkLightLater(session)
        try checkSequences(session)
        try checkSidecars(session)

        // Uma decisão chega ao XMP, e o desfazer também.
        let kept = try unwrap(session.photos.first { $0.analysis != nil && $0.verdict == .keep }, "nenhuma foto foi mantida")
        let before = rating(of: kept.id, in: session)
        model.setVerdict(.reject, for: [kept.id], in: id)
        try await wait(20, for: "a rejeição chegar ao XMP") { rating(of: kept.id, in: session) == -1 }
        try check(await model.undoNow() != nil, "⌘Z não desfez a decisão")
        try await wait(20, for: "o ⌘Z chegar ao XMP") { rating(of: kept.id, in: session) == before }
        note("decidir e desfazer: certo")

        // Ver a foto grande, de perto e com a edição.
        let url = session.folderURL.appendingPathComponent(kept.id)
        let large = try unwrap(await PreviewCache.shared.load(url), "a foto grande não abriu")
        let original = try unwrap(await PreviewCache.shared.loadOriginal(url), "a foto em tamanho real não abriu")
        let edit = try unwrap(await model.editPreview(of: kept, in: id), "a foto mantida ficou sem edição")
        let edited = try unwrap(await EditRenderer.image(large, with: edit), "a prévia da edição não foi montada")
        note("foto grande \(size(large)), tamanho real \(size(original)), com a edição \(size(edited))")

        let diagnostics = folder.appendingPathComponent("diagnostico.zip")
        model.saveDiagnostics(to: diagnostics)
        try await wait(30, for: "o diagnóstico") { model.alert != nil }
        try check(FileManager.default.fileExists(atPath: diagnostics.path), "o diagnóstico não foi salvo: \(model.alert?.message ?? "")")
        model.alert = nil

        try await checkExports(in: folder)
        try await review(id)
        try JSONEncoder().encode(decisions(in: unwrap(model.session(id), "o evento sumiu"))).write(to: folder.appendingPathComponent(decisionsName))
    }

    /// Uma pasta de exportação com fotos repetidas: conferir, mandar para o Lixo e
    /// trazer de volta, com arquivos JPEG de verdade.
    private static func checkExports(in folder: URL) async throws {
        let exports = folder.appendingPathComponent("Exportadas", isDirectory: true)
        func picture(_ variant: Int, light: Double = 0.34) -> URL { SampleImages.drawing("teste-\(variant)-\(Int(light * 100))", hue: Double(variant) * 0.17, brightness: light, blur: false, variant: variant) }
        func export(_ path: String, _ picture: URL, width: Int = 1800, quality: Double = 0.9, _ taken: String?, _ fraction: String = "", settings: String? = nil) throws {
            try check(PhotoAnalyzer.writeExport(of: picture, to: exports.appendingPathComponent(path), width: width, quality: quality, taken: taken, fraction: fraction, settings: settings), "não gravou a exportação \(path)")
        }
        let raw = "crs:RawFileName=\"IMG_0005.CR2\" crs:Exposure2012="
        // 1: igual nas duas entregas, com outra compressão. 2: editada de novo. 3 e 4: rajada.
        try export("Entrega 1/IMG_0001.jpg", picture(1), "2026:12:20 19:30:05", "42")
        try export("Entrega 1/IMG_0002.jpg", picture(2), "2026:12:20 19:31:00", "10")
        try export("Entrega 1/IMG_0003.jpg", picture(3), "2026:12:20 19:32:00", "10")
        try export("Entrega 1/IMG_0004.jpg", picture(3), "2026:12:20 19:32:00", "28")
        // 5: um ajuste tão pequeno que só os dados do Lightroom mostram. 6: a mesma em dois tamanhos. 7: sem nenhum dado.
        try export("Entrega 1/IMG_0005.jpg", picture(5), "2026:12:20 19:33:00", "55", settings: raw + "\"+0.30\"")
        try export("Entrega 1/IMG_0006.jpg", picture(6), "2026:12:20 19:34:00", "66")
        try export("Entrega 1/IMG_0007.jpg", picture(7), nil)
        await pause(1100)
        try export("Entrega 2/IMG_0001-2.jpg", picture(1), quality: 0.7, "2026:12:20 19:30:05", "42")
        try export("Entrega 2/IMG_0002.jpg", picture(2, light: 0.5), "2026:12:20 19:31:00", "10")
        try export("Entrega 2/IMG_0005.jpg", picture(5), "2026:12:20 19:33:00", "55", settings: raw + "\"+0.35\"")
        try export("Entrega 2/IMG_0006.jpg", picture(6), width: 900, "2026:12:20 19:34:00", "66")
        try export("Entrega 2/IMG_0007-2.jpg", picture(7), nil)

        let previous = model.selection
        model.checkExports(in: exports)
        try await wait(60, for: "a conferência das exportações") { model.exports.stage == .ready }
        let found = Dictionary(uniqueKeysWithValues: model.exports.groups.map { ($0.photos[0].stem, $0) })
        note("exportações: " + found.keys.sorted().map { "\($0) \(found[$0]?.question.map { "\($0)" } ?? "iguais")" }.joined(separator: ", "))
        try check(found.keys.sorted() == ["IMG_0001", "IMG_0002", "IMG_0005", "IMG_0006", "IMG_0007"], "as repetidas não são as esperadas")
        try check(found["IMG_0001"]?.question == nil && found["IMG_0007"]?.question == nil, "as cópias iguais deviam ser reconhecidas")
        try check(found["IMG_0002"]?.question == .edits && found["IMG_0005"]?.question == .edits, "as editadas de novo deviam ficar para você escolher")
        try check(found["IMG_0006"]?.question == .sizes, "o outro tamanho devia ficar para você escolher")
        let leaving = model.exports.leaving.map(\.path).sorted()
        try check(leaving == ["Entrega 2/IMG_0001-2.jpg", "Entrega 2/IMG_0007-2.jpg"], "iam sair as erradas: \(leaving)")

        func isThere(_ path: String) -> Bool { FileManager.default.fileExists(atPath: exports.appendingPathComponent(path).path) }
        await model.trashExports()
        try check(model.alert == nil, "o Lixo não aceitou: \(model.alert?.message ?? "")")
        try check(!leaving.contains(where: isThere) && isThere("Entrega 1/IMG_0001.jpg"), "as repetidas não foram para o Lixo")
        try check(model.exports.copies.isEmpty && model.exports.questions.count == 3, "a conferência não viu que elas saíram")
        try check(await model.undoNow() != nil && leaving.allSatisfy(isThere), "⌘Z não trouxe as fotos do Lixo")
        note("exportações repetidas: no Lixo e de volta")
        model.selection = previous
    }

    /// As suas decisões, para conferir quando o app abrir de novo.
    private static let decisionsName = "decisoes.json"

    private static func decisions(in session: ImportSession) -> [String: Verdict] {
        Dictionary(uniqueKeysWithValues: session.photos.compactMap { photo in photo.override.map { (photo.id, $0) } })
    }

    // MARK: - A revisão, com as teclas

    /// O que você faz em todo evento: abre a revisão e decide.
    private static func review(_ id: UUID) async throws {
        // Sem a janela de atalhos, que aparece na primeira vez.
        UserDefaults.standard.set(true, forKey: "reviewShortcutsShown")
        let queue = model.reviewQueue(.all, of: id)
        try check(queue.count >= 11, "a fila da revisão devia ter todas as fotos, e tem \(queue.count)")
        model.requestReview(id, scope: .all, startID: queue[0])
        try unwrap(MainWindow.review, "a janela principal não abriu")(id)
        try await wait(20, for: "a janela de revisão") { NSApp.windows.contains { $0.isReview && $0.isVisible } }
        let window = try unwrap(NSApp.windows.first { $0.isReview && $0.isVisible }, "a janela de revisão fechou")
        window.makeKeyAndOrderFront(nil)
        await pause(2500)
        note("revisão aberta")
        await pause(3000)

        func decision(_ index: Int) -> Verdict? { model.session(id)?.photos.first { $0.id == queue[index] }?.override }
        press(.x, in: window)
        try await wait(5, for: "a tecla X rejeitar a 1ª foto") { decision(0) == .reject }
        press(.z, in: window)
        try await wait(5, for: "a tecla Z desfazer") { decision(0) == nil }
        await pause(300)
        press(.p, in: window)
        try await wait(5, for: "a tecla P manter a 1ª foto") { decision(0) == .keep }
        press(.right, in: window)
        try await wait(5, for: "a tecla → manter a 2ª foto") { decision(1) == .keep }
        press(.down, in: window)
        await pause(300)
        press(.left, in: window)
        try await wait(5, for: "a tecla ← rejeitar a 4ª foto") { decision(3) == .reject }
        try check(decision(2) == nil, "a tecla ↓ devia passar da 3ª foto sem decidir")
        press(.up, in: window)
        await pause(300)
        press(.u, in: window)
        try await wait(5, for: "a tecla U voltar a 4ª foto à decisão do app") { decision(3) == nil }

        // Segurar E mostra a edição, e F mostra o rosto de perto.
        press(.down, in: window)
        await pause(1500)
        for (key, name) in [(Key.e, "com a edição"), (Key.f, "de perto")] {
            press(key, isDown: true, in: window)
            await pause(1500)
            note("revisão \(name)")
            await pause(3000)
            press(key, isDown: false, in: window)
            await pause(500)
        }
        // As duas que as teclas deixaram sem decisão, e as seguintes.
        press(.up, in: window)
        press(.up, in: window)
        await pause(500)
        try await gestures(in: window, event: id, queue: queue, from: 2)
        press(.escape, in: window)
        try await wait(5, for: "Esc fechar a revisão") { !NSApp.windows.contains { $0.isReview && $0.isVisible } }
        let session = try unwrap(model.session(id), "o evento sumiu")
        try await wait(20, for: "as decisões chegarem ao XMP") { rating(of: queue[0], in: session) != -1 && rating(of: queue[1], in: session) != -1 }
        note("teclas da revisão: certas")
    }

    private enum Key: UInt16 {
        case x = 7, z = 6, p = 35, u = 32, e = 14, f = 3, escape = 53, left = 123, right = 124, down = 125, up = 126

        var characters: String {
            switch self {
            case .left: return "\u{F702}"
            case .right: return "\u{F703}"
            case .down: return "\u{F701}"
            case .up: return "\u{F700}"
            case .escape: return "\u{1B}"
            default: return "\(self)"
            }
        }
    }

    /// Aperta e solta uma tecla na janela, como o teclado faria.
    private static func press(_ key: Key, in window: NSWindow) {
        press(key, isDown: true, in: window)
        press(key, isDown: false, in: window)
    }

    private static func press(_ key: Key, isDown: Bool, in window: NSWindow) {
        let isArrow = [.left, .right, .down, .up].contains(key)
        guard let event = NSEvent.keyEvent(
            with: isDown ? .keyDown : .keyUp,
            location: .zero,
            modifierFlags: isArrow ? [.function, .numericPad] : [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            characters: key.characters,
            charactersIgnoringModifiers: key.characters,
            isARepeat: false,
            keyCode: key.rawValue
        ) else { return }
        NSApp.sendEvent(event)
    }

    // MARK: - 2. Mais fotos, e o app cai

    private static func morePhotos(for id: UUID) async throws {
        note("parte 2: mais fotos no mesmo evento")
        try await checkMemory(of: id, photos: 12)
        let card = try await cardConnected(photos: 20, new: 8)
        let target = try await importPhotos(from: card, named: "Outro evento")
        try check(target == id, "as fotos novas deviam ir para o evento que já existe")
        try await wait(120, for: "a análise das fotos novas") {
            guard let job = model.jobs[id], job.phase == .analyzing else { return false }
            return job.completed >= 2
        }
        note("o app cai no meio da análise, na foto \(model.jobs[id]?.completed ?? 0) de \(model.jobs[id]?.total ?? 0)")
        kill(getpid(), SIGKILL)
    }

    // MARK: - 3. Continuar

    private static func continueAnalysis(of id: UUID) async throws {
        note("parte 3: continuar de onde parou")
        try await checkMemory(of: id, photos: 20)
        let waiting = model.session(id)?.summary.waiting ?? 0
        note("faltavam \(waiting) fotos")
        try check(waiting > 0, "a queda foi no meio da análise, e o app acha que não falta nada")
        model.resume(id)
        try await analysisEnded(id, after: nil)
        let session = try unwrap(model.session(id), "o evento sumiu")
        for photo in session.photos.sorted(by: { $0.id < $1.id }) { describe(photo) }
        try check(session.photos.count == 20 && session.summary.failed == 1, "o evento devia terminar com 20 fotos e 1 com defeito, e tem \(session.photos.count) e \(session.summary.failed)")
        try checkAnalysis(session)
        try checkSidecars(session)
    }

    // MARK: - Passos

    private static func cardConnected(photos: Int, new: Int) async throws -> CameraCard {
        note("pode ligar o cartão")
        try await wait(90, for: "o cartão aparecer no app") { model.cards.first?.contents != nil }
        let card = model.cards[0]
        let contents = try unwrap(card.contents, "o cartão não foi lido")
        note("cartão \(card.name): \(Format.photos(contents.photos)), \(contents.newPhotos) novas, \(Format.size(contents.bytes))")
        try check(contents.photos == photos && contents.newPhotos == new, "o cartão devia ter \(photos) fotos, \(new) delas novas")
        try check(Volume.isCard(holding: card.dcim), "o app não percebeu que a pasta fica num cartão")
        return card
    }

    /// O mesmo que a tela de importação faz ao clicar em Importar.
    private static func importPhotos(from card: CameraCard, named name: String) async throws -> UUID {
        model.requestImport(card: card)
        // A tela abre de verdade (e o CI a fotografa).
        await pause(4000)
        let request = try unwrap(model.importRequest, "a tela de importação não abriu")
        var draft = try unwrap(model.draft(for: request), "a importação abriu sem perfil")
        draft.read(await model.contents(of: request, profile: draft.profile), events: model.appendableSessions)
        note("sugestão do app: \(draft.target.map { "juntar a \($0.eventName)" } ?? draft.name)")
        draft.ejects = true
        if draft.target == nil { draft.eventName = name }
        let folder: URL
        if let event = draft.target {
            folder = event.folderURL
        } else if case let .free(new) = model.destination(eventName: draft.name, date: draft.eventDate) {
            folder = new
        } else {
            throw Problem("a pasta do evento novo já existia")
        }
        try check(draft.canStart(freeSpace: Volume.freeSpace(at: folder)), "o app não deixou importar: \(draft.detail(freeSpace: Volume.freeSpace(at: folder)))")
        model.importRequest = nil
        return try unwrap(model.startImport(draft, folder: folder), "a importação não começou")
    }

    private static func analysisEnded(_ id: UUID, after card: CameraCard?) async throws {
        if let card {
            try await wait(90, for: "a cópia terminar e o cartão sair") { model.cards.isEmpty && !FileManager.default.fileExists(atPath: card.dcim.path) }
            note("o cartão saiu com \(model.session(id)?.summary.waiting ?? 0) fotos ainda por analisar")
        }
        try await wait(240, for: "a análise terminar") { !model.isBusy(id) }
        let session = try unwrap(model.session(id), "o evento sumiu")
        try check(session.status == .ready, "a análise parou: \(model.jobs[id].map { "\($0.phase)" } ?? "sem motivo")")
        try check(await model.loadPhotos(of: id), "as fotos do evento não abriram")
        let timings = session.timings
        note("pronto: \(Format.kept(session.summary.kept)), \(Format.rejected(session.summary.rejected)), \(session.summary.failed) com erro; cópia \(Format.seconds(timings?.copySeconds ?? 0)), análise \(Format.seconds(timings?.analysisSeconds ?? 0))")
        if let alert = model.alert { note("aviso na tela: \(alert.title)") }
    }

    // MARK: - Conferências

    /// O que estava salvo volta igual quando o app abre de novo.
    private static func checkMemory(of id: UUID, photos: Int) async throws {
        try check(await model.loadPhotos(of: id), "as fotos do evento não abriram")
        let session = try unwrap(model.session(id), "o evento sumiu")
        try check(session.photos.count == photos, "o evento devia ter \(photos) fotos, e tem \(session.photos.count)")
        let saved = try JSONDecoder().decode([String: Verdict].self, from: Data(contentsOf: unwrap(AppInfo.testFolder, "sem pasta").appendingPathComponent(decisionsName)))
        try check(!saved.isEmpty && decisions(in: session) == saved, "as suas decisões não voltaram iguais: eram \(saved.count), e são \(decisions(in: session).count)")
        try check(session.photos.filter { $0.analysis?.featurePrint != nil }.count >= 11, "a análise não foi salva")
    }

    private static func checkAnalysis(_ session: ImportSession) throws {
        for photo in session.photos {
            guard let analysis = photo.analysis else { continue }
            try check((analysis.featurePrint?.count ?? 0) > 100, "\(photo.id): sem a impressão da cena (Vision)")
            try check(analysis.meteringVersion == 2, "\(photo.id): a luz não foi medida no RAW")
            try check(analysis.asShotTemperature != nil, "\(photo.id): sem a temperatura da câmera")
            try check(analysis.captureDate != nil && analysis.cameraSerial != nil && analysis.lensModel != nil && analysis.iso == 1600, "\(photo.id): faltam dados da câmera")
            try check(photo.isDecided, "\(photo.id): ficou sem decisão")
            try check(FileManager.default.fileExists(atPath: model.place.thumbnails(for: session.id).appendingPathComponent(photo.id + ".jpg").path), "\(photo.id): sem miniatura")
        }
        // Nem a quase preta nem a estourada são das melhores do evento.
        for photo in session.photos where ["19:40:00.0", "19:33:00.0"].contains(photo.analysis?.captureDate.map(clock)) {
            try check(photo.decision?.isHighlight != true, "\(photo.id): virou destaque com essa luz")
        }
    }

    /// De cada sequência fica a nítida, em cada câmera.
    /// Quem escolhe primeiro mede a luz do RAW só na hora de editar: o resultado
    /// tem que ser o mesmo de uma análise completa.
    private static func checkLightLater(_ session: ImportSession) async throws {
        let folder = session.folderURL
        let names = session.photos.filter { $0.analysis?.meteringVersion == 2 }.prefix(3).map(\.id)
        try check(!names.isEmpty, "nenhuma foto teve a luz medida no RAW")
        try await Task.detached {
            let whole = PhotoAnalyzer(thumbnailsFolder: nil, measureFocus: true, quick: false)
            let dark = PhotoAnalyzer(thumbnailsFolder: nil, measureFocus: true, quick: false, measuresLight: false)
            var times = [0.0, 0, 0]
            for name in names {
                let url = folder.appendingPathComponent(name)
                var start = Date()
                func lap(_ index: Int) {
                    times[index] += Date().timeIntervalSince(start)
                    start = Date()
                }
                let full = try whole.analyze(url, id: name)
                lap(0)
                let first = try dark.analyze(url, id: name)
                lap(1)
                let later = try unwrap(dark.measureLight(url, analysis: first), "a luz de \(name) não foi medida depois")
                lap(2)
                try check(first.meteringVersion != 2, "a primeira análise de \(name) já tinha a luz do RAW")
                try check(later.exposure == full.exposure && later.meteringVersion == 2, "a luz de \(name), medida depois, ficou diferente")
                try check(later.asShotTemperature == full.asShotTemperature && later.asShotTint == full.asShotTint, "a cor de \(name), medida depois, ficou diferente")
                let gap = abs((later.subject?.meanLuma ?? 0) - (full.subject?.meanLuma ?? 0))
                try check(gap < 0.01, "a luz do assunto de \(name), medida depois, ficou diferente (\(gap))")
            }
            let seconds = times.map { String(format: "%.2f s", $0 / Double(names.count)) }
            await note("por foto: completa \(seconds[0]), para escolher \(seconds[1]), luz depois \(seconds[2])")
        }.value
    }

    private static func checkSequences(_ session: ImportSession) throws {
        func photo(_ time: String, _ camera: String) -> SessionPhoto? {
            session.photos.first { $0.analysis?.cameraSerial == camera && $0.analysis?.captureDate.map(clock) == time }
        }
        for (sharp, others, camera) in [("19:30:00.3", ["19:30:00.0", "19:30:00.6"], "101010"), ("19:36:00.0", ["19:36:00.4"], "101010"), ("19:36:00.1", ["19:36:00.5"], "202020")] {
            let best = try unwrap(photo(sharp, camera), "a foto das \(sharp) da câmera \(camera) não está no evento")
            try check(best.verdict == .keep, "\(best.id): a nítida da sequência foi rejeitada")
            for time in others {
                let other = try unwrap(photo(time, camera), "a foto das \(time) da câmera \(camera) não está no evento")
                try check(other.verdict == .reject, "\(other.id): a desfocada da sequência foi mantida")
            }
        }
    }

    private static func checkSidecars(_ session: ImportSession) throws {
        for photo in session.photos where photo.analysis != nil {
            let written = try unwrap(rating(of: photo.id, in: session), "\(photo.id): sem XMP")
            let expected = photo.verdict == .reject ? -1 : (photo.decision?.isHighlight == true ? 2 : 1)
            try check(written == expected, "\(photo.id): o XMP devia ter nota \(expected), e tem \(written)")
            if photo.verdict == .keep {
                try check(text(of: photo.id, in: session).contains("Vibrance=\"+23\""), "\(photo.id): o preset não chegou ao XMP")
            }
        }
        note("XMP: notas e preset certos")
    }

    // MARK: - Ferramentas

    private static func describe(_ photo: SessionPhoto) {
        guard let analysis = photo.analysis else {
            note("  \(photo.id): \(photo.error ?? "sem análise")")
            return
        }
        let decision = photo.decision
        var parts = [photo.id, analysis.captureDate.map(clock) ?? "sem hora", photo.verdict.rawValue]
        if decision?.isHighlight == true { parts.append("destaque") }
        parts += (photo.effectiveDecision?.allReasons ?? []).map(\.rawValue)
        parts.append("nitidez " + Format.decimal(analysis.sharpness))
        if let focus = decision?.focus { parts.append("foco " + Format.decimal(focus)) }
        parts.append("rostos \(analysis.faces.count)")
        parts.append("pessoas \(analysis.peopleCount ?? 0)")
        parts.append("luz " + Format.decimal(analysis.exposure.meanLuma))
        parts.append("\(Int(analysis.asShotTemperature ?? 0)) K")
        parts.append("exposição " + (photo.plan?.settings["Exposure2012"] ?? "—"))
        if let sequence = decision?.sequenceID { parts.append("sequência \(sequence)") }
        note("  " + parts.joined(separator: " · "))
    }

    private static func sidecar(of photo: String, in session: ImportSession) -> URL {
        Sidecar.sidecarURL(for: session.folderURL.appendingPathComponent(photo))
    }

    private static func text(of photo: String, in session: ImportSession) -> String {
        (try? String(contentsOf: sidecar(of: photo, in: session), encoding: .utf8)) ?? ""
    }

    private static func rating(of photo: String, in session: ImportSession) -> Int? {
        try? Sidecar.parse(text(of: photo, in: session)).rating
    }

    /// "19:30:00.3"
    private static func clock(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss.S"
        return formatter.string(from: date.addingTimeInterval(0.02))
    }

    private static func size(_ image: NSImage) -> String { "\(Int(image.size.width)) × \(Int(image.size.height))" }

    private static func preset(named name: String, _ values: String) -> String {
        """
        <x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
        <rdf:Description rdf:about="" xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/" crs:PresetType="Normal" crs:UUID="00000000000000000000000000000001" crs:ProcessVersion="15.4" \(values) crs:HasSettings="True">
        <crs:Name><rdf:Alt><rdf:li xml:lang="x-default">\(name)</rdf:li></rdf:Alt></crs:Name></rdf:Description></rdf:RDF></x:xmpmeta>
        """
    }

    static func note(_ text: String) {
        file?.write(Data("\(Format.decimal(Date().timeIntervalSince(start), digits: 1)) s  \(text)\n".utf8))
    }

    static func pause(_ milliseconds: Int) async {
        try? await Task.sleep(for: .milliseconds(milliseconds))
    }

    private static func wait(_ seconds: Double, for what: String, _ condition: () -> Bool) async throws {
        let limit = Date().addingTimeInterval(seconds)
        while !condition() {
            guard Date() < limit else { throw Problem("passou do tempo esperando \(what)\(model.alert.map { " (aviso na tela: \($0.title). \($0.message))" } ?? "")") }
            await pause(20)
        }
    }

    nonisolated static func check(_ condition: Bool, _ problem: String) throws {
        if !condition { throw Problem(problem) }
    }

    private nonisolated static func unwrap<Value>(_ value: Value?, _ problem: String) throws -> Value {
        guard let value else { throw Problem(problem) }
        return value
    }
}
#endif
