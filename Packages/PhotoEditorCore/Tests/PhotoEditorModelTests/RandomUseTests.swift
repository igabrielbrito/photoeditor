import Foundation
import PhotoEditorTestSupport
import XCTest
@testable import PhotoEditorCore
@testable import PhotoEditorModel

/// O app usado ao acaso: decidir, ajustar, ⌘Z, editar no Lightroom, importar
/// mais, concluir, fechar e cair no meio, sem esperar uma coisa terminar para
/// fazer a outra. As regras valem em qualquer ordem: a sua decisão não muda
/// sozinha, a sua edição do Lightroom não é trocada sem você pedir, um evento
/// concluído não muda sem perguntar, o disco diz o mesmo que o app, e desfazer
/// tudo volta ao começo.
///
/// Uma semente dá sempre os mesmos passos. Para procurar mais:
/// `PE_SEED=15 PE_STEPS=80 PE_SHOW=1 swift test --filter RandomUseTests`.
final class RandomUseTests: XCTestCase {
    private static func number(_ name: String) -> Int? { ProcessInfo.processInfo.environment[name].flatMap(Int.init) }
    /// Estas cinco passam por todos os passos, até os raros.
    private var seeds: [Int] { Self.number("PE_SEED").map { [$0] } ?? [23, 26, 31, 32, 76] }
    private var steps: Int { Self.number("PE_STEPS") ?? 40 }

    /// Desfazer tudo volta ao começo, e refazer tudo volta ao fim.
    @MainActor
    func testUndoAndRedo() async throws {
        for seed in seeds {
            let run = try RandomUse(seed: seed, actions: RandomUse.Action.inTheApp)
            defer { run.stage.close() }
            try await run.start()
            let first = run.state()
            run.model.history = UndoHistory()
            run.model.historyChanged()
            try await run.use(steps)
            guard run.problems.isEmpty else { return run.report() }

            let last = run.state()
            var undone = 0
            while run.model.undoName != nil, run.problems.isEmpty {
                try await run.travel(back: true, agrees: true)
                undone += 1
            }
            try await run.everythingMoved("tudo desfeito", to: first)
            for _ in 0..<undone { try await run.travel(back: false, agrees: true) }
            try await run.everythingMoved("tudo refeito", to: last)
            run.report()
        }
    }

    /// Com o Lightroom no meio, e o app fechando nas piores horas.
    @MainActor
    func testWithLightroom() async throws {
        for seed in seeds {
            let run = try RandomUse(seed: seed + 1_000_000, actions: RandomUse.Action.allCases)
            defer { run.stage.close() }
            try await run.start()
            try await run.use(steps)
            run.report()
        }
    }
}

/// Um evento sendo usado, com uma cópia (fora do app) do que não pode mudar sem você pedir.
@MainActor
private final class RandomUse {
    enum Action: CaseIterable {
        case keep, reject, automatic, confirm, reviewAll, highlight, picks, clocks, culling, editing, redoEvent, version, undo, redo, wait, removeAndUndo, conclude, backToVersion
        // Com o Lightroom.
        case editInLightroom, rateInLightroom, comeBack, learn, importMore, analyzeAgain, quit, crash, folderAway

        static let inTheApp: [Action] = [.keep, .reject, .automatic, .confirm, .reviewAll, .highlight, .picks, .clocks, .culling, .editing, .redoEvent, .version, .undo, .redo, .wait, .removeAndUndo, .conclude, .backToVersion]

        /// O mais comum aparece mais.
        var weight: Int {
            switch self {
            case .keep, .reject, .undo: return 8
            case .wait, .culling, .editing, .editInLightroom, .comeBack: return 6
            case .automatic, .confirm, .version, .redo, .rateInLightroom: return 4
            case .highlight: return 3
            case .clocks, .conclude, .backToVersion, .quit, .crash: return 2
            case .reviewAll, .picks, .redoEvent, .removeAndUndo, .learn, .importMore, .analyzeAgain, .folderAway: return 1
            }
        }
    }

    let stage: Stage
    private var dice: Dice
    private let actions: [Action]
    private let name: String
    /// Como o evento marca as fotos: a regra de hoje, a dos eventos de antes
    /// da 0.11 (2 e 3 estrelas, com palavras-chave) ou 1 estrela nas rejeitadas.
    private let output: OutputSettings
    private var steps: [String] = []
    private(set) var problems: [String] = []

