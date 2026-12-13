import Foundation
import XCTest
@testable import PhotoEditorCore

/// O Lightroom regrava o XMP quando você muda a nota de uma foto: o app ainda
/// pode atualizar os ajustes dela. Quando você mexe nos ajustes, a foto é sua.
final class LightroomSyncTests: XCTestCase {
    /// O que o app grava: preset + exposição + balanço de branco.
    private let appSettings = DevelopSettings(
        values: [
            "ProcessVersion": "11.0", "WhiteBalance": "Custom", "Temperature": "4650", "Tint": "+8",
            "Exposure2012": "+0.35", "Contrast2012": "+15", "Highlights2012": "-40", "Shadows2012": "+25",
            "Clarity2012": "+10", "Vibrance": "+12", "AlreadyApplied": "False", "PerspectiveUpright": "0"
        ],
        elements: [XMPNode("crs:ToneCurvePV2012", children: [XMPNode("rdf:Seq", children: [
            XMPNode("rdf:li", text: "0, 12"), XMPNode("rdf:li", text: "128, 128"), XMPNode("rdf:li", text: "255, 245")
        ])])]
    )

    /// O mesmo arquivo do jeito que o Lightroom regrava: sinais e casas
    /// diferentes, todos os ajustes com o valor padrão, metadados da câmera.
    private func lightroomXMP(rating: Int, changes: [String: String] = [:], extra: String = "", keywords: [String] = ["PhotoEditor: destaque"]) -> String {
        var values: [String: String] = [
            "Version": "17.0", "ProcessVersion": "11.0", "WhiteBalance": "Custom", "Temperature": "4650", "Tint": "+8",
            "Exposure2012": "+0.35", "Contrast2012": "+15", "Highlights2012": "-40", "Shadows2012": "+25",
            "Whites2012": "0", "Blacks2012": "0", "Texture": "0", "Clarity2012": "+10", "Dehaze": "0",
            "Vibrance": "+12", "Saturation": "0", "ParametricShadows": "0", "ParametricDarks": "0",
            "ParametricLights": "0", "ParametricHighlights": "0", "ParametricShadowSplit": "25",
            "ParametricMidtoneSplit": "50", "ParametricHighlightSplit": "75", "Sharpness": "40",
            "SharpenRadius": "+1.0", "SharpenDetail": "25", "SharpenEdgeMasking": "0", "LuminanceSmoothing": "0",
            "ColorNoiseReduction": "25", "ColorNoiseReductionDetail": "50", "ColorNoiseReductionSmoothness": "50",
            "HueAdjustmentRed": "0", "SaturationAdjustmentBlue": "0", "LuminanceAdjustmentOrange": "0",
            "SplitToningShadowHue": "0", "SplitToningShadowSaturation": "0", "ColorGradeBlending": "50",
            "LensProfileEnable": "0", "AutoLateralCA": "0", "PerspectiveUpright": "0", "PerspectiveScale": "100",
            "PerspectiveRotate": "0.0", "UprightVersion": "151388160", "GrainAmount": "0",
            "PostCropVignetteAmount": "0", "ConvertToGrayscale": "False", "ToneCurveName2012": "Custom",
            "CameraProfile": "Adobe Standard", "CameraProfileDigest": "ABC123", "HasSettings": "True",
            "HasCrop": "False", "AlreadyApplied": "False", "RawFileName": "IMG_0001.CR2"
        ]
        for (key, value) in changes { values[key] = value }
        let attributes = values.sorted { $0.key < $1.key }.map { "   crs:\($0.key)=\"\($0.value)\"" }.joined(separator: "\n")
        let bag = keywords.map { "<rdf:li>\($0)</rdf:li>" }.joined()
        return """
        <x:xmpmeta xmlns:x="adobe:ns:meta/" x:xmptk="Adobe XMP Core 7.0-c000 1.000000, 0000/00/00-00:00:00        ">
         <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
          <rdf:Description rdf:about=""
            xmlns:xmp="http://ns.adobe.com/xap/1.0/"
            xmlns:tiff="http://ns.adobe.com/tiff/1.0/"
            xmlns:aux="http://ns.adobe.com/exif/1.0/aux/"
            xmlns:dc="http://purl.org/dc/elements/1.1/"
            xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/"
           xmp:ModifyDate="2026-12-01T20:11:05"
           xmp:CreatorTool="Canon EOS 5D Mark III"
           xmp:Rating="\(rating)"
           xmp:MetadataDate="2026-12-01T20:11:05-03:00"
           tiff:Model="Canon EOS 5D Mark III"
           aux:SerialNumber="123456"
        \(attributes)>
           <dc:subject>
            <rdf:Bag>\(bag)</rdf:Bag>
           </dc:subject>
           <crs:ToneCurvePV2012>
            <rdf:Seq>
             <rdf:li>0, 12</rdf:li>
             <rdf:li>128, 128</rdf:li>
             <rdf:li>255, 245</rdf:li>
            </rdf:Seq>
           </crs:ToneCurvePV2012>
           <crs:ToneCurvePV2012Red>
            <rdf:Seq>
             <rdf:li>0, 0</rdf:li>
             <rdf:li>255, 255</rdf:li>
            </rdf:Seq>
           </crs:ToneCurvePV2012Red>
           <crs:Look>
            <rdf:Description crs:Name="Adobe Color" crs:Amount="1" crs:UUID="B952C231111CD8E0ECCF14B86BAA7077" crs:SupportsAmount="false"/>
           </crs:Look>
        \(extra)
          </rdf:Description>
         </rdf:RDF>
        </x:xmpmeta>
        """
    }

