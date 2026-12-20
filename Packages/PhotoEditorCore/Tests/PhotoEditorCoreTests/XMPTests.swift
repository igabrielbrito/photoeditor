import XCTest
@testable import PhotoEditorCore

final class XMPTests: XCTestCase {
    func testParsesNestedElementsAttributesAndEntities() throws {
        let node = try XMPParser.parse("""
        <?xml version="1.0" encoding="UTF-8"?>
        <!-- comentário -->
        <a:root x="1" y='dois &amp; três'><a:child>texto &lt;ok&gt; &#233;</a:child><a:empty/></a:root>
        """)
        XCTAssertEqual(node.name, "a:root")
        XCTAssertEqual(node.attribute("y"), "dois & três")
        XCTAssertEqual(node.children.count, 2)
        XCTAssertEqual(node.children[0].text, "texto <ok> é")
        XCTAssertNil(node.children[1].text)
        XCTAssertEqual(node.localName, "root")
        XCTAssertEqual(node.prefix, "a")
    }

    func testRejectsMismatchedTags() {
        XCTAssertThrowsError(try XMPParser.parse("<a><b></a></b>"))
        XCTAssertThrowsError(try XMPParser.parse("   "))
    }

    func testSerializationRoundTrips() throws {
        let original = try XMPParser.parse(Fixtures.presetXMP)
        let reparsed = try XMPParser.parse(original.xmlString())
        XCTAssertEqual(original, reparsed)
    }

    func testParsesLightroomPreset() throws {
        let preset = try LightroomPreset.parse(Fixtures.presetXMP, fileName: "Palco.xmp")
        XCTAssertEqual(preset.name, "Palco Quente & Suave")
        XCTAssertEqual(preset.group, "Cultos")
        XCTAssertEqual(preset.id, "6A1B2C3D4E5F40718293A4B5C6D7E8F9")
        XCTAssertEqual(preset.displayName, "Cultos · Palco Quente & Suave")
        XCTAssertEqual(preset.settings["Exposure2012"], "+0.30")
        XCTAssertEqual(preset.settings.double("Highlights2012"), -45)
        // Metadados de preset não viram ajuste.
        XCTAssertNil(preset.settings["PresetType"])
        XCTAssertNil(preset.settings["UUID"])
        XCTAssertNil(preset.settings.element("Name"))
        XCTAssertNil(preset.settings.element("Group"))
        // Ajustes estruturados são mantidos.
        XCTAssertNotNil(preset.settings.element("ToneCurvePV2012"))
        XCTAssertNotNil(preset.settings.element("Look"))
    }

    func testRejectsProfilesAsPresets() {
        let look = Fixtures.presetXMP.replacingOccurrences(of: "crs:PresetType=\"Normal\"", with: "crs:PresetType=\"Look\"")
        XCTAssertThrowsError(try LightroomPreset.parse(look)) { error in
            XCTAssertEqual(error as? LightroomPreset.ParseError, .notADevelopPreset(type: "Look"))
        }
    }

    func testNumberFormattingFollowsLightroomStyle() {
        var settings = DevelopSettings(values: ["Exposure2012": "+0.30", "Sharpness": "40"])
        settings.setNumber("Exposure2012", 0.5)
        XCTAssertEqual(settings["Exposure2012"], "+0.50")
        settings.setNumber("Exposure2012", -0.25)
        XCTAssertEqual(settings["Exposure2012"], "-0.25")
        settings.setNumber("Exposure2012", 0)
        XCTAssertEqual(settings["Exposure2012"], "0.00")
        settings.setNumber("Temperature", 5249.6)
        XCTAssertEqual(settings["Temperature"], "5250")
        settings.setNumber("Tint", 7)
        XCTAssertEqual(settings["Tint"], "+7")
        settings.setNumber("Sharpness", 35)
        XCTAssertEqual(settings["Sharpness"], "35")
    }

    func testSidecarRoundTrip() throws {
        let preset = try LightroomPreset.parse(Fixtures.presetXMP)
        var settings = preset.settings
        settings.setNumber("Exposure2012", 0.65)
        settings["WhiteBalance"] = "Custom"
        settings.setNumber("Temperature", 4800)
        let sidecar = Sidecar(settings: settings, rating: -1, label: "Red", keywords: ["PhotoEditor: desfocada"], creatorTool: "PhotoEditor 0.1.0")

        let xml = sidecar.xmlString()
        XCTAssertTrue(xml.contains("xmlns:crs=\"http://ns.adobe.com/camera-raw-settings/1.0/\""))
        XCTAssertTrue(xml.contains("xmlns:dc=\"http://purl.org/dc/elements/1.1/\""))
        XCTAssertTrue(xml.contains("crs:HasSettings=\"True\""))
        XCTAssertFalse(xml.contains("PresetType"))

        let parsed = try Sidecar.parse(xml)
        XCTAssertEqual(parsed.rating, -1)
        XCTAssertEqual(parsed.label, "Red")
        XCTAssertEqual(parsed.keywords, ["PhotoEditor: desfocada"])
        XCTAssertEqual(parsed.creatorTool, "PhotoEditor 0.1.0")
        XCTAssertEqual(parsed.settings["Exposure2012"], "+0.65")
        XCTAssertEqual(parsed.settings["Temperature"], "4800")
        XCTAssertEqual(parsed.settings.element("ToneCurvePV2012"), preset.settings.element("ToneCurvePV2012"))
        XCTAssertEqual(parsed.settings.element("Look"), preset.settings.element("Look"))
    }