    private var id = UUID()
    private var otherProfile = UUID()
    /// As suas decisões, como você as deixou.
    private var decided: [String: Verdict] = [:]
    /// Notas dadas no Lightroom que o app ainda não leu.
    private var rated: [String: Verdict] = [:]
    /// As fotos editadas no Lightroom, com os ajustes como você deixou.
    private var edited: [String: DevelopSettings] = [:]
    /// As edições suas que você mandou trocar, pela pasta onde o app guardou os arquivos.
    private var replaced: [URL: [String: DevelopSettings]] = [:]
    /// Pode pedir para trocar as editadas no Lightroom.
    private var mayReplace = true
    /// Como o evento estava quando fechou, e em cada versão concluída.
    private var closed: State?
    private var versions: [UUID: State] = [:]

    init(seed: Int, actions: [Action]) throws {
        stage = try Stage()
        dice = Dice(seed)
        name = "semente \(seed)"
        output = [
            OutputSettings(),
            OutputSettings(writeKeywords: true, keptRating: 2, highlightRating: 3),
            OutputSettings(rejectMarking: .oneStar, keptRating: 2, highlightRating: 3)
        ][seed % 3]
        self.actions = actions.flatMap { Array(repeating: $0, count: $0.weight) }
    }

    var model: AppModel { stage.model }
    private var photos: [SessionPhoto] { model.session(id)?.photos ?? [] }
    private var isConcluded: Bool { model.session(id)?.isConcluded == true }
    private var names: [String] { photos.map(\.id) }
    private var usesLightroom: Bool { actions.contains(.editInLightroom) }

    // MARK: - Começar e contar

    /// Um evento de duas câmeras, com duas versões da edição em algumas fotos, e um segundo perfil.
    func start() async throws {
        try stage.shoot(17)
        try stage.shoot(8, from: 18, folder: "101CANON", camera: FakeAnalyzer.secondCamera)
        await stage.open()
        try stage.addPresets()
        id = try await stage.importEvent()
        model.update(id) { event in
            let backstage = Set(event.photos.enumerated().filter { $0.offset % 7 == 3 }.map(\.element.id))
            event.editPhotos(backstage) { $0.analysis?.sceneLabels = ["tripod", "camera"].map { SceneLabel(identifier: $0, confidence: 0.9) } }
            event.learningScope = .profile
            event.output = output
        }
        var other = model.addProfile(copying: model.profiles[0])
        other.name = "Outro"
        other.culling.blur = .flag
        other.output.keptRating = 3
        model.save(other)
        otherProfile = other.id
        try await stage.wait { self.model.presets[other.id]?.isEmpty == false }
        model.reprocess(id)
        try await stage.idle(id)
    }

    func use(_ count: Int) async throws {
        for _ in 0..<count where problems.isEmpty {
            try await act(dice.pick(actions))
            checkDecisions("logo depois")
        }
        guard problems.isEmpty else { return }
        try await settle()
        check("fim")
    }

    func report() {
        for problem in problems.prefix(4) { XCTFail("\(name): \(problem)") }
    }

    /// Depois de desfazer (ou refazer) tudo.
    func everythingMoved(_ moment: String, to expected: State) async throws {
        try await stage.idle(id)
        for photo in photos { decided[photo.id] = photo.override }
        check(moment)
        let now = state()
        if now != expected { problem("\(moment), mas: \(expected.difference(from: now))") }
    }

    private func note(_ text: String) {
        steps.append(text)
        if ProcessInfo.processInfo.environment["PE_SHOW"] != nil { print("  \(steps.count). \(text)") }
    }

    private func problem(_ text: String) {
        problems.append("passo \(steps.count) [\(steps.suffix(6).joined(separator: " | "))]: \(text)")
    }

    private func short(_ name: String) -> String { String(name.dropFirst(4).prefix(4)) }

    // MARK: - Cada passo

