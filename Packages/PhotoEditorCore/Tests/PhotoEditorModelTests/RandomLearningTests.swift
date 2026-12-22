import Foundation
import XCTest
@testable import PhotoEditorCore
@testable import PhotoEditorModel

/// O que você ensina, ao acaso, em dois eventos e dois perfis: revisar, usar no
/// perfil ou só no evento, trocar de perfil, apagar um perfil, ⌘Z e fechar o
/// app, sem esperar uma coisa terminar para fazer a outra. Em qualquer ordem, o
/// que você ensinou num evento está só no perfil dele, e o app diz o mesmo que
/// o disco.
///
/// Para procurar mais: `PE_SEED=15 PE_STEPS=80 PE_SHOW=1 swift test --filter RandomLearningTests`.
final class RandomLearningTests: XCTestCase {
    private static func number(_ name: String) -> Int? { ProcessInfo.processInfo.environment[name].flatMap(Int.init) }
    private var seeds: [Int] { Self.number("PE_SEED").map { [$0] } ?? [1, 2, 3, 4, 5] }
    private var steps: Int { Self.number("PE_STEPS") ?? 40 }

    /// Desfazer tudo volta ao começo.
    @MainActor
    func testUndoingEverything() async throws {
        for seed in seeds {
            let run = try RandomLearning(seed: seed, actions: RandomLearning.Action.allCases.filter { $0 != .quit })
            defer { run.stage.close() }
            try await run.start()
            let first = run.state()
            try await run.use(steps)
            try await run.undoEverything(to: first)
            run.report()
        }
    }

    /// O app fechando no meio.
    @MainActor
    func testClosingTheApp() async throws {
        for seed in seeds {
            let run = try RandomLearning(seed: seed + 1_000_000, actions: RandomLearning.Action.allCases)
            defer { run.stage.close() }
            try await run.start()
            try await run.use(steps)
            run.report()
        }
    }
}

@MainActor
private final class RandomLearning {
    enum Action: CaseIterable {
        case decide, closeReview, answer, profile, selection, correct, deleteProfile, leaveList, undo, redo, wait, quit

        /// O mais comum aparece mais.
        var weight: Int {
            switch self {
            case .decide, .undo: return 7
            case .answer, .profile: return 6
            case .closeReview, .redo, .wait: return 3
            case .selection, .correct, .deleteProfile, .quit: return 2
            case .leaveList: return 1
            }
        }
    }

    let stage: Stage
    private var dice: Dice
    private let actions: [Action]
    private let name: String
    private var steps: [String] = []
    private(set) var problems: [String] = []
    private var events: [UUID] = []
    /// Respostas que ainda podem estar no meio.
    private var answers: [Task<Void, Never>] = []

    init(seed: Int, actions: [Action]) throws {
        stage = try Stage()
        dice = Dice(seed)
        name = "semente \(seed)"
        self.actions = actions.flatMap { Array(repeating: $0, count: $0.weight) }
    }

    var model: AppModel { stage.model }
    private var listed: [UUID] { events.filter { model.session($0) != nil } }

    // MARK: - Começar e contar

    func start() async throws {
        await stage.open()
        try stage.addPresets()
        var other = model.addProfile(copying: model.profiles[0])
        other.name = "Outro"
        // O disco guarda a data sem as frações de segundo.
        other.createdAt = Date().addingTimeInterval(60)
        model.save(other)
        try await stage.wait { self.model.presets[other.id]?.isEmpty == false }
        for (index, name) in ["Culto", "Festa"].enumerated() {
            try stage.shoot(12, from: 1 + index * 100)
            events.append(try await stage.importEvent(name))
        }
        // As fotos dos dois ficam na memória, para conferir.
        events.forEach(model.hold)
        model.history = UndoHistory()
        model.historyChanged()
    }

    func use(_ count: Int) async throws {
        do {
            for _ in 0..<count where problems.isEmpty {
                try await act(dice.pick(actions))
                show()
            }
            if problems.isEmpty { try await check("fim") }
        } catch is Stage.TooLong {
            problem("ficou esperando")
        }
    }

    func undoEverything(to first: [String]) async throws {
        guard problems.isEmpty else { return }
        await finishAnswers()
        while let name = model.undoName {
            note("⌘Z (\(name))")
            if await model.undoNow() == nil { problem("⌘Z não fez nada") }
            show()
        }
        try await check("tudo desfeito")
        for (now, first) in zip(state(), first) where now != first { problem("não voltou ao começo: era \(first), e ficou \(now)") }
        for profile in model.profiles {
            let reviews = model.profileStore.loadReviews(for: profile.id).teaching(nil)
            if !reviews.isEmpty { problem("não voltou ao começo: \(profile.name) ainda aprende com as revisões de \(reviews.count) eventos") }
        }
    }

