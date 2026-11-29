import Foundation
import XCTest
@testable import PhotoEditorCore

/// Perfil novo: presets criados a partir das próprias edições, importados
/// depois dos exemplos, e um P&B entre eles.
final class PresetFallbackTests: XCTestCase {
    private let mono = LightroomPreset(id: "pb", name: "Gala P&B", settings: DevelopSettings(values: ["ConvertToGrayscale": "True", "Contrast2012": "+30", "SplitToningShadowHue": "40"]))
    private let gold = LightroomPreset(id: "gold", name: "Gala Dourado", settings: DevelopSettings(values: ["Contrast2012": "+15", "SplitToningHighlightHue": "45", "SplitToningHighlightSaturation": "20", "Vibrance": "+10", "ParametricShadows": "+10"]))
    private let cool = LightroomPreset(id: "cool", name: "Gala Frio", settings: DevelopSettings(values: ["Contrast2012": "+5", "SplitToningHighlightHue": "210", "SplitToningHighlightSaturation": "15", "Vibrance": "-5", "ParametricShadows": "-5"]))

    /// Exemplo com os ajustes de um preset, mas sem preset reconhecido (lido antes da importação).
    private func example(_ id: String, from preset: LightroomPreset, print: [Float]) -> ExampleRecord {
        var values = preset.settings.values
        values["Exposure2012"] = "+0.30"
        values["Temperature"] = "4300"
        return ExampleRecord(id: id, fileName: id, featurePrint: print, iso: 1600, meanLuma: 0.35, asShotTemperature: 4000, asShotTint: 4, cameraModel: "Canon EOS 5D Mark III", presetID: nil, settings: DevelopSettings(values: values))
    }

    private func planner(_ examples: [ExampleRecord], defaultPreset: String?) -> EditPlanner {
        var settings = EditingSettings()
        settings.minimumExamples = 1
        settings.defaultPresetID = defaultPreset
        settings.doubleCheck = false
        settings.neighborWeights.neighbors = 3
        settings.sceneRules = SceneRules(backstage: .ignore, strangeColor: .ignore)
        return EditPlanner(presets: [mono, gold, cool], examples: examples, settings: settings)
    }

    func testExamplesWithoutPresetGetTheMatchingOne() {
        let examples = (0..<4).map { example("g\($0)", from: gold, print: [0.1, Float($0) * 0.01]) }
        let plan = planner(examples, defaultPreset: "pb").plan(for: Fixtures.photo("NEW.CR2", print: [0.1, 0.0], asShot: 4000), batch: BatchStats(medianLinearLuma: 0, medianAsShotMired: nil))
        XCTAssertEqual(plan.presetID, "gold")
        XCTAssertFalse(plan.isMonochrome)
    }

    func testSamePhotoAsTheExampleGetsItsPreset() {
        let examples = [example("same", from: cool, print: [0.5, 0.5]), example("other", from: gold, print: [0.9, 0.1])]
        let plan = planner(examples, defaultPreset: "pb").plan(for: Fixtures.photo("SAME.CR2", print: [0.5, 0.5], asShot: 4000), batch: BatchStats(medianLinearLuma: 0, medianAsShotMired: nil))
        XCTAssertEqual(plan.presetID, "cool")
    }

    func testColorPhotoNeverGetsMonochromeDefault() {
        // Edições de cor que não combinam com nenhum preset: fica com o colorido mais parecido.
        var values = gold.settings.values
        values["Vibrance"] = "+40"
        values["SplitToningHighlightSaturation"] = "60"
        let odd = (0..<3).map { ExampleRecord(id: "o\($0)", fileName: "o\($0)", featurePrint: [0.2, 0.2], iso: 1600, meanLuma: 0.35, asShotTemperature: 4000, asShotTint: 4, cameraModel: nil, presetID: nil, settings: DevelopSettings(values: values)) }
        let plan = planner(odd, defaultPreset: "pb").plan(for: Fixtures.photo("X.CR2", print: [0.2, 0.2], asShot: 4000), batch: BatchStats(medianLinearLuma: 0, medianAsShotMired: nil))
        XCTAssertNotEqual(plan.presetID, "pb")
        XCTAssertFalse(plan.isMonochrome)
    }

    func testRematchKeepsKnownPresets() {
        var known = example("k", from: gold, print: [0.1])
        known.presetID = "cool"
        let result = PresetMatcher.rematch([known, example("u", from: gold, print: [0.1])], presets: [mono, gold, cool])
        XCTAssertEqual(result.map(\.presetID), ["cool", "gold"])
    }
}