    private func act(_ action: Action) async throws {
        switch action {
        case .keep: decide(.keep, dice.some(names, 1...4))
        case .reject: decide(.reject, dice.some(names, 1...4))
        case .automatic: decide(nil, dice.some(names, 1...3))
        case .confirm:
            guard let photo = photos.randomElement(using: &dice) else { return }
            note("confirmar \(short(photo.id))")
            let mine = expected(photo.verdict, in: [photo.id])
            if change({ model.confirmVerdict(of: photo.id, in: id) }) { accept(mine) }
        case .reviewAll:
            note("tudo revisado")
            let mine = photos.filter { $0.override == nil && $0.isDecided }.map { ($0.id, $0.verdict) }
            if change({ model.markAllReviewed(id) }) { for (name, verdict) in mine { decided[name] = verdict } }
        case .highlight:
            let kept = photos.filter { $0.verdict == .keep }.map(\.id), chosen = dice.some(kept, 1...3), isOn = dice.chance(70)
            guard !kept.isEmpty else { return }
            note("\(isOn ? "destacar" : "tirar o destaque de") \(chosen.map(short).joined(separator: ","))")
            highlight { chosen.contains($0) ? isOn : nil } with: { model.setHighlight(isOn, for: chosen, in: id) }
        case .picks:
            note("prévia")
            let picks = await model.choosePicks(dice.number(3...12), in: id)
            highlight { picks.ids.contains($0) } with: { model.setHighlights(picks.ids, in: id) }
        case .clocks:
            guard let camera = model.session(id)?.summary.cameras.randomElement(using: &dice) else { return }
            let seconds = dice.pick([0.0, -90, 45, 3600])
            note("relógio de \(camera.id): \(Int(seconds)) s")
            change { model.setClocks([camera.id: seconds], in: id) }
        case .culling, .editing, .redoEvent: try await adjust(action)
        case .version:
            guard let photo = photos.filter({ $0.plan?.alternatives?.isEmpty == false }).randomElement(using: &dice),
                  let version = photo.plan?.alternatives?.randomElement(using: &dice) else { return }
            note("outra versão de \(short(photo.id))")
            change { model.useAlternative(version.id, for: photo.id, in: id) }
        case .undo, .redo:
            if usesLightroom { try await settle() }
            try await travel(back: action == .undo, agrees: dice.chance(60))
        case .wait:
            note("esperar")
            try await stage.idle(id)
            check("esperar")
        case .removeAndUndo:
            note("tirar da lista e desfazer")
            try await stage.idle(id)
            let before = state(), conclusion = model.session(id)?.conclusion
            model.forgetSession(id)
            try await stage.wait { self.model.session(self.id) == nil }
            await comeBackToTheList()
            if state() != before { problem("voltou diferente: \(before.difference(from: state()))") }
            if model.session(id)?.conclusion != conclusion { problem("voltou com outra conclusão") }
        case .conclude: try await conclude()
        case .backToVersion: try await backToVersion()

        case .editInLightroom:
            try await settle()
            guard let name = names.randomElement(using: &dice) else { return }
            note("editar \(short(name)) no Lightroom")
            var exposure = Double(dice.number(101...190)) / 100
            // Uma diferença de 0,01 é arredondamento do Lightroom, e não edição (ver `DevelopComparison`).
            if let now = try Sidecar.parse(stage.text(name, of: id)).settings.values["Exposure2012"].flatMap(Double.init), abs(now - exposure) < 0.05 { exposure += 0.1 }
            try stage.editInLightroom(name, of: id, ["Exposure2012": String(format: "+%.2f", exposure)], rating: stage.rating(name, of: id))
            edited[name] = try Sidecar.parse(stage.text(name, of: id)).settings
        case .rateInLightroom:
            try await settle()
            guard let name = names.randomElement(using: &dice) else { return }
            let stars = dice.pick([-1, 1, 3, 5]), before = try stage.rating(name, of: id) ?? 0
            note("nota \(stars) em \(short(name))")
            try stage.editInLightroom(name, of: id, rating: stars)
            // Uma nota diferente vale como decisão sua.
            if before != stars { rated[name] = isRejected(rating: stars) ? .reject : .keep }
        case .comeBack:
            note("voltar do Lightroom")
            await readLightroom()
        case .learn:
            try await settle()
            guard !edited.isEmpty else { return }
            note("aprender com \(edited.count)")
            model.alert = nil
            model.learn(fromSession: id)
            if dice.chance(50) { decide(.keep, dice.some(names, 1...2)) }
            try await stage.wait { self.model.alert != nil && self.model.training == nil }
            try await stage.idle(id)
            model.alert = nil
        case .importMore:
            guard names.count < 45 else { return }
            try await settle()
            note("importar mais 5")
            try stage.shoot(5, from: names.count + 1)
            guard change({ model.startImport(stage.order(appendTo: id)) }) else { return }
            for _ in 0..<dice.number(0...3) {
                decide(dice.chance(50) ? .keep : .reject, dice.some(names, 1...2))
                try await Task.sleep(for: .milliseconds(dice.number(0...15)))
            }
            try await stage.idle(id)
        case .analyzeAgain:
            try await settle()
            note("analisar tudo de novo")
            guard change({ model.reanalyze(id, all: true) }) else { return }
            try await stage.wait { self.model.isBusy(self.id) }
            try await stage.idle(id)
        case .quit:
            note("fechar o app")
            try await quit()
        case .crash: try await crash()
        case .folderAway: try await takeTheFolderAway()
        }
    }

