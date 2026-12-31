import Foundation
import XCTest
@testable import PhotoEditorCore

final class IntensityTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let strong = LightroomPreset(id: "strong", name: "Palco", settings: DevelopSettings(
        values: ["Exposure2012": "+0.20", "Contrast2012": "+40", "Clarity2012": "+30", "Vibrance": "+20", "Highlights2012": "-60", "Sharpness": "60"],
        elements: [XMPNode("crs:ToneCurvePV2012", children: [XMPNode("rdf:Seq", children: [XMPNode("rdf:li", text: "0, 20"), XMPNode("rdf:li", text: "255, 235")])])]
    ))

    private func planner(_ examples: [ExampleRecord] = [], intensity: StyleIntensity) -> EditPlanner {
        var settings = EditingSettings()
        settings.defaultPresetID = "strong"
        settings.minimumExamples = 1
        settings.exposureBySubject = false
        settings.harmonizeExposure = false
        settings.harmonizeWhiteBalance = false
        settings.doubleCheck = false
        return EditPlanner(presets: [strong], examples: examples, settings: settings, context: PlanningContext(recency: .off, now: now, intensity: intensity))
    }

    private let photo = Fixtures.photo("NEW.CR2", print: [0.1, 0.2], asShot: 4000)
    private let batch = BatchStats(medianLinearLuma: 0, medianAsShotMired: nil)

    func testNaturalSoftensTheLookButNotTheLight() {
        let full = planner(intensity: .full).plan(for: photo, batch: batch)
        let natural = planner(intensity: .natural).plan(for: photo, batch: batch)
        XCTAssertEqual(full.settings.double("Contrast2012"), 40)
        XCTAssertEqual(natural.settings.double("Contrast2012"), 20)
        XCTAssertEqual(natural.settings.double("Clarity2012"), 15)
        // Realces: só metade da suavização (protegem a luz do palco).
        XCTAssertEqual(natural.settings.double("Highlights2012"), -45)
        // Luz e nitidez continuam.
        XCTAssertEqual(natural.settings.double("Exposure2012"), 0.2)
        XCTAssertEqual(natural.settings.double("Sharpness"), 60)
        // Curva mais perto da reta.
        let points = natural.settings.element("ToneCurvePV2012")?.child("rdf:Seq")?.children.compactMap(\.text)
        XCTAssertEqual(points, ["0, 10", "255, 245"])
        XCTAssertTrue(natural.notes?.contains(.softened) ?? false)
        XCTAssertFalse(full.notes?.contains(.softened) ?? false)
    }

    func testEditsFromNaturalEventsAreNotSoftenedTwice() {
        // Exemplos de um evento que você pediu natural (já editados natural).
        let examples = (0..<3).map { index -> ExampleRecord in
            var values = strong.settings.values
            values["Contrast2012"] = "+20"
            var record = ExampleRecord(id: "n\(index)", fileName: "n\(index)", featurePrint: [0.1, 0.2 + Float(index) * 0.01], iso: 1600, meanLuma: 0.35, asShotTemperature: 4000, asShotTint: 4, cameraModel: "Canon EOS 5D Mark III", presetID: "strong", settings: DevelopSettings(values: values, elements: strong.settings.elements), addedAt: now)
            record.intensity = .natural
            return record
        }
        let plan = planner(examples, intensity: .natural).plan(for: photo, batch: batch)
        XCTAssertEqual(plan.settings.double("Contrast2012"), 20)
        XCTAssertFalse(plan.notes?.contains(.softened) ?? false)
    }

    func testOtherIntensityWeighsLessInTheLook() {
        func record(_ id: String, contrast: Int, intensity: StyleIntensity?) -> ExampleRecord {
            var values = strong.settings.values
            values["Contrast2012"] = "+\(contrast)"
            var record = ExampleRecord(id: id, fileName: id, featurePrint: [0.1, 0.2], iso: 1600, meanLuma: 0.35, asShotTemperature: 4000, asShotTint: 4, cameraModel: "Canon EOS 5D Mark III", presetID: "strong", settings: DevelopSettings(values: values), addedAt: now)
            record.intensity = intensity
            return record
        }
        let examples = [record("full", contrast: 40, intensity: nil), record("soft", contrast: 10, intensity: .natural)]
        let full = planner(examples, intensity: .full).plan(for: photo, batch: batch).settings.double("Contrast2012") ?? 0
        // Com o evento no perfil inteiro, a edição natural puxa menos.
        XCTAssertGreaterThan(full, 25)
    }
}