    func testSidecarWriterNeverOverwritesEditedFiles() throws {
        let folder = try Fixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let image = folder.appendingPathComponent("IMG_0001.CR2")
        try Data([1, 2, 3]).write(to: image)

        let first = try SidecarWriter.write(Sidecar(rating: 0), for: image, reference: .init())
        guard case let .written(record) = first else { return XCTFail("deveria gravar") }
        XCTAssertTrue(SidecarWriter.isUnchanged(for: image, hash: record.hash))

        // O app pode regravar o próprio arquivo.
        let second = try SidecarWriter.write(Sidecar(rating: -1), for: image, reference: .init(written: record))
        guard case let .written(secondRecord) = second else { return XCTFail("deveria regravar") }

        // Um arquivo que o app não reconhece → o app não toca mais nele.
        try "<x:xmpmeta/>".write(to: Sidecar.sidecarURL(for: image), atomically: true, encoding: .utf8)
        XCTAssertEqual(try SidecarWriter.write(Sidecar(rating: 3), for: image, reference: .init(written: secondRecord)), .keptExisting)
        XCTAssertFalse(SidecarWriter.isUnchanged(for: image, hash: secondRecord.hash))

        // XMP que já existia antes do app (sem referência): nunca é sobrescrito.
        let other = folder.appendingPathComponent("IMG_0002.CR2")
        try Sidecar(settings: DevelopSettings(values: ["Exposure2012": "+1.00"]), rating: 2).xmlString().write(to: Sidecar.sidecarURL(for: other), atomically: true, encoding: .utf8)
        XCTAssertEqual(try SidecarWriter.write(Sidecar(rating: 3), for: other, reference: .init()), .keptExisting)
    }

    /// O preset guarda a lente com que foi feito: o XMP sai com a correção
    /// em "Auto", e o Lightroom usa a lente de cada foto.
    func testLensCorrectionFollowsEachPhoto() throws {
        let preset = DevelopSettings(values: [
            "Exposure2012": "+0.30", "LensProfileEnable": "1", "LensProfileSetup": "LensDefaults",
            "LensProfileName": "Adobe (SIGMA 35mm F1.4 DG HSM A012, Canon)", "LensProfileFilename": "SIGMA 35mm.lcp",
            "LensProfileDigest": "ABC", "LensProfileIsEmbedded": "False", "LensProfileDistortionScale": "100",
            "LensProfileVignettingScale": "80", "AutoLateralCA": "1"
        ])
        let plan = EditPlan(presetID: nil, settings: preset, source: .preset)
        let sidecar = SidecarComposer.compose(decision: nil, plan: plan, output: OutputSettings(), creatorTool: "Teste")
        XCTAssertEqual(sidecar.settings["LensProfileSetup"], "Auto")
        XCTAssertNil(sidecar.settings["LensProfileName"])
        XCTAssertNil(sidecar.settings["LensProfileFilename"])
        XCTAssertNil(sidecar.settings["LensProfileDigest"])
        XCTAssertEqual(sidecar.settings["LensProfileVignettingScale"], "80")
        XCTAssertEqual(sidecar.settings["AutoLateralCA"], "1")
        XCTAssertTrue(preset.hasLensSpecificProfile)
        XCTAssertFalse(sidecar.settings.hasLensSpecificProfile)

        // Sem correção de lente no preset: nada muda.
        let off = DevelopSettings(values: ["LensProfileEnable": "0", "Exposure2012": "+0.10"])
        XCTAssertEqual(off.removingLensSpecifics(), off)

        // XMP gravado por uma versão antiga, com a lente presa: é refeito.
        let folder = try Fixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let image = folder.appendingPathComponent("IMG_0001.CR3")
        try Data([1, 2, 3]).write(to: image)
        let old = Sidecar(settings: preset, creatorTool: "Teste")
        guard case let .written(record) = try SidecarWriter.write(old, for: image, reference: .init()) else { return XCTFail("deveria gravar") }
        guard case .written = try SidecarWriter.write(sidecar, for: image, reference: .init(written: record)) else { return XCTFail("deveria regravar") }
        let data = try Data(contentsOf: Sidecar.sidecarURL(for: image))
        let file = try Sidecar.parse(String(decoding: data, as: UTF8.self))
        XCTAssertEqual(file.settings["LensProfileSetup"], "Auto")
        XCTAssertNil(file.settings["LensProfileName"])
    }

    func testSidecarURL() {
        let url = URL(fileURLWithPath: "/tmp/IMG_1234.CR2")
        XCTAssertEqual(Sidecar.sidecarURL(for: url).lastPathComponent, "IMG_1234.xmp")
    }
}