    /// O app grava as estrelas das que mudam (menos nas que têm as suas): a
    /// nota que ele ainda não leu nelas não vale mais.
    private func highlight(_ wanted: (String) -> Bool?, with action: () -> Void) {
        let changing = photos.filter { photo in wanted(photo.id).map { $0 != photo.isHighlight } ?? false && photo.written?.hasYourStars != true }.map(\.id)
        guard change(action) else { return }
        for name in changing { rated[name] = nil }
    }

    private func decide(_ verdict: Verdict?, _ chosen: [String]) {
        note("\(verdict.map { "\($0)" } ?? "automático") \(chosen.map(short).joined(separator: ","))")
        let mine = expected(verdict, in: chosen)
        if change({ model.setVerdict(verdict, for: chosen, in: id) }) { accept(mine) }
    }

    /// As decisões que mudam. Repetir a que a foto já tem não é uma decisão
    /// nova (a nota que você deu no Lightroom, e o app ainda não leu, continua
    /// valendo), a não ser que ela tenha sido marcada junto com as outras.
    private func expected(_ verdict: Verdict?, in chosen: [String]) -> [(name: String, verdict: Verdict?)] {
        photos.filter { chosen.contains($0.id) && ($0.override != verdict || $0.reviewedInBulk != nil) }.map { ($0.id, verdict) }
    }

    private func accept(_ mine: [(name: String, verdict: Verdict?)]) {
        for (name, verdict) in mine {
            decided[name] = verdict
            rated[name] = nil
        }
    }

    private func adjust(_ action: Action) async throws {
        guard let session = model.session(id) else { return }
        switch action {
        case .culling:
            var rules = model.cullingSettings(for: session)
            switch dice.number(0...3) {
            case 0: rules.blur = dice.pick([.reject, .flag, .ignore])
            case 1: rules.focusLevel = dice.pick([.off, .normal])
            case 2: rules.enabled.toggle()
            default: rules.duplicates = dice.pick([.reject, .ignore])
            }
            note("ajustar a seleção")
            change { model.applyCulling(rules, to: id) }
        case .editing:
            var choice = model.editChoice(for: session)
            switch dice.number(0...4) {
            case 0: choice.intensity = dice.pick([.natural, .balanced, .full])
            case 1: choice.allowMonochrome.toggle()
            case 2: choice.editingEnabled.toggle()
            case 3: choice.profileID = dice.pick([model.profiles[0].id, otherProfile])
            default: choice.cropping = dice.pick([.off, .frame])
            }
            guard mayReplace, !edited.isEmpty, dice.chance(25) else {
                note("ajustar a edição")
                change { model.applyEditing(choice, to: id) }
                return
            }
            note("ajustar a edição, trocando as do Lightroom")
            try await settle()
            guard change({ model.applyEditing(choice, to: id, replacingEdits: true) }) else { return }
            try await stage.idle(id)
            replace(Set(edited.keys), in: model.history.next)
        default:
            note("refazer o evento")
            change { model.reprocess(id) }
        }
    }

    /// O app trocou estas edições suas, neste passo, e guardou os arquivos para o ⌘Z.
    private func replace(_ names: Set<String>, in step: UndoStep?) {
        if case let .event(version)? = step?.change, case let .restore(_, folder)? = version.edits {
            replaced[folder] = edited.filter { names.contains($0.key) }
        }
        for name in names { edited[name] = nil }
    }