    private func setUpPhoto() throws -> (folder: URL, image: URL, record: WrittenSidecar) {
        let folder = try Fixtures.temporaryDirectory()
        let image = folder.appendingPathComponent("IMG_0001.CR2")
        try Data([1, 2, 3]).write(to: image)
        let sidecar = Sidecar(settings: appSettings, rating: 2, keywords: ["PhotoEditor: destaque"], creatorTool: "PhotoEditor")
        guard case let .written(record) = try SidecarWriter.write(sidecar, for: image, reference: .init()) else {
            throw XCTSkip("não gravou")
        }
        return (folder, image, record)
    }

    private func lightroomWrites(_ xml: String, for image: URL) throws {
        try xml.write(to: Sidecar.sidecarURL(for: image), atomically: true, encoding: .utf8)
    }

    func testRatingChangedInLightroomKeepsThePhotoUpdatable() throws {
        let (folder, image, record) = try setUpPhoto()
        defer { try? FileManager.default.removeItem(at: folder) }
        try lightroomWrites(lightroomXMP(rating: 1, keywords: ["PhotoEditor: destaque", "Batismo"]), for: image)

        let status = SidecarWriter.status(for: image, reference: .init(written: record))
        guard case let .appSettings(file, _) = status else { return XCTFail("deveria reconhecer os ajustes do app: \(status)") }
        XCTAssertEqual(file.rating, 1)

        // O app muda a edição (outra intensidade): grava, mantém a nota e a palavra-chave do Lightroom.
        var newer = appSettings
        newer.values["Contrast2012"] = "+8"
        let outcome = try SidecarWriter.write(Sidecar(settings: newer, rating: 2, keywords: ["PhotoEditor: destaque"]), for: image, reference: .init(written: record))
        guard case let .written(updated) = outcome else { return XCTFail("deveria atualizar") }
        let reread = try Sidecar.parse(String(contentsOf: Sidecar.sidecarURL(for: image), encoding: .utf8))
        XCTAssertEqual(reread.settings.double("Contrast2012"), 8)
        XCTAssertEqual(reread.rating, 1)
        XCTAssertTrue(reread.keywords.contains("Batismo"))
        XCTAssertEqual(updated.rating, 1)

        XCTAssertEqual(updated.keywords, ["PhotoEditor: destaque"], "a base guarda só as palavras-chave do app")

        // Você mudou a decisão no app depois: vale a do app.
        let again = try SidecarWriter.write(Sidecar(settings: newer, rating: 3, keywords: ["PhotoEditor: destaque"]), for: image, reference: .init(written: updated))
        guard case .written = again else { return XCTFail("deveria gravar") }
        let last = try Sidecar.parse(String(contentsOf: Sidecar.sidecarURL(for: image), encoding: .utf8))
        XCTAssertEqual(last.rating, 3)
        XCTAssertTrue(last.keywords.contains("Batismo"), "a palavra-chave que você pôs no Lightroom continua")
    }

