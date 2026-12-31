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
        // Mesma cena, rosto mais escuro e o branco automático em outro valor.
        let plan = planner([template]).plan(for: photo("p", print: [0.25, 0.2], asShot: 3800, key: 0.3), batch: BatchStats(medianLinearLuma: 0, medianAsShotMired: nil))
        XCTAssertTrue(plan.notes?.contains(.eventTemplate) ?? false)
        XCTAssertEqual(plan.settings.double("Clarity2012"), 22)
        // O rosto só faz o ajuste fino.
        XCTAssertEqual(plan.settings.double("Exposure2012") ?? 0, 0.8, accuracy: 0.001)
        // A mesma câmera: a mesma temperatura, exata.
        XCTAssertEqual(plan.settings.double("Temperature"), 4600)
        XCTAssertEqual(plan.settings.double("Tint"), 10)
        // Outra câmera mede em outra escala: o mesmo desvio em relação a ela.
        var other = photo("q", print: [0.25, 0.2], asShot: 3800, key: 0.4)
        other.cameraModel = "Canon EOS R50"
        let shift = Stats.mired(4600) - Stats.mired(4000)
        let moved = planner([template]).plan(for: other, batch: BatchStats(medianLinearLuma: 0, medianAsShotMired: nil))
        XCTAssertEqual(moved.settings.double("Temperature") ?? 0, Stats.kelvin(fromMired: Stats.mired(3800) + shift), accuracy: 60)
    }

    /// A redução de ruído do Lightroom guarda os pixels já processados da foto
    /// (FilterList + Table_...). Em outra foto, ela aparece sobreposta.
    func testDenoisePixelsNeverCopied() {
        var template = edited("t", print: [0.2, 0.2], exposure: "+0.50", temperature: 4600, key: 0.4)
        template.settings.elements.append(XMPNode("crs:FilterList", children: [XMPNode("crs:Filters")]))
        template.settings.values["Table_71FC6FB5291361B57D07E7AE54FA82D5"] = "T5000pY"
        let plan = planner([template]).plan(for: photo("p", print: [0.25, 0.2], asShot: 3800, key: 0.3), batch: BatchStats(medianLinearLuma: 0, medianAsShotMired: nil))
        XCTAssertNil(plan.settings.element("FilterList"))
        XCTAssertFalse(plan.settings.values.keys.contains { $0.hasPrefix("Table_") })
        // Plano antigo (já com os pixels de outra foto): o arquivo sai sem eles.
        let old = EditPlan(presetID: nil, settings: template.settings, source: .preset)
        let sidecar = SidecarComposer.compose(decision: nil, plan: old, output: OutputSettings(), creatorTool: "t")
        XCTAssertNil(sidecar.settings.element("FilterList"))
        XCTAssertFalse(sidecar.settings.values.keys.contains { $0.hasPrefix("Table_") })
        XCTAssertFalse(sidecar.xmlString().contains("FilterList"))
    }

    /// Máscaras de IA, desfoque de lente e retoques são de uma foto só:
    /// copiados para outra, deixam contornos fantasmas das pessoas.
    func testPhotoSpecificEditsNeverCopied() {
        var template = edited("t", print: [0.2, 0.2], exposure: "+0.50", temperature: 4600, key: 0.4)
        template.settings.elements += [
            XMPNode("crs:MaskGroupBasedCorrections", children: [XMPNode("rdf:Seq")]),
            XMPNode("crs:LensBlur", attributes: [XMPAttribute("crs:Active", "true")]),
            XMPNode("crs:RetouchAreas", children: [XMPNode("rdf:Seq")])
        ]
        template.settings.values["LensBlurAmount"] = "50"
        template.settings.values["DepthMapInfo"] = "x"
        func check(_ plan: EditPlan, _ name: String) {
            XCTAssertEqual(plan.settings.portable().elements, plan.settings.elements, name)
            XCTAssertNil(plan.settings.element("MaskGroupBasedCorrections"), name)
            XCTAssertNil(plan.settings.element("LensBlur"), name)
            XCTAssertNil(plan.settings.element("RetouchAreas"), name)
            XCTAssertNil(plan.settings.values["LensBlurAmount"], name)
        }
        // A edição da mesma cena.
        let same = planner([template]).plan(for: photo("p", print: [0.25, 0.2], asShot: 3800, key: 0.3), batch: BatchStats(medianLinearLuma: 0, medianAsShotMired: nil))
        XCTAssertTrue(same.notes?.contains(.eventTemplate) ?? false)
        check(same, "mesma cena")
        // Fotos parecidas sem preset reconhecido (parte da edição da foto parecida).
        var other = template
        other.sessionID = nil
        other.presetID = nil
        var settings = EditingSettings()
        settings.minimumExamples = 1
        settings.doubleCheck = false
        let noPreset = EditPlanner(presets: [], examples: [other, other], settings: settings, context: PlanningContext(recency: .off))
        check(noPreset.plan(for: photo("q", print: [0.25, 0.2], asShot: 3800, key: 0.3), batch: BatchStats(medianLinearLuma: 0, medianAsShotMired: nil)), "sem preset")
    }

    func testOtherSceneIsNotCopied() {
        let template = edited("t", print: [0.2, 0.2], exposure: "+0.50", temperature: 4600, key: 0.4)
        let plan = planner([template]).plan(for: photo("p", print: [1.5, 0.9], asShot: 3800, key: 0.3), batch: BatchStats(medianLinearLuma: 0, medianAsShotMired: nil))
        XCTAssertFalse(plan.notes?.contains(.eventTemplate) ?? false)
    }

    func testFrameLikeYourCrop() {
        let template = edited("t", print: [0.2, 0.2], exposure: "+0.50", temperature: 4600, key: 0.4, crop: true)
        let plan = planner([template], cropping: .frame).plan(for: photo("p", print: [0.21, 0.2], asShot: 4000, key: 0.4), batch: BatchStats(medianLinearLuma: 0, medianAsShotMired: nil))
        // Nunca corrige a perspectiva nem gira.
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

    func testNeverRotates() {
        // Você endireitou a foto parecida no Lightroom: o recorte girado não é repetido.
        var rotated = edited("r", print: [0.2, 0.2], exposure: "+0.50", temperature: 4600, key: 0.4, crop: true)
        rotated.settings.values["CropAngle"] = "-2.5"
        XCTAssertNil(Framing.crop(of: rotated))
        let plan = planner([rotated], cropping: .frame).plan(for: photo("p", print: [0.21, 0.2], asShot: 4000, key: 0.4), batch: BatchStats(medianLinearLuma: 0, medianAsShotMired: nil))
        XCTAssertNil(plan.settings.values["HasCrop"])
        XCTAssertNotEqual(plan.settings.values["CropAngle"].flatMap(Double.init).map { abs($0) > 0.001 }, true)
        XCTAssertFalse(plan.notes?.contains(.leveled) ?? false)
    }

    func testOldCroppingChoicesDecode() throws {
        func decode(_ raw: String) throws -> CroppingMode {
            try JSONDecoder().decode(CroppingMode.self, from: Data("\"\(raw)\"".utf8))
        }
        XCTAssertEqual(try decode("levelAndFrame"), .frame)
        XCTAssertEqual(try decode("level"), .off)
        XCTAssertEqual(try decode("off"), .off)
        XCTAssertEqual(try decode("frame"), .frame)
    }
}
