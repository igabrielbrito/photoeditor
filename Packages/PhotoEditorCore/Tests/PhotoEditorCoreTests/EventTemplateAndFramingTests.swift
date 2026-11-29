import Foundation
import XCTest
@testable import PhotoEditorCore

final class EventTemplateAndFramingTests: XCTestCase {
    private let event = UUID()
    private let red = LightroomPreset(id: "red", name: "Tapete", settings: DevelopSettings(values: ["Contrast2012": "+10", "SplitToningHighlightHue": "30", "ParametricShadows": "+5", "SplitToningHighlightSaturation": "10"]))

    private func edited(_ id: String, print: [Float], exposure: String, temperature: Double, key: Double, crop: Bool = false) -> ExampleRecord {
        var values = red.settings.values
        values["Exposure2012"] = exposure
        values["Temperature"] = String(Int(temperature))
        values["Tint"] = "+10"
        values["Clarity2012"] = "+22"
        if crop {
            values["HasCrop"] = "True"
            values["CropTop"] = "0.1"; values["CropLeft"] = "0.2"; values["CropBottom"] = "0.9"; values["CropRight"] = "0.8"
        }
        var record = ExampleRecord(id: id, fileName: id, featurePrint: print, iso: 1600, meanLuma: 0.35, asShotTemperature: 4000, asShotTint: 4, cameraModel: "Canon EOS 5D Mark III", presetID: "red", settings: DevelopSettings(values: values))
        record.sessionID = event
        record.subject = SubjectStats(source: .faces, bounds: NormalizedRect(x: 0.45, y: 0.3, width: 0.1, height: 0.3), coverage: 0.03, meanLuma: key, p95Luma: 0.8, highlightClip: 0, faceLuma: key, backgroundLuma: 0.2, backgroundShadowClip: 0)
        record.pixelWidth = 6000; record.pixelHeight = 4000; record.orientation = 1
        return record
    }

    private func photo(_ id: String, print: [Float], asShot: Double, key: Double) -> PhotoAnalysis {
        var analysis = Fixtures.photo(id, print: print, asShot: asShot)
        analysis.subject = SubjectStats(source: .faces, bounds: NormalizedRect(x: 0.3, y: 0.25, width: 0.1, height: 0.3), coverage: 0.03, meanLuma: key, p95Luma: 0.8, highlightClip: 0, faceLuma: key, backgroundLuma: 0.2, backgroundShadowClip: 0)
        analysis.pixelWidth = 6000; analysis.pixelHeight = 4000; analysis.orientation = 1
        return analysis
    }

    private func planner(_ examples: [ExampleRecord], cropping: CroppingMode = .off) -> EditPlanner {
        var settings = EditingSettings()
        settings.minimumExamples = 1
        settings.cropping = cropping
        settings.doubleCheck = false
        return EditPlanner(presets: [red], examples: examples, settings: settings, context: PlanningContext(eventID: event, recency: .off))
    }

    func testSameSceneCopiesYourEditAdjustingLight() {
        let template = edited("t", print: [0.2, 0.2], exposure: "+0.50", temperature: 4600, key: 0.4)
        // Mesma cena, rosto mais escuro e câmera mais quente.
        let plan = planner([template]).plan(for: photo("p", print: [0.25, 0.2], asShot: 3800, key: 0.3), batch: BatchStats(medianLinearLuma: 0, medianAsShotMired: nil))
        XCTAssertTrue(plan.notes?.contains(.eventTemplate) ?? false)
        XCTAssertEqual(plan.settings.double("Clarity2012"), 22)
        XCTAssertGreaterThan(plan.settings.double("Exposure2012") ?? 0, 0.5)
        let shift = Stats.mired(4600) - Stats.mired(4000)
        XCTAssertEqual(plan.settings.double("Temperature") ?? 0, Stats.kelvin(fromMired: Stats.mired(3800) + shift), accuracy: 60)
    }