    func report() {
        for problem in problems.prefix(4) { XCTFail("\(name): \(problem)") }
    }

    private var shows: Bool { ProcessInfo.processInfo.environment["PE_SHOW"] != nil }

    private func note(_ text: String) {
        steps.append(text)
        if shows { print("  \(steps.count). \(text)") }
    }

    /// Como tudo ficou depois de um passo.
    private func show() {
        guard shows else { return }
        for line in state() { print("       \(line)") }
        print("       ⌘Z: \(model.undoName ?? "nada"); ⇧⌘Z: \(model.redoName ?? "nada"); calculando: \(model.calculations.count)")
    }

    private func problem(_ text: String) {
        problems.append("passo \(steps.count) [\(steps.suffix(8).joined(separator: " | "))]: \(text)")
    }

    private func label(_ id: UUID) -> String { model.session(id)?.eventName ?? "evento fora da lista" }
    private func profileLabel(_ id: UUID) -> String { model.profile(id)?.name ?? "perfil apagado" }

    // MARK: - Cada passo

    private func act(_ action: Action) async throws {
        guard let id = listed.randomElement(using: &dice) else {
            note("⌘Z (evento de volta)")
            await model.undoNow()
            return
        }
        await model.loadPhotos(of: id)
        guard let session = model.session(id) else { return }
        switch action {
        case .decide:
            let verdict = dice.pick([Verdict.keep, .reject, nil]), photos = dice.some(session.photos.map(\.id), 1...6)
            note("\(label(id)): \(verdict.map { "\($0)" } ?? "automático") em \(photos.count)")
            model.setVerdict(verdict, for: photos, in: id)
        case .closeReview:
            note("\(label(id)): fechar a revisão")
            model.reviewClosed(id)
        case .answer:
            guard let lesson = await model.lesson(of: id) else { return }
            let parts = Set(lesson.parts.filter { _ in dice.chance(60) })
            note("\(label(id)): usar no perfil \(lesson.parts.filter(parts.contains)) de \(lesson.parts)")
            answers.append(model.startAnswer(lesson, using: parts))
            if dice.chance(60) { try await stage.idle(id) }
        case .profile:
            var choice = model.editChoice(for: session)
            choice.profileID = dice.pick(model.profiles.map(\.id))
            choice.allowMonochrome = dice.chance(50)
            note("\(label(id)): perfil \(profileLabel(choice.profileID))")
            model.applyEditing(choice, to: id)
            if dice.chance(60) { try await stage.idle(id) }
        case .selection:
            var rules = model.cullingSettings(for: session)
            rules.focusLevel = dice.pick([.minimal, .normal, .strict])
            note("\(label(id)): ajustar a seleção")
            model.applyCulling(rules, to: id)
        case .correct:
            try await stage.idle(id)
            try await stage.wait { self.model.learning == nil }
            guard let session = model.session(id), model.profile(session.profileID) != nil, let photo = session.photos.randomElement(using: &dice) else { return }
            note("\(label(id)): editar no Lightroom e aprender")
            try stage.editInLightroom(photo.id, of: id, ["Exposure2012": String(format: "+%.2f", Double(dice.number(101...190)) / 100)], rating: stage.rating(photo.id, of: id))
            model.alert = nil
            model.learn(fromSession: id)
            try await stage.wait { self.model.learning == nil && self.model.alert != nil }
            model.alert = nil
        case .deleteProfile:
            guard model.profiles.count > 1 else { return }
            let profile = dice.pick(model.profiles)
            note("apagar \(profile.name)")
            model.deleteProfile(profile.id)
            // Aprendendo, ele não sai.
            try await stage.wait { self.model.profile(profile.id) == nil || self.model.alert != nil }
            model.alert = nil
        case .leaveList:
            note("\(label(id)): tirar da lista")
            try await stage.idle(id)
            model.forgetSession(id)
            try await stage.wait { self.model.session(id) == nil || self.model.leavingLesson != nil }
            if let lesson = model.leavingLesson { model.remove(lesson, using: Set(lesson.parts.filter { _ in dice.chance(50) })) }
            try await stage.wait { self.model.session(id) == nil }
        case .undo:
            note("⌘Z (\(model.undoName ?? "nada"))")
            await model.undoNow()
        case .redo:
            note("⇧⌘Z (\(model.redoName ?? "nada"))")
            await model.redoNow()
        case .wait:
            note("esperar")
            try await check("esperar")
        case .quit:
            note("fechar o app")
            for id in listed { try await stage.idle(id) }
            try await stage.closeNow()
            events.forEach(model.hold)
            await model.waitForCatchUp()
        }
    }

