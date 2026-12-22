import Foundation
import XCTest
@testable import PhotoEditorCore

/// A mesma cena, na mesma luz: a exposição e a cor não dependem de quem está na foto.
final class SceneExposureTests: XCTestCase {
    /// Luz (gama) `ev` pontos mais clara ou mais escura.
    private func luma(_ value: Double, _ ev: Double) -> Double { pow(ExposureStats.linear(value) * pow(2, ev), 1 / 2.2) }

    private func reading(face: Double, background: Double? = 0.3, iso: Double? = 1600, fromRAW: Bool = true) -> SceneExposure.Reading {
        SceneExposure.Reading(
            camera: SceneExposure.cameraExposure(iso: iso, shutter: 1 / 200, aperture: 2.8),
            subject: ExposureStats.linear(face), background: background.map(ExposureStats.linear), fromRAW: fromRAW
        )
    }

    func testSkinDoesNotDecideTheExposure() {
        let you = reading(face: 0.45)
        let darker = SceneExposure.change(from: you, to: reading(face: luma(0.45, -1.5)))
        let lighter = SceneExposure.change(from: you, to: reading(face: luma(0.45, 1.5)))
        XCTAssertEqual(darker.scene, 0)
        XCTAssertEqual(darker.total, 0.3, accuracy: 0.001)
        XCTAssertEqual(lighter.total, -0.3, accuracy: 0.001)
    }

    func testUndoesWhatTheCameraChanged() {
        // A câmera subiu 1 ponto sozinha (um vestido preto na frente): a mesma pessoa saiu mais clara.
        let change = SceneExposure.change(from: reading(face: 0.4), to: reading(face: luma(0.4, 1), background: luma(0.3, 1), iso: 3200))
        XCTAssertEqual(change.total, -1, accuracy: 0.01)
    }

    func testKeepsWhatTheCameraGotRight() {
        // A luz caiu e a câmera acompanhou: a foto já está certa.
        XCTAssertEqual(SceneExposure.change(from: reading(face: 0.4), to: reading(face: 0.4, iso: 3200)).total, 0, accuracy: 0.01)
        // Você abriu 1 ponto para alguém no escuro: o app não desfaz.
        XCTAssertEqual(SceneExposure.change(from: reading(face: 0.4), to: reading(face: 0.4, background: luma(0.3, 1), iso: 3200)).total, 0, accuracy: 0.01)
    }

    func testFollowsTheLightWhenTheCameraDidNot() {
        // Tudo escureceu 2 pontos com a câmera igual: foi a luz.
        let change = SceneExposure.change(from: reading(face: 0.45), to: reading(face: luma(0.45, -2), background: luma(0.3, -2)))
        XCTAssertEqual(change.total, 1.8, accuracy: 0.01)
        // Só o fundo mudou (outro enquadramento): a exposição não.
        XCTAssertEqual(SceneExposure.change(from: reading(face: 0.45), to: reading(face: 0.45, background: luma(0.3, -2))).total, 0, accuracy: 0.01)
    }

    func testWithoutCameraData() {
        let a = reading(face: 0.4, iso: nil)
        XCTAssertEqual(SceneExposure.change(from: a, to: reading(face: luma(0.4, -1), background: luma(0.3, -1), iso: nil)).total, 1, accuracy: 0.01)
        XCTAssertEqual(SceneExposure.change(from: a, to: reading(face: luma(0.4, -1), iso: nil)).total, 0.3, accuracy: 0.01)
    }

    func testDifferentMeasurementsAreNotCompared() {
        XCTAssertEqual(SceneExposure.change(from: reading(face: 0.4, fromRAW: false), to: reading(face: 0.2)), .none)
    }

    func testNeverMovesTooFar() {
        let change = SceneExposure.change(from: reading(face: 0.9, background: 0.8, iso: nil), to: reading(face: 0.05, background: 0.06, iso: nil))
        XCTAssertLessThanOrEqual(change.total, 2.3)
    }
}

final class SceneConsistencyTests: XCTestCase {
    private let event = UUID()
    private let preset = LightroomPreset(id: "cor", name: "Cor", settings: DevelopSettings(values: ["Exposure2012": "+0.10", "HueAdjustmentOrange": "-6", "SaturationAdjustmentBlue": "-20", "ParametricShadows": "+5"]))
    private let start = Date(timeIntervalSince1970: 1_700_000_000)