    func testDecisionMadeInTheAppWins() throws {
        let (folder, image, record) = try setUpPhoto()
        defer { try? FileManager.default.removeItem(at: folder) }
        // No Lightroom: 1 estrela (rejeitada). No app, antes de conferir: "manter".
        try lightroomWrites(lightroomXMP(rating: 1, keywords: ["PhotoEditor: destaque", "Batismo"]), for: image)
        let kept = Sidecar(settings: appSettings, rating: 2, keywords: ["PhotoEditor: destaque"])
        let merged = try SidecarWriter.write(kept, for: image, reference: .init(written: record))
        guard case .current = merged else { return XCTFail("sem decisão no app, fica a nota do Lightroom: \(merged)") }
        XCTAssertEqual(try Sidecar.parse(String(contentsOf: Sidecar.sidecarURL(for: image), encoding: .utf8)).rating, 1)

        guard case .written = try SidecarWriter.write(kept, for: image, reference: .init(written: record), decidedHere: true) else {
            return XCTFail("a decisão feita agora no app deveria ir para o arquivo")
        }
        let file = try Sidecar.parse(String(contentsOf: Sidecar.sidecarURL(for: image), encoding: .utf8))
        XCTAssertEqual(file.rating, 2)
        XCTAssertTrue(file.keywords.contains("Batismo"))
    }

    func testLightroomKeywordsSurviveLaterUpdates() throws {
        let (folder, image, record) = try setUpPhoto()
        defer { try? FileManager.default.removeItem(at: folder) }
        let sidecar = Sidecar(settings: appSettings, rating: 2, keywords: ["PhotoEditor: destaque"], creatorTool: "PhotoEditor")
        try lightroomWrites(lightroomXMP(rating: 2, keywords: ["PhotoEditor: destaque", "Família"]), for: image)
        guard case let .current(adopted) = try SidecarWriter.write(sidecar, for: image, reference: .init(written: record)) else {
            return XCTFail("nada mudou: não deveria regravar")
        }
        XCTAssertEqual(adopted.keywords, ["PhotoEditor: destaque"])
        XCTAssertEqual(SidecarWriter.status(for: image, reference: .init(written: adopted)), .unchanged)

        var reference = adopted
        for contrast in ["+8", "+5"] {
            var newer = appSettings
            newer.values["Contrast2012"] = contrast
            guard case let .written(updated) = try SidecarWriter.write(Sidecar(settings: newer, rating: 2, keywords: ["PhotoEditor: destaque"]), for: image, reference: .init(written: reference)) else {
                return XCTFail("deveria atualizar")
            }
            let file = try Sidecar.parse(String(contentsOf: Sidecar.sidecarURL(for: image), encoding: .utf8))
            XCTAssertTrue(file.keywords.contains("Família"))
            XCTAssertEqual(file.settings.values["Contrast2012"], contrast)
            reference = updated
        }
    }

    func testSameContentIsNotRewritten() throws {
        let (folder, image, record) = try setUpPhoto()
        defer { try? FileManager.default.removeItem(at: folder) }
        let sidecar = Sidecar(settings: appSettings, rating: 2, keywords: ["PhotoEditor: destaque"], creatorTool: "PhotoEditor")
        XCTAssertEqual(try SidecarWriter.write(sidecar, for: image, reference: .init(written: record)), .current(record))
        // O Lightroom regravou com a mesma nota: o app não regrava o arquivo dele.
        try lightroomWrites(lightroomXMP(rating: 2), for: image)
        let before = try Data(contentsOf: Sidecar.sidecarURL(for: image))
        let outcome = try SidecarWriter.write(sidecar, for: image, reference: .init(written: record))
        guard case let .current(adopted) = outcome else { return XCTFail("não deveria regravar: \(outcome)") }
        XCTAssertEqual(try Data(contentsOf: Sidecar.sidecarURL(for: image)), before)
        XCTAssertEqual(SidecarWriter.status(for: image, reference: .init(written: adopted)), .unchanged)
    }

