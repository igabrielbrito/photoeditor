import Foundation
import XCTest
@testable import PhotoEditorCore

final class SelectionLearningTests: XCTestCase {
    /// Treino mais curto nos testes (o resultado é o mesmo, só mais rápido).
    private let quick = TreeEnsemble.Parameters(rounds: 40, depth: 3, learningRate: 0.15, minLeaf: 8, subsample: 0.8, bins: 24, l2: 2)

    private struct Shot {
        var focus: Double
        var aesthetic: Double
    }

    private func shots(_ count: Int, seed: UInt64) -> [Shot] {
        var generator = SplitMix64(seed: seed)
        return (0..<count).map { _ in
            Shot(focus: Double.random(in: 0.12...0.9, using: &generator), aesthetic: Double.random(in: -1...1, using: &generator))
        }
    }

    private func analysis(_ shot: Shot, index: Int, event: Int) -> PhotoAnalysis {
        let face = FaceInfo(
            bounds: NormalizedRect(x: 0.4, y: 0.3, width: 0.16, height: 0.2),
            captureQuality: 0.5,
            leftEyeOpenness: 0.3,
            rightEyeOpenness: 0.3,
            sharpness: 40 + 300 * shot.focus,
            smile: 0.2,
            eyeFocus: shot.focus,
            faceFocus: shot.focus
        )
        return PhotoAnalysis(
            id: "E\(event)_\(index).CR3",
            captureDate: Date(timeIntervalSince1970: Double(event * 1_000_000 + index * 30)),
            cameraModel: "Canon EOS R6m2",
            iso: 1600,
            shutterSeconds: 1.0 / 250,
            sharpness: 120,
            exposure: ExposureStats(meanLuma: 0.45, highlightClip: 0.01, shadowClip: 0.02),
            faces: [face],
            aestheticScore: shot.aesthetic
        )
    }

    /// Um evento com as decisões das regras; `taste` diz o que você escolheu
    /// (nil = foto não revisada).
    private func session(event: Int, shots: [Shot], taste: ((Shot) -> Verdict)?) -> ImportSession {
        let analyses = shots.enumerated().map { analysis($0.element, index: $0.offset, event: event) }
        let decisions = CullingEngine.evaluate(analyses, settings: CullingSettings())
        var photos: [SessionPhoto] = []
        for (index, item) in analyses.enumerated() {
            photos.append(SessionPhoto(id: item.id, analysis: item, decision: decisions[item.id], override: taste.map { $0(shots[index]) }))
        }
        return ImportSession(eventName: "Evento \(event)", folderPath: "/tmp/e\(event)", profileID: UUID(), eventDate: Date(), status: .ready, photos: photos)
    }

    /// Você mantém as fotos bonitas, mesmo com o foco mais mole.
    private func likesBeautiful(_ shot: Shot) -> Verdict { shot.aesthetic > 0 ? .keep : .reject }

    func testLearnsWhatTheRulesMiss() throws {
        let sessions = (0..<3).map { session(event: $0, shots: shots(140, seed: UInt64(10 + $0)), taste: likesBeautiful) }
        let samples = SelectionLearning.samples(from: sessions)
        XCTAssertEqual(samples.count, 420)
        XCTAssertEqual(samples.first?.features.count, SelectionFeatures.names.count)

        guard case let .trained(model) = SelectionLearning.train(samples, parameters: quick) else {
            return XCTFail("deveria aprender")
        }
        XCTAssertGreaterThan(model.accuracy, 0.85)
        XCTAssertGreaterThan(model.accuracy, model.rulesAccuracy + 0.1)
        XCTAssertEqual(model.labels, 420)

        // Cartão novo (não revisado): escolhe como você.
        let newShots = shots(150, seed: 99)
        let fresh = session(event: 7, shots: newShots, taste: nil)
        let analyses = fresh.photos.compactMap(\.analysis)
        var decisions = CullingEngine.evaluate(analyses, settings: CullingSettings())
        let rulesRight = zip(analyses, newShots).filter { decisions[$0.0.id]?.verdict == likesBeautiful($0.1) }.count
        let changed = SelectionLearning.apply(model, to: &decisions, photos: analyses)
        XCTAssertGreaterThan(changed, 0)
        let right = zip(analyses, newShots).filter { decisions[$0.0.id]?.verdict == likesBeautiful($0.1) }.count
        XCTAssertGreaterThan(Double(right) / Double(newShots.count), 0.85)
        XCTAssertGreaterThan(right, rulesRight)

        // O que mudou fica marcado (e explica o motivo).
        let learnedRejects = decisions.values.filter { $0.ruleVerdict == .keep && $0.verdict == .reject }
        XCTAssertFalse(learnedRejects.isEmpty)
        XCTAssertTrue(learnedRejects.allSatisfy { $0.rejectReasons == [.learned] && $0.changedByLearning })
        let learnedKeeps = decisions.values.filter { $0.ruleVerdict == .reject && $0.verdict == .keep }
        XCTAssertTrue(learnedKeeps.allSatisfy { $0.rejectReasons.isEmpty && $0.rulesVerdict == .reject })
        XCTAssertTrue(decisions.values.allSatisfy { $0.keepChance != nil })
    }

    func testNeedsEnoughReviews() {
        let few = session(event: 0, shots: shots(40, seed: 3), taste: likesBeautiful)
        guard case let .notEnough(labels, _, _) = SelectionLearning.train(SelectionLearning.samples(from: [few]), parameters: quick) else {
            return XCTFail("poucas revisões não deveriam treinar")
        }
        XCTAssertEqual(labels, 40)
    }