    private func photo(_ index: Int, face: Double, asShot: Double = 4000, camera: String = "Canon EOS 5D Mark III") -> PhotoAnalysis {
        var photo = Fixtures.photo("F\(index).CR2", date: start.addingTimeInterval(Double(index) * 3), camera: camera, print: [0.1, 0.01 * Float(index)], asShot: asShot)
        photo.shutterSeconds = 1.0 / 200
        photo.aperture = 2.8
        photo.meteringVersion = 2
        photo.subject = SubjectStats(source: .faces, coverage: 0.1, meanLuma: face, p95Luma: min(0.9, face + 0.2), faceLuma: face, backgroundLuma: 0.25)
        return photo
    }

    private func example(_ index: Int, exposure: Double, temperature: Double = 4400, face: Double = 0.45, event: UUID? = nil) -> ExampleRecord {
        var settings = preset.settings
        settings.setNumber("Exposure2012", exposure)
        settings["WhiteBalance"] = "Custom"
        settings.setNumber("Temperature", temperature)
        settings.setNumber("Tint", 6)
        let source = photo(index, face: face)
        var example = ExampleRecord(id: "e\(index)", analysis: source, featurePrint: source.featurePrint!, presetID: preset.id, settings: settings)
        example.sessionID = event
        return example
    }

    private func planner(_ examples: [ExampleRecord], change: (inout EditingSettings) -> Void = { _ in }) -> EditPlanner {
        var settings = EditingSettings()
        settings.minimumExamples = 1
        settings.doubleCheck = false
        settings.defaultPresetID = preset.id
        change(&settings)
        return EditPlanner(presets: [preset], examples: examples, settings: settings, context: PlanningContext(eventID: event, recency: .off))
    }

    private func plans(_ planner: EditPlanner, _ photos: [PhotoAnalysis]) -> [EditPlan] {
        let all = planner.planAll(photos, groups: [photos.map(\.id)])
        return photos.map { all[$0.id]! }
    }

    /// O caso da revisão: a sua edição de +0,20 virava +1,70 e −1,30.
    func testYourEditGoesToEverySkinTheSame() {
        let yours = example(0, exposure: 0.2, event: event)
        let darker = pow(ExposureStats.linear(0.45) * pow(2, -1.5), 1 / 2.2), lighter = pow(ExposureStats.linear(0.45) * pow(2, 1.3), 1 / 2.2)
        let result = plans(planner([yours]), [photo(1, face: 0.45), photo(2, face: darker), photo(3, face: lighter)])
        XCTAssertEqual(result.map { $0.settings.double("Exposure2012")! }, [0.2, 0.5, -0.1])
    }

    func testPredictedSceneIgnoresSkinToo() {
        // Sem edição sua no evento: as previsões da cena ficam a no máximo 0,3 da exposição dela.
        let examples = (0..<9).map { example($0, exposure: 0.4) }
        let faces = [0.45, 0.46, 0.44, 0.2, 0.75]
        let photos = faces.enumerated().map { photo($0.offset, face: $0.element) }
        let adapted = planner(examples) { $0.neighborWeights.exposureAdaptation = 1 }
        let alone = photos.map { adapted.plan(for: $0, batch: BatchStats(photos: photos)).settings.double("Exposure2012")! }
        XCTAssertGreaterThan(alone.max()! - alone.min()!, 1.5)
        let result = plans(adapted, photos)
        let exposures = result.map { $0.settings.double("Exposure2012")! }
        XCTAssertLessThanOrEqual(exposures.max()! - exposures.min()!, 0.651)
        XCTAssertTrue(result[3].notes?.contains(.consistentExposure) ?? false)
        XCTAssertFalse(result[0].notes?.contains(.consistentExposure) ?? false)
    }

    func testYourEditLeadsTheScene() {
        // Uma foto copia a sua edição; a outra, menos parecida, acompanha.
        var far = photo(2, face: 0.45, asShot: 4300)
        far.featurePrint = [0.9, 0.4]
        let yours = example(0, exposure: 1, temperature: 5000, event: event)
        let others = (1..<6).map { example($0, exposure: 0, temperature: 4600) }
        let result = plans(planner([yours] + others), [photo(1, face: 0.45), far])
        XCTAssertTrue(result[0].notes?.contains(.eventTemplate) ?? false)
        XCTAssertFalse(result[1].notes?.contains(.eventTemplate) ?? false)
        XCTAssertEqual(result[1].settings.double("Exposure2012")!, 0.7, accuracy: 0.001)
        XCTAssertEqual(result[1].settings.double("Temperature"), 5000)
        XCTAssertEqual(result[1].settings.double("Tint"), 6)
    }

