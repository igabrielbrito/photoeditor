import XCTest
@testable import PhotoEditorCore

final class EditingTests: XCTestCase {
    private func preset() throws -> LightroomPreset {
        try LightroomPreset.parse(Fixtures.presetXMP)
    }

    func testPresetModeAppliesPresetAndHarmonizesExposure() throws {
        let preset = try preset()
        var settings = EditingSettings()
        settings.defaultPresetID = preset.id
        let planner = EditPlanner(presets: [preset], examples: [], settings: settings)

        // Foto uma parada mais escura que o típico do evento.
        let batch = BatchStats(medianLinearLuma: pow(0.35, 2.2), medianAsShotMired: nil)
        let dark = Fixtures.photo("A.CR2", luma: 0.35 * pow(0.5, 1 / 2.2))
        let plan = planner.plan(for: dark, batch: batch)

        XCTAssertEqual(plan.source, .preset)
        XCTAssertEqual(plan.presetID, preset.id)
        // +0.30 do preset + metade de 1 EV = +0.80
        XCTAssertEqual(plan.settings.double("Exposure2012")!, 0.8, accuracy: 0.001)
        XCTAssertEqual(plan.settings["Highlights2012"], "-45")
        XCTAssertNotNil(plan.settings.element("ToneCurvePV2012"))
        XCTAssertEqual(plan.settings["ProcessVersion"], "15.4")
    }

    func testExposureShiftIsLimited() throws {
        let preset = try preset()
        var settings = EditingSettings()
        settings.defaultPresetID = preset.id
        settings.maxExposureShift = 0.5
        let planner = EditPlanner(presets: [preset], examples: [], settings: settings)
        let batch = BatchStats(medianLinearLuma: pow(0.5, 2.2), medianAsShotMired: nil)
        let veryDark = Fixtures.photo("A.CR2", luma: 0.02)
        XCTAssertEqual(planner.plan(for: veryDark, batch: batch).settings.double("Exposure2012")!, 0.8, accuracy: 0.001)
    }

    func testWithoutPresetAndHarmonizationNothingIsWritten() {
        var settings = EditingSettings()
        settings.harmonizeExposure = false
        let planner = EditPlanner(presets: [], examples: [], settings: settings)
        let plan = planner.plan(for: Fixtures.photo("A.CR2"), batch: BatchStats(photos: [Fixtures.photo("A.CR2")]))
        XCTAssertEqual(plan.source, .none)
        XCTAssertTrue(plan.settings.isEmpty)
    }

    func testPresetMatcherRecognizesPresetDespiteRetouches() throws {
        let preset = try preset()
        var edited = preset.settings
        edited.setNumber("Exposure2012", 1.1)
        edited.setNumber("Temperature", 4300)
        edited.setNumber("Clarity2012", 20)

        var other = preset
        other.id = "outro"
        other.settings["HueAdjustmentOrange"] = "+40"
        other.settings["SaturationAdjustmentBlue"] = "+30"
        other.settings["SplitToningShadowHue"] = "20"
        other.settings["ColorGradeMidtoneHue"] = "200"
        other.settings.elements = []

        XCTAssertEqual(PresetMatcher.bestMatch(for: edited, among: [other, preset])?.id, preset.id)
        XCTAssertNil(PresetMatcher.bestMatch(for: DevelopSettings(values: ["Exposure2012": "+1.00"]), among: [preset]))
    }