    func testEditsInLightroomAreProtected() throws {
        let edits: [(String, [String: String], String)] = [
            ("exposição", ["Exposure2012": "+0.85"], ""),
            ("balanço de branco", ["WhiteBalance": "Auto"], ""),
            ("sombras que o app não mexeu", ["Whites2012": "+20"], ""),
            ("P&B", ["ConvertToGrayscale": "True"], ""),
            ("recorte", ["HasCrop": "True", "CropTop": "0.1", "CropBottom": "0.9"], ""),
            ("Denoise", ["EnhanceDenoiseLumaAmount": "50"], ""),
            ("cor", ["SaturationAdjustmentOrange": "-15"], ""),
            ("máscara", [:], "<crs:MaskGroupBasedCorrections><rdf:Seq><rdf:li><rdf:Description crs:What=\"Correction\"/></rdf:li></rdf:Seq></crs:MaskGroupBasedCorrections>"),
            ("perfil criativo", [:], "")
        ]
        for (name, changes, extra) in edits {
            let (folder, image, record) = try setUpPhoto()
            defer { try? FileManager.default.removeItem(at: folder) }
            var xml = lightroomXMP(rating: 2, changes: changes, extra: extra)
            if name == "perfil criativo" { xml = xml.replacingOccurrences(of: "crs:Name=\"Adobe Color\"", with: "crs:Name=\"Modern 04\"") }
            try lightroomWrites(xml, for: image)
            XCTAssertFalse(SidecarWriter.status(for: image, reference: .init(written: record)).isAppOwned, name)
            XCTAssertEqual(try SidecarWriter.write(Sidecar(settings: appSettings, rating: 2), for: image, reference: .init(written: record)), .keptExisting, name)
        }
    }

    func testFilesFromOlderVersionsAreRecognizedByTheirSettings() throws {
        let folder = try Fixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let image = folder.appendingPathComponent("IMG_0001.CR2")
        try Data([1, 2, 3]).write(to: image)
        // A 0.7 guardava só o hash; o Lightroom mudou a nota depois.
        try lightroomWrites(lightroomXMP(rating: 1), for: image)
        let reference = SidecarWriter.Reference(legacyHash: "0000000000000000", legacySettings: appSettings)
        guard case let .appSettings(file, hash) = SidecarWriter.status(for: image, reference: reference) else { return XCTFail("deveria reconhecer") }
        let adopted = try XCTUnwrap(reference.adopting(file, hash: hash))
        XCTAssertEqual(adopted.rating, 1)
        XCTAssertEqual(SidecarWriter.status(for: image, reference: .init(written: adopted)), .unchanged)
        // Plano diferente do que está no arquivo: protegido.
        var other = appSettings
        other.values["Exposure2012"] = "+1.20"
        XCTAssertFalse(SidecarWriter.status(for: image, reference: .init(legacyHash: "0", legacySettings: other)).isAppOwned)
    }

    func testStarsTellKeepOrReject() {
        var stars = OutputSettings()
        stars.rejectMarking = .oneStar
        func file(_ rating: Int?, _ label: String? = nil) -> Sidecar { Sidecar(rating: rating, label: label) }
        XCTAssertEqual(SidecarComposer.verdictChange(from: (2, nil), to: file(1), output: stars), .reject)
        XCTAssertEqual(SidecarComposer.verdictChange(from: (1, nil), to: file(3), output: stars), .keep)
        XCTAssertNil(SidecarComposer.verdictChange(from: (2, nil), to: file(0), output: stars))
        XCTAssertNil(SidecarComposer.verdictChange(from: (2, nil), to: file(2), output: stars))
        XCTAssertEqual(SidecarComposer.verdictChange(from: (2, nil), to: file(-1), output: stars), .reject)
        // Tirou a estrela da rejeitada: passa a ser mantida.
        XCTAssertEqual(SidecarComposer.verdictChange(from: (1, nil), to: file(0), output: stars), .keep)
        var flag = OutputSettings()
        flag.rejectMarking = .rejectRating
        XCTAssertEqual(SidecarComposer.verdictChange(from: (-1, nil), to: file(0), output: flag), .keep)
        XCTAssertEqual(SidecarComposer.verdictChange(from: (0, nil), to: file(1), output: flag), .keep)
        var red = OutputSettings()
        red.rejectMarking = .redLabel
        XCTAssertEqual(SidecarComposer.verdictChange(from: (0, nil), to: file(0, "Red"), output: red), .reject)
        XCTAssertEqual(SidecarComposer.verdictChange(from: (0, "Red"), to: file(0, nil), output: red), .keep)
    }