    func testOneSceneOneTemperature() {
        // O branco automático variou; a luz não.
        let examples = (0..<9).map { example($0, exposure: 0.2) }
        let photos = [3900.0, 4000, 4100, 4250, 3800].enumerated().map { photo($0.offset, face: 0.45, asShot: $0.element) }
        let temperatures = plans(planner(examples), photos).map { $0.settings.values["Temperature"] }
        XCTAssertEqual(Set(temperatures).count, 1)
        XCTAssertNotNil(temperatures[0])
        // Outra câmera e outra luz (bem diferente) ficam de fora.
        let mixed = photos + [photo(5, face: 0.45, asShot: 3000), photo(6, face: 0.45, asShot: 3900, camera: "Canon EOS R50")]
        let result = plans(planner(examples), mixed)
        XCTAssertNotEqual(result[5].settings.values["Temperature"], result[0].settings.values["Temperature"])
        XCTAssertNotEqual(result[6].settings.values["Temperature"], result[0].settings.values["Temperature"])
    }

    func testSwitchesAreRespected() {
        let photos = [0.45, 0.2, 0.75].enumerated().map { photo($0.offset, face: $0.element) }
        // Sem uniformizar a exposição, só com o preset: todas com a do preset.
        let off = planner([]) { $0.harmonizeExposure = false; $0.harmonizeWhiteBalance = false }
        XCTAssertEqual(plans(off, photos).map { $0.settings.double("Exposure2012")! }, [0.1, 0.1, 0.1])
    }
}

final class MonochromeRuleTests: XCTestCase {
    private func preset(_ name: String, group: String? = nil, _ values: [String: String], elements: [XMPNode] = []) -> LightroomPreset {
        LightroomPreset(id: name, name: name, group: group, settings: DevelopSettings(values: values, elements: elements))
    }

    func testWhatThePresetDoesDecides() {
        XCTAssertFalse(Monochrome.isMonochrome(preset("Palco", group: "P&B e Cor", ["Contrast2012": "+10"])))
        XCTAssertFalse(Monochrome.isMonochrome(preset("Quase P&B", ["Saturation": "-40"])))
        XCTAssertTrue(Monochrome.isMonochrome(preset("Noite", ["ConvertToGrayscale": "True"])))
        XCTAssertTrue(Monochrome.isMonochrome(preset("Noite", ["Saturation": "-100"])))
        let colors = Dictionary(uniqueKeysWithValues: DevelopCatalog.colors.map { ("SaturationAdjustment" + $0, "-100") })
        XCTAssertTrue(Monochrome.isMonochrome(preset("Noite", colors)))
        // Um perfil criativo que o app não lê por dentro: aí vale o nome do preset.
        let look = XMPNode("crs:Look", children: [XMPNode("rdf:Description", attributes: [XMPAttribute("crs:Name", "Filme 07")])])
        XCTAssertTrue(Monochrome.isMonochrome(preset("P&B Filme", [:], elements: [look])))
        XCTAssertFalse(Monochrome.isMonochrome(preset("Filme", group: "P&B", [:], elements: [look])))
    }

    func testIntensityNeverTouchesMonochrome() {
        let mono = preset("Noite", ["Saturation": "-100", "Contrast2012": "+40"])
        var settings = EditingSettings()
        settings.defaultPresetID = mono.id
        settings.harmonizeExposure = false
        settings.harmonizeWhiteBalance = false
        let planner = EditPlanner(presets: [mono], examples: [], settings: settings, context: PlanningContext(recency: .off, intensity: .natural))
        let plan = planner.plan(for: Fixtures.photo("A.CR2"), batch: BatchStats(photos: [Fixtures.photo("A.CR2")]))
        XCTAssertTrue(plan.isMonochrome)
        XCTAssertEqual(plan.settings.double("Saturation"), -100)
        XCTAssertEqual(plan.settings.double("Contrast2012"), 40)
        XCTAssertFalse(plan.notes?.contains(.softened) ?? false)
    }