    func testOnlyReviewedPhotosTeach() {
        var event = session(event: 0, shots: shots(120, seed: 5), taste: likesBeautiful)
        for index in event.photos.indices where index % 2 == 0 { event.photos[index].override = nil }
        XCTAssertEqual(SelectionLearning.samples(from: [event]).count, 60)
    }

    func testRulesStayWhenTheyAlreadyAgreeWithYou() {
        // Você sempre concorda com as regras: não há o que aprender.
        let sessions = (0..<3).map { index -> ImportSession in
            var event = session(event: index, shots: shots(100, seed: UInt64(40 + index)), taste: nil)
            for photo in event.photos.indices { event.photos[photo].override = event.photos[photo].decision?.verdict }
            return event
        }
        let samples = SelectionLearning.samples(from: sessions)
        guard samples.filter(\.keep).count >= SelectionLearning.minimumPerClass,
              samples.filter({ !$0.keep }).count >= SelectionLearning.minimumPerClass else {
            return XCTFail("o teste precisa de fotos mantidas e rejeitadas")
        }
        guard case let .notBetter(_, accuracy, rules) = SelectionLearning.train(samples, parameters: quick) else {
            return XCTFail("não deveria trocar as regras")
        }
        XCTAssertEqual(rules, 1, accuracy: 0.0001)
        XCTAssertLessThanOrEqual(accuracy, 1)
    }

    /// Uma foto boa perdida custa mais que uma ruim que passou.
    func testLosingAGoodPhotoCostsMore() {
        var generator = SplitMix64(seed: 11)
        // Fotos em que nem dá para ter certeza: metade você mantém, metade não.
        let samples = (0..<400).map { index -> SelectionLearning.Sample in
            let clear = index % 2 == 0
            let keep = clear ? index % 4 == 0 : Bool.random(using: &generator)
            let feature = clear ? (keep ? 1.0 : 0.0) : 0.5
            return SelectionLearning.Sample(features: [feature, Double.random(in: 0...1, using: &generator)], keep: keep, rules: .reject, block: index / 20)
        }
        guard case let .trained(model) = SelectionLearning.train(samples, parameters: quick) else { return XCTFail("deveria aprender") }
        XCTAssertEqual(model.verdict(chance: model.keepChance([0.5, 0.5]), rules: .reject), .keep, "na dúvida, manter")
        XCTAssertEqual(model.verdict(chance: model.keepChance([0, 0.5]), rules: .reject), .reject)
        XCTAssertLessThan(model.lostGood ?? 1, 0.1)
        XCTAssertEqual(model.rulesLostGood, 1)
    }

    func testUnsureChoicesFollowTheRules() {
        XCTAssertEqual(SelectionModel.combine(chance: 0.55, rules: .reject, threshold: 0.5, margin: 0.1), .reject)
        XCTAssertEqual(SelectionModel.combine(chance: 0.45, rules: .keep, threshold: 0.5, margin: 0.1), .keep)
        XCTAssertEqual(SelectionModel.combine(chance: 0.7, rules: .reject, threshold: 0.5, margin: 0.1), .keep)
        XCTAssertEqual(SelectionModel.combine(chance: 0.3, rules: .keep, threshold: 0.5, margin: 0.1), .reject)
        XCTAssertEqual(SelectionModel.combine(chance: 0.5, rules: .reject, threshold: 0.5, margin: 0), .keep)
    }

    func testOldSettingsLearnByDefault() throws {
        let settings = try JSONDecoder().decode(CullingSettings.self, from: Data("{\"focusLevel\":\"tolerant\"}".utf8))
        XCTAssertTrue(settings.useLearning)
        XCTAssertEqual(settings.focusLevel, .tolerant)
        let decision = try JSONDecoder().decode(CullDecision.self, from: Data("{\"verdict\":\"keep\",\"rejectReasons\":[],\"flags\":[],\"score\":0.5,\"isSequencePick\":false,\"isHighlight\":false}".utf8))
        XCTAssertNil(decision.ruleVerdict)
        XCTAssertFalse(decision.changedByLearning)
    }

    func testMinimalFocusOnlyDropsVeryBlurryPhotos() {
        let base = CullingThresholds.forRigor(.balanced)
        let minimal = base.applying(.minimal)
        let tolerant = base.applying(.tolerant)
        XCTAssertLessThan(minimal.focusFloor, tolerant.focusFloor)
        XCTAssertGreaterThan(minimal.focusDeviations, tolerant.focusDeviations)
        XCTAssertLessThan(minimal.absoluteBlurFloor, tolerant.absoluteBlurFloor)

        // Foco mole (0,25) sai no tolerante e fica no mínimo; o muito borrado sai nos dois.
        let shots = (0..<40).map { Shot(focus: $0 == 0 ? 0.25 : ($0 == 1 ? 0.08 : 0.7), aesthetic: 0) }
        let analyses = shots.enumerated().map { analysis($0.element, index: $0.offset, event: 1) }
        var settings = CullingSettings()
        settings.focusLevel = .tolerant
        let tolerantDecisions = CullingEngine.evaluate(analyses, settings: settings)
        settings.focusLevel = .minimal
        let minimalDecisions = CullingEngine.evaluate(analyses, settings: settings)
        XCTAssertEqual(tolerantDecisions[analyses[0].id]?.verdict, .reject)
        XCTAssertEqual(minimalDecisions[analyses[0].id]?.verdict, .keep)
        XCTAssertEqual(minimalDecisions[analyses[1].id]?.verdict, .reject)
    }
}