    func testOtherSceneIsNotCopied() {
        let template = edited("t", print: [0.2, 0.2], exposure: "+0.50", temperature: 4600, key: 0.4)
        let plan = planner([template]).plan(for: photo("p", print: [1.5, 0.9], asShot: 3800, key: 0.3), batch: BatchStats(medianLinearLuma: 0, medianAsShotMired: nil))
        XCTAssertFalse(plan.notes?.contains(.eventTemplate) ?? false)
    }

    func testLevelAndFrame() {
        let template = edited("t", print: [0.2, 0.2], exposure: "+0.50", temperature: 4600, key: 0.4, crop: true)
        let plan = planner([template], cropping: .levelAndFrame).plan(for: photo("p", print: [0.21, 0.2], asShot: 4000, key: 0.4), batch: BatchStats(medianLinearLuma: 0, medianAsShotMired: nil))
        // Nunca corrige a perspectiva; sem fotos endireitadas suas, não gira.
        XCTAssertEqual(plan.settings.values["PerspectiveUpright"], "0")
        XCTAssertEqual(plan.settings.double("CropAngle"), 0)
        XCTAssertEqual(plan.settings.values["HasCrop"], "True")
        // A pessoa estava no centro do recorte; na foto nova ela está mais à esquerda: o recorte vai junto.
        let left = plan.settings.double("CropLeft") ?? 0, right = plan.settings.double("CropRight") ?? 0
        XCTAssertEqual((left + right) / 2, 0.35, accuracy: 0.03)
        XCTAssertEqual(right - left, 0.6, accuracy: 0.01)
    }

    func testOrientationRoundTrip() {
        let rect = NormalizedRect(x: 0.1, y: 0.2, width: 0.5, height: 0.3)
        for orientation in [1, 3, 6, 8] {
            let back = Framing.toDisplay(Framing.toSensor(rect, orientation: orientation), orientation: orientation)
            XCTAssertEqual(back.x, rect.x, accuracy: 1e-9)
            XCTAssertEqual(back.height, rect.height, accuracy: 1e-9)
        }
        // Foto em pé (6): a largura na tela é a altura no sensor.
        XCTAssertEqual(Framing.toSensor(rect, orientation: 6).height, rect.width, accuracy: 1e-9)
    }

    func testStraightenOnlyRotatesWithTheSignLearnedFromYourEdits() {
        // Você endireitou 4 fotos no Lightroom: o ângulo dele é o oposto do medido.
        var examples: [ExampleRecord] = []
        for index in 0..<4 {
            var record = edited("s\(index)", print: [Float(index), 9], exposure: "+0.10", temperature: 4300, key: 0.4)
            record.sessionID = nil
            record.horizonAngle = 1.5 + Double(index) * 0.2
            record.settings.values["CropAngle"] = String(-(1.5 + Double(index) * 0.2))
            examples.append(record)
        }
        XCTAssertEqual(Framing.straightenSign(examples), -1)
        var photo = photo("p", print: [5, 5], asShot: 4000, key: 0.4)
        photo.horizonAngle = 2
        let plan = planner(examples, cropping: .level).plan(for: photo, batch: BatchStats(medianLinearLuma: 0, medianAsShotMired: nil))
        XCTAssertEqual(plan.settings.double("CropAngle") ?? 0, -2, accuracy: 0.001)
        XCTAssertEqual(plan.settings.values["PerspectiveUpright"], "0")
        // O recorte encolhe para não sobrar borda vazia.
        XCTAssertGreaterThan(plan.settings.double("CropLeft") ?? 0, 0)
        // Foto reta não gira.
        photo.horizonAngle = 0.1
        XCTAssertNil(planner(examples, cropping: .level).plan(for: photo, batch: BatchStats(medianLinearLuma: 0, medianAsShotMired: nil)).settings.values["CropAngle"])
    }

    func testFitRotatedKeepsProportionAndCenter() {
        let fitted = Framing.fitRotated(NormalizedRect(x: 0, y: 0, width: 1, height: 1), angle: 3, aspect: 1.5)
        XCTAssertEqual(fitted.midX, 0.5, accuracy: 1e-9)
        XCTAssertEqual(fitted.width, fitted.height, accuracy: 1e-9)
        XCTAssertLessThan(fitted.width, 1)
        XCTAssertGreaterThan(fitted.width, 0.85)
    }
}
