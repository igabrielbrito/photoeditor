import Foundation
import XCTest
@testable import PhotoEditorCore

final class StylesAndRecencyTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let warm = LightroomPreset(id: "warm", name: "Palco Quente", settings: DevelopSettings(values: ["Exposure2012": "+0.20", "Contrast2012": "+20", "Clarity2012": "+10"]))
    private let soft = LightroomPreset(id: "soft", name: "Pregação Natural", settings: DevelopSettings(values: ["Exposure2012": "+0.10", "Contrast2012": "+5", "Clarity2012": "+0"]))
    private let mine = PhotoStyle(name: "Gabriel")
    private let team = PhotoStyle(name: "Voluntários")

    private func example(_ id: String, preset: LightroomPreset, camera: String = "Canon EOS 5D Mark III", daysAgo: Double, print: [Float] = [0.1, 0.2], contrast: Double? = nil, shift: Double = 0, extra: [String: String] = [:], monochrome: Bool = false) -> ExampleRecord {
        var values = preset.settings.values
        if let contrast { values["Contrast2012"] = "+\(Int(contrast))" }
        let asShot = 4000.0
        values["Temperature"] = String(Int(Stats.kelvin(fromMired: Stats.mired(asShot) + shift)))
        if monochrome { values["ConvertToGrayscale"] = "True" }
        for (key, value) in extra { values[key] = value }
        var record = ExampleRecord(id: id, fileName: id, featurePrint: print, iso: 1600, meanLuma: 0.35, asShotTemperature: asShot, asShotTint: 4, cameraModel: camera, presetID: preset.id, settings: DevelopSettings(values: values), addedAt: now)
        record.editedAt = now.addingTimeInterval(-daysAgo * 86_400)
        return record
    }

    private func planner(_ examples: [ExampleRecord], recency: RecencyPreference = .medium, styles: Bool = false, k: Int = 3) -> EditPlanner {
        var settings = EditingSettings()
        settings.minimumExamples = 1
        settings.neighborWeights.neighbors = k
        settings.exposureBySubject = false
        settings.doubleCheck = false
        var book = StyleBook()
        if styles {
            book = StyleBook(styles: [mine, team], assignments: ["model:Canon EOS 5D Mark III": mine.id, "model:Canon EOS 6D": team.id])
        }
        return EditPlanner(presets: [warm, soft], examples: examples, settings: settings, context: PlanningContext(styleBook: book, recency: recency, now: now))
    }

    private func photo(camera: String = "Canon EOS 5D Mark III") -> PhotoAnalysis {
        Fixtures.photo("NEW.CR2", camera: camera, print: [0.1, 0.2], asShot: 4000)
    }

    func testRecencyHalvesEverySixMonths() {
        let context = PlanningContext(recency: .medium, now: now)
        XCTAssertEqual(ExampleWeighting.recency(example("a", preset: warm, daysAgo: 0), context: context), 1, accuracy: 0.001)
        XCTAssertEqual(ExampleWeighting.recency(example("b", preset: warm, daysAgo: 182), context: context), 0.5, accuracy: 0.01)
        // Nunca chega a zero.
        XCTAssertEqual(ExampleWeighting.recency(example("c", preset: warm, daysAgo: 3000), context: context), ExampleWeighting.recencyFloor, accuracy: 0.001)
        XCTAssertEqual(ExampleWeighting.recency(example("d", preset: warm, daysAgo: 3000), context: PlanningContext(recency: .off, now: now)), 1)
    }

    func testRecentEditsWinOverOldOnes() {
        // 3 fotos iguais editadas há 2 anos com um preset e 2 de agora com outro.
        let examples = (0..<3).map { example("old\($0)", preset: soft, daysAgo: 730) }
            + (0..<2).map { example("new\($0)", preset: warm, daysAgo: 5) }
        XCTAssertEqual(planner(examples, recency: .off, k: 5).plan(for: photo(), batch: BatchStats(medianLinearLuma: 0, medianAsShotMired: nil)).presetID, "soft")
        XCTAssertEqual(planner(examples, recency: .medium, k: 5).plan(for: photo(), batch: BatchStats(medianLinearLuma: 0, medianAsShotMired: nil)).presetID, "warm")
    }

    func testEachStyleFollowsItsOwnEditsButSharesTheLight() {
        // Você (5D) usa "Palco Quente"; os voluntários (6D), "Pregação Natural".
        // A luz pede +20 mired nas fotos dos dois.
        var examples = (0..<4).map { example("me\($0)", preset: warm, daysAgo: 10, shift: 20) }
        examples += (0..<4).map { example("vol\($0)", preset: soft, camera: "Canon EOS 6D", daysAgo: 10, shift: 20) }
        let styled = planner(examples, styles: true, k: 4)
        let batch = BatchStats(medianLinearLuma: 0, medianAsShotMired: nil)
        let mineplan = styled.plan(for: photo(), batch: batch)
        let teamPlan = styled.plan(for: photo(camera: "Canon EOS 6D"), batch: batch)
        XCTAssertEqual(mineplan.presetID, "warm")
        XCTAssertEqual(teamPlan.presetID, "soft")
        let expected = Stats.kelvin(fromMired: Stats.mired(4000) + 20)
        XCTAssertEqual(teamPlan.settings.double("Temperature") ?? 0, expected, accuracy: 60)
    }

    func testStyleOverrideOnImport() {
        var examples = (0..<4).map { example("me\($0)", preset: warm, daysAgo: 10) }
        examples += (0..<4).map { example("vol\($0)", preset: soft, camera: "Canon EOS 6D", daysAgo: 10) }
        var settings = EditingSettings()
        settings.minimumExamples = 1
        settings.neighborWeights.neighbors = 4
        settings.doubleCheck = false
        let book = StyleBook(styles: [mine, team], assignments: ["model:Canon EOS 5D Mark III": mine.id, "model:Canon EOS 6D": team.id])
        let override = EditPlanner(presets: [warm, soft], examples: examples, settings: settings, context: PlanningContext(styleBook: book, styleOverride: mine.id, recency: .medium, now: now))
        XCTAssertEqual(override.plan(for: photo(camera: "Canon EOS 6D"), batch: BatchStats(medianLinearLuma: 0, medianAsShotMired: nil)).presetID, "warm")
    }

    func testSerialNumberBeatsModel() {
        let book = StyleBook(styles: [mine, team], assignments: ["serial:111": mine.id, "model:Canon EOS 6D": team.id])
        XCTAssertEqual(book.styleID(for: CameraIdentity(model: "Canon EOS 6D", serial: "111")), mine.id)
        XCTAssertEqual(book.styleID(for: CameraIdentity(model: "Canon EOS 6D", serial: "222")), team.id)
        XCTAssertEqual(book.styleID(for: CameraIdentity(model: "Canon R6")), mine.id) // sem ligação: o primeiro
        XCTAssertFalse(book.isAssigned(CameraIdentity(model: "Canon R6")))
    }

    func testOutlierEditsWeighLess() {
        var examples = (0..<8).map { example("n\($0)", preset: warm, daysAgo: 10, contrast: 20 + Double($0 % 3)) }
        examples.append(example("wild", preset: warm, daysAgo: 10, contrast: 95))
        let typicality = ExampleWeighting.typicality(examples)
        XCTAssertEqual(typicality["n0"] ?? 0, 1, accuracy: 0.001)
        XCTAssertLessThan(typicality["wild"] ?? 1, 0.5)
    }

    func testSettingsThePresetDoesNotHaveAreCarriedOver() {
        // Você passou a usar ajustes que o preset não tem. Os que podem ir de
        // uma foto para outra entram; um recurso que o app não conhece, não
        // (foi assim que os contornos fantasmas apareceram).
        let extra = ["Dehaze": "+18", "GrainAmount": "20", "CameraProfile": "Camera Neutral", "GlowAmount": "+40", "GlowMode": "Trails"]
        let examples = (0..<3).map { example("g\($0)", preset: warm, daysAgo: 3, extra: extra) }
            + [example("plain", preset: warm, daysAgo: 400)]
        let plan = planner(examples, k: 4).plan(for: photo(), batch: BatchStats(medianLinearLuma: 0, medianAsShotMired: nil))
        XCTAssertEqual(plan.settings.double("Dehaze") ?? 0, 18, accuracy: 0.5)
        XCTAssertEqual(plan.settings.double("GrainAmount") ?? 0, 20, accuracy: 0.5)
        XCTAssertEqual(plan.settings.values["CameraProfile"], "Camera Neutral")
        XCTAssertNil(plan.settings.values["GlowAmount"])
        XCTAssertNil(plan.settings.values["GlowMode"])
    }

    func testPresetSimilarity() {
        let twin = LightroomPreset(id: "twin", name: "Palco Quente 2", settings: DevelopSettings(values: ["Exposure2012": "+0.25", "Contrast2012": "+22", "Clarity2012": "+10"]))
        XCTAssertTrue(PresetSimilarity.nearlyEqual(warm, twin))
        let mono = LightroomPreset(id: "pb", name: "P&B", settings: DevelopSettings(values: ["ConvertToGrayscale": "True", "Contrast2012": "+20"]))
        XCTAssertFalse(PresetSimilarity.nearlyEqual(warm, mono))
    }

    func testReportShowsStylesConfusionsAndMired() {
        var examples: [ExampleRecord] = []
        for event in 0..<6 {
            for index in 0..<8 {
                let isMine = index % 2 == 0
                var record = example("e\(event)-\(index)", preset: index % 4 == 1 ? soft : warm, camera: isMine ? "Canon EOS 5D Mark III" : "Canon EOS 6D", daysAgo: Double(60 * (6 - event)), print: [Float(index) * 0.05, Float(event) * 0.01], shift: Double(index % 3) * 4, monochrome: index == 7)
                record.source = "Culto \(event)"
                examples.append(record)
            }
        }
        let book = StyleBook(styles: [mine, team], assignments: ["model:Canon EOS 5D Mark III": mine.id, "model:Canon EOS 6D": team.id])
        guard let outcome = LearningTrainer.run(examples: examples, presets: [warm, soft], settings: EditingSettings(), calibrate: false, now: now, context: PlanningContext(styleBook: book, recency: .medium, now: now)) else {
            return XCTFail("sem resultado")
        }
        XCTAssertEqual(outcome.report.styles?.map(\.name).sorted(), ["Gabriel", "Voluntários"])
        XCTAssertNotNil(outcome.report.best?.temperatureMiredError)
        XCTAssertNotNil(outcome.report.recent)
        XCTAssertEqual(outcome.report.recentEventCount, 2)
    }

    func testOldProfilesDecodeWithDefaults() throws {
        let profile = try JSONDecoder().decode(Profile.self, from: Data(#"{"name":"Cultos"}"#.utf8))
        XCTAssertFalse(profile.styleBook.isActive)
        XCTAssertEqual(profile.editing.recency, .medium)
    }
}