    /// - Parameter agrees: o que você responde, se o evento está concluído e o app pergunta.
    func travel(back: Bool, agrees: Bool) async throws {
        note(back ? "⌘Z (\(model.undoName ?? "nada"))" : "⇧⌘Z (\(model.redoName ?? "nada"))")
        let change = (back ? model.history.next : model.history.nextRedo)?.change, name = back ? model.undoName : model.redoName
        let before = state(), asks = isConcluded && change?.changesPhotos == true
        closeAlert()
        var step = back ? await model.undoNow() : await model.redoNow()
        if asks {
            guard answer(agrees, unchangedSince: before) else { return }
            await model.undoWork?.value
            step = model.lastUndone
        }
        if step?.name != name { problem("o menu dizia “\(name ?? "nada")”, e foi “\(step?.name ?? "nada")”") }
        if model.session(id) == nil { await comeBackToTheList() }
        // As decisões que o passo trouxe passam a ser as suas.
        for photo in photos { decided[photo.id] = photo.override }
        // Refazer “Voltar à Versão Concluída” fecha o evento de novo.
        closed = isConcluded ? state() : nil
        guard usesLightroom, step != nil else { return }
        try await stage.idle(id)
        guard case let .event(version)? = change else { return }
        switch version.edits {
        case let .restore(names, folder)?:
            // Voltam como você tinha deixado. A que você editou de novo depois da troca fica com a edição nova.
            edited.merge((replaced[folder] ?? [:]).filter { names.contains($0.key) }) { newer, _ in newer }
        case let .replace(names)?:
            replace(names, in: model.history.next)
        case nil:
            break
        }
    }

    // MARK: - Concluir

    /// Faz isto. Num evento concluído, o app pergunta antes, e às vezes você desiste.
    /// - Returns: false = você desistiu, e nada mudou.
    @discardableResult
    private func change(_ action: () -> Void) -> Bool {
        guard isConcluded else {
            action()
            return true
        }
        let before = state()
        closeAlert()
        action()
        return answer(dice.chance(60), unchangedSince: before)
    }

    /// Fecha os avisos, e o próximo aparece já (na tela, ele espera um instante).
    private func closeAlert() {
        model.alertPause = 0
        repeat { model.alert = nil } while model.alert != nil
    }

    private func answer(_ agrees: Bool, unchangedSince before: State) -> Bool {
        if state() != before { problem("o evento concluído mudou antes de perguntar: \(before.difference(from: state()))") }
        guard let question = model.alert, question.editing == id, let button = question.buttons.first(where: { ($0.role == .main) == agrees }) else {
            problem("o app não perguntou se era para editar o evento concluído")
            return true
        }
        note(agrees ? "editar" : "cancelar")
        closeAlert()
        button.action()
        if agrees { closed = nil } else if !isConcluded || state() != before { problem("você desistiu, e o evento mudou") }
        return agrees
    }

    private func conclude() async throws {
        guard !isConcluded else { return }
        try await settle()
        note("concluir")
        // A última decisão ainda está sendo gravada.
        if dice.chance(30) { decide(dice.chance(50) ? .keep : .reject, dice.some(names, 1...2)) }
        guard await model.conclude(id), let version = model.session(id)?.conclusion?.current else { return problem("não concluiu") }
        closed = state()
        versions[version.id] = closed
        try await stage.idle(id)
        check("concluído")
    }

    private func backToVersion() async throws {
        guard let version = model.session(id)?.conclusion?.versions.randomElement(using: &dice), let wanted = versions[version.id] else { return }
        try await settle()
        note("voltar à versão concluída")
        let stars = photos.filter { $0.written?.hasYourStars == true }
        guard await model.returnToVersion(version.id, of: id) else { return problem("não voltou à versão concluída") }
        for photo in photos { decided[photo.id] = photo.override }
        closed = state()
        // As fotos que chegaram depois continuam como estavam. E as suas estrelas
        // do Lightroom continuam valendo, se dizem o mesmo que a versão.
        var now = state()
        now.photos = now.photos.filter { wanted.photos[$0.key] != nil }
        for photo in stars where now.photos[photo.id]?.override == photo.override && photo.override == wanted.photos[photo.id]?.verdict {
            now.photos[photo.id]?.override = wanted.photos[photo.id]?.override
            now.photos[photo.id]?.inBulk = wanted.photos[photo.id]?.inBulk ?? false
        }
        if now != wanted { problem("a versão concluída voltou diferente: \(wanted.difference(from: now))") }
        try await stage.idle(id)
        check("de volta à versão concluída")
    }

    private func comeBackToTheList() async {
        await model.undoNow()
        // Como a tela dele faz: sem ela, o app solta as fotos da memória.
        model.recentlyOpened.insert(id, at: 0)
        await model.loadPhotos(of: id)
    }