    func testLearnsFromSimilarExamples() throws {
        let preset = try preset()
        // Exemplos: cena A (vetor ~0) sempre com +0.70 e 3800K a partir de 4500K "como fotografado".
        var examples: [ExampleRecord] = []
        for index in 0..<10 {
            var settings = preset.settings
            settings.setNumber("Exposure2012", 0.7)
            settings["WhiteBalance"] = "Custom"
            settings.setNumber("Temperature", 3800)
            settings.setNumber("Tint", 10)
            examples.append(ExampleRecord(id: "a\(index)", fileName: "A\(index).CR2", featurePrint: [0, 0, Float(index) * 0.001], iso: 1600, meanLuma: 0.3, asShotTemperature: 4500, asShotTint: 4, cameraModel: nil, presetID: preset.id, settings: settings))
        }
        // Cena B (vetor ~5) com outro estilo.
        for index in 0..<10 {
            var settings = preset.settings
            settings.setNumber("Exposure2012", -0.4)
            examples.append(ExampleRecord(id: "b\(index)", fileName: "B\(index).CR2", featurePrint: [5, 5, 5], iso: 100, meanLuma: 0.6, asShotTemperature: 6000, asShotTint: 0, cameraModel: nil, presetID: preset.id, settings: settings))
        }
        var editing = EditingSettings()
        editing.minimumExamples = 10
        let planner = EditPlanner(presets: [preset], examples: examples, settings: editing)

        let photo = Fixtures.photo("NEW.CR2", luma: 0.3, print: [0.01, 0, 0], iso: 1600, asShot: 4500)
        let plan = planner.plan(for: photo, batch: BatchStats(photos: [photo]))
        XCTAssertEqual(plan.source, .examples)
        XCTAssertEqual(plan.presetID, preset.id)
        XCTAssertEqual(plan.settings.double("Exposure2012")!, 0.7, accuracy: 0.051)
        XCTAssertEqual(plan.settings["WhiteBalance"], "Custom")
        XCTAssertEqual(plan.settings.double("Temperature")!, 3800, accuracy: 60)
        XCTAssertEqual(plan.settings.double("Tint")!, 10, accuracy: 1)
        XCTAssertEqual(plan.referenceFiles.count, 3)

        // A mudança de balanço de branco é relativa: se a câmera viu 5000K, o resultado é mais quente que 3800K.
        let warmer = Fixtures.photo("NEW2.CR2", luma: 0.3, print: [0.01, 0, 0], iso: 1600, asShot: 5000)
        XCTAssertGreaterThan(planner.plan(for: warmer, batch: BatchStats(photos: [warmer])).settings.double("Temperature")!, 3900)
    }

    func testComposerMarksRejectedPhotos() {
        let decision = CullDecision(verdict: .reject, rejectReasons: [.blurry], flags: [.eyesClosed])
        var words = OutputSettings()
        words.writeKeywords = true
        let sidecar = SidecarComposer.compose(decision: decision, plan: nil, output: words, creatorTool: "PhotoEditor")
        // Padrão: a marca de rejeitada (sem estrelas no Lightroom).
        XCTAssertEqual(sidecar.rating, -1)
        XCTAssertEqual(sidecar.keywords, ["PhotoEditor: rejeitada", "PhotoEditor: desfocada", "PhotoEditor: olhos fechados"])

        var stars = OutputSettings()
        stars.rejectMarking = .oneStar
        XCTAssertEqual(SidecarComposer.compose(decision: decision, plan: nil, output: stars, creatorTool: "PhotoEditor").rating, 1)

        var output = OutputSettings()
        output.rejectMarking = .redLabel
        output.writeKeywords = false
        let labelled = SidecarComposer.compose(decision: decision, plan: nil, output: output, creatorTool: "PhotoEditor")
        XCTAssertNil(labelled.rating)
        XCTAssertEqual(labelled.label, "Red")
        XCTAssertTrue(labelled.keywords.isEmpty)
    }

    func testManualOverrideWins() {
        var photo = SessionPhoto(id: "A.CR2", decision: CullDecision(verdict: .reject, rejectReasons: [.blurry]))
        XCTAssertEqual(photo.verdict, .reject)
        photo.override = .keep
        XCTAssertEqual(photo.verdict, .keep)
        XCTAssertEqual(photo.effectiveDecision?.rejectReasons, [])
        XCTAssertEqual(photo.effectiveDecision?.flags, [.blurry])
    }
}