    func testDefaultStarsAndMigration() throws {
        let decision = CullDecision(verdict: .reject, rejectReasons: [.blurry])
        XCTAssertEqual(SidecarComposer.compose(decision: decision, plan: nil, output: OutputSettings(), creatorTool: "t").rating, -1)
        XCTAssertEqual(SidecarComposer.compose(decision: CullDecision(verdict: .keep), plan: nil, output: OutputSettings(), creatorTool: "t").rating, 2)
        XCTAssertEqual(SidecarComposer.compose(decision: CullDecision(verdict: .keep, isHighlight: true), plan: nil, output: OutputSettings(), creatorTool: "t").rating, 3)

        // Perfil antigo com as notas de fábrica antigas: passa para as estrelas.
        let old = try JSONDecoder().decode(OutputSettings.self, from: Data(#"{"rejectMarking":"rejectRating","writeKeywords":true,"keptRating":0,"highlightRating":0,"highlightFraction":0.1}"#.utf8))
        XCTAssertEqual(old.rejectMarking, .rejectRating)
        XCTAssertEqual(old.keptRating, 2)
        XCTAssertEqual(old.highlightRating, 3)
        // Perfil salvo pela 0.8.0 (1 estrela nas rejeitadas): volta para a marca de rejeitada.
        let v080 = try JSONDecoder().decode(OutputSettings.self, from: Data(#"{"rejectMarking":"oneStar","keptRating":2,"highlightRating":3,"ratingsVersion":2}"#.utf8))
        XCTAssertEqual(v080.rejectMarking, .rejectRating)
        XCTAssertEqual(v080.keptRating, 2)
        // Mantidas com 2 estrelas: filtrar por 2 ou mais esconde as rejeitadas.
        XCTAssertEqual(SidecarComposer.compose(decision: CullDecision(verdict: .keep), plan: nil, output: v080, creatorTool: "t").rating, 2)
        // Escolha sua (antiga) continua.
        let custom = try JSONDecoder().decode(OutputSettings.self, from: Data(#"{"rejectMarking":"redLabel","keptRating":0,"highlightRating":0}"#.utf8))
        XCTAssertEqual(custom.rejectMarking, .redLabel)
        // Escolha feita depois das estrelas (mesmo igual à antiga) continua.
        var chosen = OutputSettings()
        chosen.rejectMarking = .rejectRating
        chosen.keptRating = 0
        chosen.highlightRating = 0
        let roundTrip = try JSONDecoder().decode(OutputSettings.self, from: JSONEncoder().encode(chosen))
        XCTAssertEqual(roundTrip, chosen)
    }

    func testFingerprintIgnoresFormatting() {
        let a = DevelopSettings(values: ["Exposure2012": "+0.35", "Tint": "+8", "ProcessVersion": "11.0", "HasSettings": "True"])
        let b = DevelopSettings(values: ["Exposure2012": "0.350000", "Tint": "8", "ProcessVersion": "11", "Version": "17.0", "Sharpness": "40"])
        XCTAssertTrue(DevelopComparison.matches(b, fingerprint: DevelopComparison.fingerprint(a)))
        let c = DevelopSettings(values: ["Exposure2012": "+0.40", "Tint": "8", "ProcessVersion": "11"])
        XCTAssertEqual(DevelopComparison.differences(c, fingerprint: DevelopComparison.fingerprint(a)), ["Exposure2012"])
    }
}