    // MARK: - Fechar e cair

    /// ⌘Q agora, com o que estiver calculando: ele termina quando abrir de novo.
    private func quit() async throws {
        let choices = EventChoices(model.session(id)!)
        model.flushPendingWrites()
        model.calculations = [:]
        await stage.open()
        try await reopened(with: choices)
    }

    /// O Mac desliga no meio da gravação de um ajuste.
    private func crash() async throws {
        if isConcluded {
            note("voltar a editar")
            model.reopen(id)
            closed = nil
        }
        try await settle()
        let kept = dice.number(0...names.count), action = dice.pick([Action.culling, .editing, .redoEvent])
        if dice.chance(50) { decide(dice.chance(50) ? .keep : .reject, dice.some(names, 1...3)) }
        note("cair depois de gravar \(kept)")
        var choices: EventChoices?
        mayReplace = false
        try await stage.crash(writing: id, keeping: kept) {
            try await adjust(action)
            choices = EventChoices(model.session(id)!)
        }
        mayReplace = true
        try await reopened(with: choices!)
    }

    private func reopened(with choices: EventChoices) async throws {
        if dice.chance(50) { await model.waitForCatchUp() }
        await model.loadPhotos(of: id)
        await model.waitForCatchUp()
        try await settle()
        var now = EventChoices(model.session(id)!), before = choices
        (now.profileSnapshot, before.profileSnapshot) = (nil, nil)
        if now != before { problem("abriu com outras escolhas") }
        if let pending = model.session(id)?.pending { problem("ainda falta terminar: \(pending)") }
        check("abriu de novo")
    }

    /// O disco das fotos desconectado por um tempo.
    private func takeTheFolderAway() async throws {
        try await settle()
        note("a pasta sai do lugar")
        let folder = stage.folder(id), away = stage.root.appendingPathComponent("Fora")
        try FileManager.default.moveItem(at: folder, to: away)
        mayReplace = false
        for _ in 0..<dice.number(1...4) { try await act(dice.pick([.keep, .reject, .automatic, .culling, .editing])) }
        mayReplace = true
        try await stage.idle(id)
        if dice.chance(30) {
            model.flushPendingWrites()
            await stage.open()
            await model.waitForCatchUp()
        }
        model.selection = .session(id)
        try await stage.wait { self.model.session(self.id)?.isLoaded == true && self.model.lightroomChecks.isEmpty }
        note("a pasta volta")
        try FileManager.default.moveItem(at: away, to: folder)
        model.becameActive()
        try await stage.wait { self.model.session(self.id)?.pending == nil && self.model.lightroomChecks.isEmpty }
        try await settle()
        check("a pasta voltou")
    }

    // MARK: - Conferir

    /// Essa nota diz que a foto foi rejeitada?
    private func isRejected(rating: Int) -> Bool {
        let marking = model.session(id).flatMap(model.profile(of:))?.output.rejectMarking
        return rating < 0 || (marking == .oneStar && rating == 1)
    }

    /// Espera o app terminar e lê o que você fez no Lightroom.
    private func settle() async throws {
        try await stage.idle(id)
        guard usesLightroom else { return }
        await readLightroom()
        try await stage.idle(id)
    }

    private func readLightroom() async {
        await model.checkLightroom(id)
        // Num evento concluído, as notas esperam você voltar a editar.
        if !isConcluded {
            for (name, verdict) in rated { decided[name] = verdict }
            rated = [:]
        }
        guard !model.hasSidecarWork(id), model.calculations[id] == nil else { return }
        let found = model.lightroomEdited[id] ?? []
        // O app aprende com as suas edições e pode chegar ao mesmo resultado numa
        // delas: aí o arquivo é igual ao dele, e não há o que proteger.
        let mine = edited.filter { name, settings in found.contains(name) || !isWhatTheAppWants(settings, for: name) }
        if found != Set(mine.keys) { problem("editadas no Lightroom: \(mine.keys.sorted().map(short)), e o app achou \(found.sorted().map(short))") }
    }

    private func isWhatTheAppWants(_ settings: DevelopSettings, for name: String) -> Bool {
        guard let plan = photos.first(where: { $0.id == name })?.plan else { return false }
        return DevelopComparison.matches(settings, fingerprint: DevelopComparison.fingerprint(plan.settings))
    }