    /// Câmera, filmadora e fotografia são a mesma prova dita três vezes.
    func testBackstageNeedsDifferentEvidence() {
        var photo = Fixtures.photo("A.CR2")
        photo.sceneLabels = ["camera", "camcorder", "photography", "video_camera", "electronics"].map { SceneLabel(identifier: $0, confidence: 0.9) }
        let single = SceneClassifier.assess(photo)
        XCTAssertEqual(single.backstage, 0.5, accuracy: 0.001)
        photo.sceneLabels?.append(SceneLabel(identifier: "tripod", confidence: 0.6))
        XCTAssertGreaterThan(SceneClassifier.assess(photo).backstage, 0.55)

        let mono = preset("Noite", ["ConvertToGrayscale": "True"]), color = preset("Cor", ["HueAdjustmentOrange": "-6"])
        var settings = EditingSettings()
        settings.defaultPresetID = color.id
        settings.sceneRules = SceneRules(backstage: .apply)
        let planner = EditPlanner(presets: [mono, color], examples: [], settings: settings)
        photo.sceneLabels?.removeLast()
        let plan = planner.plan(for: photo, batch: BatchStats(photos: [photo]))
        XCTAssertFalse(plan.isMonochrome)
        XCTAssertEqual(plan.suggestions.first?.reason, .backstage)
    }
}

final class PresetRecognitionTests: XCTestCase {
    private let zeros = Dictionary(uniqueKeysWithValues: DevelopCatalog.colors.flatMap { [("HueAdjustment" + $0, "0"), ("SaturationAdjustment" + $0, "0")] })

    private func preset(_ name: String, _ values: [String: String]) -> LightroomPreset {
        LightroomPreset(id: name, name: name, settings: DevelopSettings(values: zeros.merging(values) { $1 }))
    }

    /// O caso da revisão: uma foto sem preset "reconhecida" pelos zeros.
    func testZerosProveNothing() {
        let warm = preset("Quente", ["HueAdjustmentOrange": "-6", "SaturationAdjustmentBlue": "-20", "ParametricShadows": "+5"])
        XCTAssertNil(PresetMatcher.bestMatch(for: DevelopSettings(values: zeros.merging(["Exposure2012": "+0.40", "Contrast2012": "+5"]) { $1 }), among: [warm]))
        var edited = warm.settings
        edited["HueAdjustmentGreen"] = "+12"
        edited["Exposure2012"] = "+0.40"
        XCTAssertEqual(PresetMatcher.bestMatch(for: edited, among: [warm])?.id, "Quente")
    }

    func testTheOneThatExplainsMoreWins() {
        let small = preset("A", ["HueAdjustmentOrange": "-6", "SaturationAdjustmentBlue": "-20", "ParametricShadows": "+5"])
        var values = ["HueAdjustmentOrange": "-6", "SaturationAdjustmentBlue": "-20", "ParametricShadows": "+5"]
        for color in ["Red", "Yellow", "Aqua", "Purple"] { values["SaturationAdjustment" + color] = "-12" }
        let large = preset("B", values)
        // Você mexeu num ajuste do preset maior: ainda é ele.
        var edited = large.settings
        edited["SaturationAdjustmentRed"] = "-30"
        XCTAssertEqual(PresetMatcher.bestMatch(for: edited, among: [small, large])?.id, "B")
        XCTAssertEqual(PresetMatcher.bestMatch(for: edited, among: [large, small])?.id, "B")
    }

    func testTiesAlwaysBreakTheSameWay() {
        let values = ["HueAdjustmentOrange": "-6", "SaturationAdjustmentBlue": "-20", "ParametricShadows": "+5"]
        let a = preset("Alfa", values), b = preset("Beta", values)
        XCTAssertEqual(PresetMatcher.bestMatch(for: a.settings, among: [b, a])?.id, "Alfa")
        XCTAssertEqual(PresetMatcher.bestMatch(for: a.settings, among: [a, b])?.id, "Alfa")
        for _ in 0..<20 {
            let votes = Dictionary(uniqueKeysWithValues: ["d", "a", "c", "b"].shuffled().map { ($0, 0.25) })
            XCTAssertEqual(votes.highest?.key, "a")
        }
    }