    // MARK: - Conferir

    private func finishAnswers() async {
        for answer in answers { await answer.value }
        answers = []
    }

    private func check(_ moment: String) async throws {
        await finishAnswers()
        for id in listed {
            try await stage.idle(id)
            await model.loadPhotos(of: id)
            await model.learnReviews(of: id)
        }
        try await stage.settleLessons()

        let store = model.profileStore
        for profile in model.profiles {
            let teaching = store.loadReviews(for: profile.id).teaching(nil), feedback = teaching.flatMap(\.feedback)
            if model.reviewResults[profile.id] != (feedback.isEmpty ? nil : CullingCalibration.compute(feedback)) {
                problem("\(moment): o que \(profile.name) aprendeu com as revisões não é o que está no disco")
            }
            let training = store.loadSelection(for: profile.id)
            if let training, training.signature != teaching.signature { problem("\(moment): \(profile.name) foi treinado com outras revisões") }
            if training == nil, !feedback.isEmpty { problem("\(moment): \(profile.name) não foi treinado com as revisões") }
            if model.selectionLearning[profile.id]?.outcome != training?.outcome { problem("\(moment): \(profile.name) usa outro treino, e não o que está no disco") }
            if model.exampleCounts[profile.id] ?? 0 != store.examplesInfo(for: profile.id).teaching {
                problem("\(moment): \(profile.name) mostra \(model.exampleCounts[profile.id] ?? 0) exemplos, e no disco são \(store.examplesInfo(for: profile.id).teaching)")
            }
            for id in listed { check(id, in: profile, moment) }
        }
        let folders = (try? FileManager.default.contentsOfDirectory(atPath: store.root.path)) ?? []
        let known = Set(model.profiles.map(\.id.uuidString))
        for folder in folders where UUID(uuidString: folder) != nil && !known.contains(folder) { problem("\(moment): um perfil apagado voltou para o disco") }
        if let alert = model.alert { problem("\(moment): \(alert.title). \(alert.message)") }
    }

    /// O que o evento ensinou está só no perfil dele, para quem você escolheu.
    private func check(_ id: UUID, in profile: Profile, _ moment: String) {
        guard let session = model.session(id) else { return }
        let place = "\(moment): \(label(id)), no perfil \(profile.name)"
        let stored = model.profileStore.loadReviews(of: id, for: profile.id)
        let aside = model.profileStore.loadExamples(for: profile.id).filter { $0.sessionID == id && !$0.teachesProfile }
        guard session.profileID == profile.id else {
            if let stored { problem("\(place), que não é o dele: \(stored.photos.count) revisões") }
            // Com o perfil dele apagado, elas esperam aqui até o evento ter um.
            if !aside.isEmpty, model.profile(session.profileID) != nil { problem("\(place), que não é o dele: \(aside.count) correções só do evento") }
            return
        }
        let mine = Dictionary(uniqueKeysWithValues: session.photos.filter { $0.isReviewedByHand && $0.analysis != nil }.map { ($0.id, $0.override) })
        let there = Dictionary(uniqueKeysWithValues: (stored?.photos ?? []).map { ($0.id, Optional($0.chosen)) })
        if mine != there { problem("\(place): \(mine.count) revisões no evento e \(there.count) guardadas") }
        if let stored, stored.scope != session.learningScope { problem("\(place): revisões guardadas como \(stored.scope), e a resposta foi \(session.learningScope)") }
        if aside.contains(where: { $0.scope != session.scopeOfCorrections }) { problem("\(place): correções guardadas como \(aside.map { "\($0.scope ?? .profile)" }), e a resposta foi \(session.scopeOfCorrections)") }
    }

    /// O que o ⌘Z traz de volta.
    func state() -> [String] {
        model.profiles.map { "\($0.name): foco \($0.culling.focusLevel), P&B \($0.editing.allowMonochrome)" } + listed.map { id in
            let session = model.session(id)!
            return "\(session.eventName), no perfil \(profileLabel(session.profileID)): \(session.learningScope), \(session.scopeOfCorrections), foco \(model.cullingSettings(for: session).focusLevel), P&B \(session.allowMonochrome ?? true), \(session.photos.filter { $0.override != nil }.count) decididas"
        }
    }
}