    /// Ninguém decide por você.
    private func checkDecisions(_ moment: String) {
        for photo in photos where rated[photo.id] == nil && photo.override != decided[photo.id] {
            problem("\(moment): em \(short(photo.id)) você tinha escolhido \(decided[photo.id].map { "\($0)" } ?? "nada"), e ficou \(photo.override.map { "\($0)" } ?? "nada")")
        }
    }

    /// O disco diz o mesmo que o app.
    private func check(_ moment: String) {
        guard let session = model.session(id), let output = model.profile(of: session)?.output else { return problem("o evento sumiu") }
        checkDecisions(moment)
        if session.isConcluded, let closed, state() != closed { problem("\(moment): o evento concluído mudou: \(closed.difference(from: state()))") }
        let times = session.photos.compactMap(\.takenAt)
        if times != times.sorted() { problem("\(moment): fotos fora da ordem do dia") }
        var counted = session
        counted.refreshSummary()
        if counted.summary != session.summary { problem("\(moment): contagens erradas") }
        for photo in session.photos {
            let name = short(photo.id)
            guard let text = try? stage.text(photo.id, of: id), let file = try? Sidecar.parse(text) else {
                problem("\(moment): \(name) sem XMP")
                continue
            }
            // Sem o Lightroom no meio, as estrelas são exatamente as do app.
            if !usesLightroom, file.rating ?? 0 != photo.wantedMarks(output).rating ?? 0 {
                problem("\(moment): \(name) está com nota \(file.rating ?? 0) no disco, e no app com \(photo.wantedMarks(output).rating ?? 0)")
            }
            // Também nas editadas lá, que o app não regrava: elas não mudam de lado sozinhas.
            if rated[photo.id] == nil, isRejected(rating: file.rating ?? 0) != (photo.verdict == .reject) {
                problem("\(moment): \(name) está com nota \(file.rating ?? 0) no disco (esperada: \(photo.wantedMarks(output).rating ?? 0))")
            }
            if let mine = edited[photo.id] {
                if file.settings != mine { problem("\(moment): a edição de \(name) no Lightroom foi trocada") }
            } else if let contrast = photo.plan?.settings.values["Contrast2012"], file.settings.values["Contrast2012"] != contrast {
                problem("\(moment): \(name) está com contraste \(file.settings.values["Contrast2012"] ?? "nenhum") no disco, e no app \(contrast)")
            }
        }
        if let alert = model.alert, alert.title.contains("não foram gravados") { problem("\(moment): \(alert.title). \(alert.message)") }
    }

    func state() -> State {
        guard let session = model.session(id) else { return State(choices: nil, photos: [:]) }
        var choices = EventChoices(session)
        // O perfil guardado acompanha o de verdade: não é escolha sua.
        choices.profileSnapshot = nil
        return State(choices: choices, photos: Dictionary(uniqueKeysWithValues: session.photos.map { photo in
            (photo.id, State.Photo(decision: photo.decision, override: photo.override, inBulk: photo.reviewedInBulk == true, highlight: photo.highlight, plan: photo.plan, version: photo.preferredVersion, verdict: photo.verdict))
        }))
    }

    /// Tudo o que o ⌘Z traz de volta.
    struct State: Equatable {
        struct Photo: Equatable {
            var decision: CullDecision?
            var override: Verdict?
            var inBulk: Bool
            var highlight: Bool?
            var plan: EditPlan?
            var version: EditAlternative.Reason?
            var verdict: Verdict
        }

        var choices: EventChoices?
        var photos: [String: Photo]

        func difference(from now: State) -> String {
            func names(_ isDifferent: (Photo, Photo) -> Bool) -> String? {
                let changed = photos.filter { name, photo in now.photos[name].map { isDifferent(photo, $0) } ?? true }.keys.sorted()
                return changed.isEmpty ? nil : "\(changed.count) fotos (\(changed.prefix(3).joined(separator: ", ")))"
            }
            return [
                choices == now.choices ? nil : "as escolhas do evento",
                names { $0.decision != $1.decision }.map { "a escolha do app em \($0)" },
                names { $0.override != $1.override || $0.inBulk != $1.inBulk }.map { "a sua decisão em \($0)" },
                names { $0.highlight != $1.highlight }.map { "o destaque em \($0)" },
                names { $0.plan != $1.plan || $0.version != $1.version }.map { "a edição de \($0)" }
            ].compactMap { $0 }.joined(separator: "; ")
        }
    }
}