    /// Presets só de luz e contraste não têm "assinatura": aí contam esses ajustes.
    func testToneOnlyPreset() {
        let tone = preset("Suave", ["Contrast2012": "-15", "Highlights2012": "-40", "Shadows2012": "+25", "Vibrance": "+8"])
        var edited = tone.settings
        edited["Shadows2012"] = "+40"
        XCTAssertEqual(PresetMatcher.bestMatch(for: edited, among: [tone])?.id, "Suave")
        XCTAssertNil(PresetMatcher.bestMatch(for: DevelopSettings(values: ["Contrast2012": "+20", "Vibrance": "+8"]), among: [tone]))
    }
}

final class FeaturePrintTests: XCTestCase {
    func testOnlyTheSameCalculationIsCompared() {
        let a = [Float](repeating: 0.1, count: 768), b = [Float](repeating: 0.2, count: 768)
        // Antes de o app gravar a versão, a conta era a revisão 2 (768 números).
        XCTAssertNotNil(FeaturePrint.distance(a, nil, b, 2))
        XCTAssertNil(FeaturePrint.distance(a, 2, b, 3))
        XCTAssertNil(FeaturePrint.distance(a, 2, [Float](repeating: 0.1, count: 2048), 2))
        XCTAssertNil(FeaturePrint.distance([], 2, [], 2))
        XCTAssertEqual(Stats.euclideanDistance([1, 2], [1, 2, 3]), .infinity)
        var photo = Fixtures.photo("A.CR2", print: a)
        XCTAssertTrue(photo.hasPrint(revision: 2))
        photo.printRevision = 3
        XCTAssertFalse(photo.hasPrint(revision: 2))
    }
}

/// As fotos mais parecidas, achadas sem pôr todas em ordem.
final class SimilarityTests: XCTestCase {
    func testSmallestInOrder() {
        XCTAssertEqual([3.0, 1, 2].indicesOfSmallest(2), [1, 2])
        // Num empate, a que vem antes.
        XCTAssertEqual([2.0, 1, 1, 2, 1].indicesOfSmallest(4), [1, 2, 4, 0])
        XCTAssertEqual([Double.infinity, 5, .nan, 4].indicesOfSmallest(9), [3, 1])
        XCTAssertEqual([1.0].indicesOfSmallest(0), [])
        XCTAssertEqual([Double]().indicesOfSmallest(3), [])
        var generator = SplitMix64(seed: 5)
        for _ in 0..<50 {
            let values = (0..<200).map { _ in Double(Int.random(in: 0..<60, using: &generator)) }
            let sorted = values.enumerated().sorted { ($0.element, $0.offset) < ($1.element, $1.offset) }.map(\.offset)
            XCTAssertEqual(values.indicesOfSmallest(17), Array(sorted.prefix(17)))
        }
    }

    /// O que falta numa das fotos não conta; o resto conta com o peso do perfil.
    func testMissingInformationDoesNotCount() {
        let weights = NeighborWeights(iso: 0.1, luma: 1, whiteBalance: 0.01, subject: 1, color: 1, scene: 1)
        let plain = Fixtures.photo("a", luma: 0.3, iso: nil, asShot: nil), bright = Fixtures.photo("b", luma: 0.5, iso: 800, asShot: 5000)
        XCTAssertEqual(PhotoTraits(plain, scene: nil).difference(to: PhotoTraits(bright, scene: nil), weights), 0.2, accuracy: 1e-9)
        let sensitive = Fixtures.photo("c", luma: 0.5, iso: 3200, asShot: 4000)
        // Dois pontos de ISO e 50 mireds.
        XCTAssertEqual(PhotoTraits(bright, scene: nil).difference(to: PhotoTraits(sensitive, scene: nil), weights), 0.2 + 0.5, accuracy: 1e-9)
        let backstage = SceneAssessment(backstage: 0.9, stage: 0.1, strangeColor: 0, categories: [])
        let stage = SceneAssessment(backstage: 0.1, stage: 0.7, strangeColor: 0, categories: [])
        XCTAssertEqual(PhotoTraits(plain, scene: backstage).difference(to: PhotoTraits(plain, scene: stage), weights), 0.8 + 0.3, accuracy: 1e-9)
        XCTAssertEqual(PhotoTraits(plain, scene: backstage).difference(to: PhotoTraits(plain, scene: nil), weights), 0)
    }
}
