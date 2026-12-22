import Foundation
import XCTest
import PhotoEditorTestSupport
@testable import PhotoEditorCore

/// O Lightroom regrava o XMP quando você muda a nota de uma foto: o app ainda
/// pode atualizar os ajustes dela. Quando você mexe nos ajustes, a foto é sua.
///
/// Os arquivos do Lightroom daqui têm o formato de um arquivo de verdade
/// (ver `LightroomFile`).
final class LightroomSyncTests: XCTestCase {
    private func curve(_ name: String, _ points: [String]) -> XMPNode {
        XMPNode("crs:" + name, children: [XMPNode("rdf:Seq", children: points.map { XMPNode("rdf:li", text: $0) })])
    }

    /// O que o app grava: preset + exposição + balanço de branco.
    private var appSettings: DevelopSettings {
        DevelopSettings(
            values: [
                "ProcessVersion": "15.4", "WhiteBalance": "Custom", "Temperature": "4650", "Tint": "+8",
                "Exposure2012": "+0.35", "Contrast2012": "+15", "Highlights2012": "-40", "Shadows2012": "+25",
                "Clarity2012": "+10", "Vibrance": "+12", "Sharpness": "60", "SharpenEdgeMasking": "70",
                "GrainAmount": "0", "GrainSize": "30", "LensProfileEnable": "1", "LensProfileSetup": "Auto",
                "LensProfileVignettingScale": "80", "AlreadyApplied": "False", "PerspectiveUpright": "0"
            ],
            elements: [curve("ToneCurvePV2012", ["0, 12", "128, 128", "255, 245"])]
        )
    }

    private struct Photo {
        var folder: URL
        var image: URL
        var record: WrittenSidecar
        var reference: SidecarWriter.Reference { .init(written: record) }
        var url: URL { Sidecar.sidecarURL(for: image) }
        func text() throws -> String { try String(contentsOf: url, encoding: .utf8) }
        func file() throws -> Sidecar { try Sidecar.parse(text()) }
        func lightroomWrites(_ file: LightroomFile) throws { try file.xml().write(to: url, atomically: true, encoding: .utf8) }
    }

    private func sidecar(_ settings: DevelopSettings? = nil, rating: Int? = 1, keywords: [String] = []) -> Sidecar {
        Sidecar(settings: settings ?? appSettings, rating: rating, keywords: keywords, creatorTool: "PhotoEditor")
    }

    private func setUpPhoto(_ sidecar: Sidecar? = nil) throws -> Photo {
        let folder = try Fixtures.temporaryDirectory()
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let image = folder.appendingPathComponent("IMG_0001.CR3")
        try Data([1, 2, 3]).write(to: image)
        guard case let .written(record) = try SidecarWriter.write(sidecar ?? self.sidecar(), for: image, reference: .init()) else {
            throw XCTSkip("não gravou")
        }
        return Photo(folder: folder, image: image, record: record)
    }

    // MARK: - O que não é edição

    func testRatingChangedInLightroomKeepsThePhotoAutomatic() throws {
        var photo = try setUpPhoto()
        var file = LightroomFile(appSettings, rating: 3)
        file.keywords = ["Batismo"]
        try photo.lightroomWrites(file)

        let status = SidecarWriter.status(for: photo.image, reference: photo.reference)
        guard case let .appSettings(read, _) = status else { return XCTFail("deveria reconhecer os ajustes do app: \(status)") }
        XCTAssertEqual(read.rating, 3)
        XCTAssertFalse(status.isExample, "a foto que você só classificou não é exemplo")

        // O app muda a edição duas vezes: a nota e a palavra-chave do Lightroom ficam.
        for contrast in ["+8", "+5"] {
            var newer = appSettings
            newer.values["Contrast2012"] = contrast
            guard case let .written(updated) = try SidecarWriter.write(sidecar(newer), for: photo.image, reference: photo.reference) else {
                return XCTFail("deveria atualizar")
            }
            photo.record = updated
            let now = try photo.file()
            XCTAssertEqual(now.settings.values["Contrast2012"], contrast)
            XCTAssertEqual(now.rating, 3, "a nota que você deu no Lightroom continua")
            XCTAssertEqual(now.keywords, ["Batismo"])
            XCTAssertEqual(SidecarWriter.status(for: photo.image, reference: photo.reference), .unchanged)
        }

        // Você muda de ideia no app: vale a decisão nova.
        guard case let .written(rejected) = try SidecarWriter.write(sidecar(rating: -1), for: photo.image, reference: photo.reference, decision: .here(.reject)) else {
            return XCTFail("deveria gravar")
        }
        XCTAssertEqual(try photo.file().rating, -1)
        XCTAssertEqual(rejected.rating, -1)
    }

    func testUntouchedFileOfEveryKindIsAutomatic() throws {
        // Só a seleção, sem pré-edição: o Lightroom acrescenta tudo no neutro.
        let cullOnly = try setUpPhoto(Sidecar(rating: 1, creatorTool: "t"))
        try cullOnly.lightroomWrites(LightroomFile(.empty, rating: 2))
        XCTAssertTrue(SidecarWriter.status(for: cullOnly.image, reference: cullOnly.reference).isAppOwned)

        // P&B: o Lightroom pode pôr o perfil Adobe Monochrome.
        let mono = DevelopSettings(values: ["ConvertToGrayscale": "True", "Exposure2012": "+0.20", "GrayMixerRed": "+12"])
        let gray = try setUpPhoto(sidecar(mono))
        var file = LightroomFile(mono, rating: 0)
        file.settings.elements.append(XMPNode("crs:Look", children: [XMPNode("rdf:Description", attributes: [XMPAttribute("crs:Name", "Adobe Monochrome"), XMPAttribute("crs:Amount", "1")])]))
        try gray.lightroomWrites(file)
        XCTAssertTrue(SidecarWriter.status(for: gray.image, reference: gray.reference).isAppOwned)

        // JPEG: a nitidez e o ruído de fábrica são zero.
        let jpeg = try setUpPhoto(Sidecar(settings: DevelopSettings(values: ["Exposure2012": "+0.20"]), rating: 1, creatorTool: "t"))
        try jpeg.lightroomWrites(LightroomFile(DevelopSettings(values: ["Exposure2012": "+0.20", "Sharpness": "0", "ColorNoiseReduction": "0"])))
        XCTAssertTrue(SidecarWriter.status(for: jpeg.image, reference: jpeg.reference).isAppOwned)
    }

    func testValuesThatChangeNothingAreNotEdits() throws {
        let photo = try setUpPhoto()
        let idle: [(String, [String: String])] = [
            ("tamanho do grão sem grão", ["GrainSize": "25"]),
            ("matiz sem saturação", ["SplitToningShadowHue": "210"]),
            ("mistura de P&B numa foto colorida", ["GrayMixerRed": "-20"]),
            ("mistura da gradação sem gradação", ["ColorGradeBlending": "100"]),
            ("forma da vinheta sem vinheta", ["PostCropVignetteMidpoint": "10"]),
            ("versão do processo", ["ProcessVersion": "15.5"]),
            ("medidas do recorte sem recorte", ["CropTop": "0.1", "HasCrop": "False"])
        ]
        for (name, changes) in idle {
            var settings = appSettings
            for (key, value) in changes { settings.values[key] = value }
            try photo.lightroomWrites(LightroomFile(settings, rating: 2))
            let status = SidecarWriter.status(for: photo.image, reference: photo.reference)
            XCTAssertTrue(status.isAppOwned, "\(name): \(status)")
        }
    }

    func testSameContentIsNotRewritten() throws {
        let photo = try setUpPhoto()
        XCTAssertEqual(try SidecarWriter.write(sidecar(), for: photo.image, reference: photo.reference), .current(photo.record))
        // O Lightroom regravou com a mesma nota: o app não regrava o arquivo dele.
        try photo.lightroomWrites(LightroomFile(appSettings, rating: 1))
        let before = try photo.text()
        let outcome = try SidecarWriter.write(sidecar(), for: photo.image, reference: photo.reference)
        guard case let .current(adopted) = outcome else { return XCTFail("não deveria regravar: \(outcome)") }
        XCTAssertEqual(try photo.text(), before)
        XCTAssertEqual(SidecarWriter.status(for: photo.image, reference: .init(written: adopted)), .unchanged)
    }

    // MARK: - O que é edição

    func testEditsInLightroomAreProtected() throws {
        let mask = "<crs:MaskGroupBasedCorrections><rdf:Seq><rdf:li><rdf:Description crs:What=\"Correction\"/></rdf:li></rdf:Seq></crs:MaskGroupBasedCorrections>"
        let denoise = "<crs:FilterList rdf:parseType=\"Resource\"><crs:Filters><rdf:Seq><rdf:li><rdf:Description crs:Name=\"Enhance\"/></rdf:li></rdf:Seq></crs:Filters></crs:FilterList>"
        let edits: [(String, [String: String], String)] = [
            ("exposição", ["Exposure2012": "+0.85"], ""),
            ("balanço de branco", ["WhiteBalance": "Auto", "Temperature": "4100"], ""),
            ("temperatura", ["Temperature": "4900"], ""),
            ("brancos que o app não mexeu", ["Whites2012": "+20"], ""),
            ("P&B", ["ConvertToGrayscale": "True"], ""),
            ("recorte", ["HasCrop": "True", "CropTop": "0.1", "CropBottom": "0.9"], ""),
            ("Denoise antigo", ["EnhanceDenoiseLumaAmount": "50"], ""),
            ("Denoise", [:], denoise),
            ("cor", ["SaturationAdjustmentOrange": "-15"], ""),
            ("máscara", [:], mask),
            ("brilho difuso (Glow)", ["Glow": "40"], ""),
            ("HDR", ["HDREditMode": "1"], ""),
            ("máscara da nitidez", ["SharpenEdgeMasking": "20"], ""),
            ("raio da nitidez", ["SharpenRadius": "+2.0"], ""),
            ("detalhe do ruído", ["LuminanceSmoothing": "30", "LuminanceNoiseReductionDetail": "80"], ""),
            ("matiz da gradação", ["ColorGradeMidtoneHue": "40", "ColorGradeMidtoneSat": "20"], ""),
            ("perfil da câmera", ["CameraProfile": "Camera Neutral"], ""),
            ("saturação da curva", ["CurveRefineSaturation": "40"], ""),
            ("força da correção de vinheta da lente", ["LensProfileVignettingScale": "30"], ""),
            ("nivelamento", ["PerspectiveRotate": "-1.5"], ""),
            ("grão", ["GrainAmount": "25"], "")
        ]
        for (name, changes, extra) in edits {
            let photo = try setUpPhoto()
            var settings = appSettings
            for (key, value) in changes { settings.values[key] = value }
            var file = LightroomFile(settings, rating: 1)
            file.extraElements = extra
            try photo.lightroomWrites(file)
            let before = try photo.text()
            let status = SidecarWriter.status(for: photo.image, reference: photo.reference)
            XCTAssertFalse(status.isAppOwned, name)
            XCTAssertTrue(status.isExample, "\(name): serve de exemplo")
            XCTAssertEqual(try SidecarWriter.write(sidecar(.empty, rating: -1), for: photo.image, reference: photo.reference), .keptExisting, name)
            XCTAssertEqual(try photo.text(), before, name)
        }
    }

    func testCurveLookAndPointColorEditsAreProtected() throws {
        let photo = try setUpPhoto()
        func check(_ name: String, _ change: (inout LightroomFile) -> Void) throws {
            var file = LightroomFile(appSettings, rating: 1)
            change(&file)
            try photo.lightroomWrites(file)
            XCTAssertFalse(SidecarWriter.status(for: photo.image, reference: photo.reference).isAppOwned, name)
        }
        try check("curva") { $0.settings.elements = [curve("ToneCurvePV2012", ["0, 0", "128, 140", "255, 255"])] }
        try check("curva do vermelho") { $0.settings.elements.append(curve("ToneCurvePV2012Red", ["0, 0", "128, 120", "255, 255"])) }
        try check("perfil criativo") {
            $0.settings.elements.append(XMPNode("crs:Look", children: [XMPNode("rdf:Description", attributes: [XMPAttribute("crs:Name", "Modern 04"), XMPAttribute("crs:Amount", "1")])]))
        }
        // Uma cor escolhida na Cor do Ponto (o bloco vazio não conta).
        let xml = LightroomFile(appSettings, rating: 1).xml().replacingOccurrences(of: "<rdf:li>-1.000000, -1.000000", with: "<rdf:li>35.000000, 0.400000")
        try xml.write(to: photo.url, atomically: true, encoding: .utf8)
        XCTAssertTrue(DevelopComparison.differences(try photo.file().settings, fingerprint: photo.record.develop).contains("@PointColors"))
        XCTAssertFalse(SidecarWriter.status(for: photo.image, reference: photo.reference).isAppOwned)
    }

    /// Um recurso que o Lightroom lançar depois: a foto fica protegida, mas
    /// não vira exemplo (o resto da edição é a do próprio app).
    func testUnknownFeatureProtectsWithoutTeaching() throws {
        let photo = try setUpPhoto()
        var settings = appSettings
        settings.values["SkyMagicAmount"] = "+35"
        try photo.lightroomWrites(LightroomFile(settings, rating: 1))
        let status = SidecarWriter.status(for: photo.image, reference: photo.reference)
        XCTAssertFalse(status.isAppOwned)
        XCTAssertFalse(status.isExample)
        // O mesmo recurso, sem uso: não é nada.
        settings.values["SkyMagicAmount"] = "0"
        try photo.lightroomWrites(LightroomFile(settings, rating: 1))
        XCTAssertTrue(SidecarWriter.status(for: photo.image, reference: photo.reference).isAppOwned)
    }

    // MARK: - Registros das versões antigas

    func testRecordsFromOlderVersionsStillWork() throws {
        var photo = try setUpPhoto()
        // Até a 0.10: sem a versão do resumo, sem as forças da correção de
        // lente e com as listas só na quantidade.
        photo.record.develop.removeValue(forKey: "#")
        photo.record.develop.removeValue(forKey: "LensProfileVignettingScale")
        photo.record.develop["@PointColors"] = "n=1"
        photo.record.appMarks = nil
        try photo.lightroomWrites(LightroomFile(appSettings, rating: 3))
        XCTAssertTrue(SidecarWriter.status(for: photo.image, reference: photo.reference).isAppOwned)
        var edited = appSettings
        edited.values["Exposure2012"] = "+1.00"
        try photo.lightroomWrites(LightroomFile(edited, rating: 3))
        XCTAssertFalse(SidecarWriter.status(for: photo.image, reference: photo.reference).isAppOwned)
    }

    func testFilesFromOlderVersionsAreRecognizedByTheirSettings() throws {
        let photo = try setUpPhoto()
        // A 0.7 guardava só o hash; o Lightroom mudou a nota depois.
        try photo.lightroomWrites(LightroomFile(appSettings, rating: 1))
        let reference = SidecarWriter.Reference(legacyHash: "0000000000000000", legacySettings: appSettings)
        guard case let .appSettings(file, hash) = SidecarWriter.status(for: photo.image, reference: reference) else { return XCTFail("deveria reconhecer") }
        let adopted = try XCTUnwrap(reference.adopting(file, hash: hash))
        XCTAssertEqual(adopted.rating, 1)
        XCTAssertEqual(SidecarWriter.status(for: photo.image, reference: .init(written: adopted)), .unchanged)
        // Plano diferente do que está no arquivo: protegido.
        var other = appSettings
        other.values["Exposure2012"] = "+1.20"
        XCTAssertFalse(SidecarWriter.status(for: photo.image, reference: .init(legacyHash: "0", legacySettings: other)).isAppOwned)
    }

    // MARK: - Regravar sem apagar nada

    private func richFile(_ settings: DevelopSettings, rating: Int = 1) -> LightroomFile {
        var file = LightroomFile(settings, rating: rating)
        file.keywords = ["Batismo", "Família & amigos"]
        file.extraAttributes = [("photoshop:City", "Fortaleza"), ("exif:GPSLatitude", "3,43.0S"), ("exif:GPSLongitude", "38,31.0W")]
        file.extraElements = """
           <dc:title><rdf:Alt><rdf:li xml:lang="x-default">Batismo de outubro</rdf:li></rdf:Alt></dc:title>
           <dc:rights><rdf:Alt><rdf:li xml:lang="x-default">© 2026 Autor</rdf:li></rdf:Alt></dc:rights>
           <dc:description><rdf:Alt><rdf:li xml:lang="x-default"> Legenda com espaço no começo &lt;e&gt; sinais </rdf:li></rdf:Alt></dc:description>
        """
        return file
    }

    /// Tudo o que o arquivo tem, menos os ajustes `crs:` pedidos e a data.
    private func everythingElse(_ xml: String, except keys: Set<String> = []) throws -> [String] {
        let root = try XMPParser.parse(xml, keepingWhitespace: true)
        let description = try XCTUnwrap(root.firstDescendant(named: "rdf:Description"))
        let attributes = description.attributes
            .filter { $0.name != "xmp:MetadataDate" && !keys.contains($0.name) }.map { "\($0.name)=\($0.value)" }
        let children = description.children.filter { !keys.contains($0.name) }.map { $0.xmlString() }
        return (attributes + children).sorted()
    }

    func testRewritingChangesOnlyWhatIsFromTheApp() throws {
        let photo = try setUpPhoto()
        try photo.lightroomWrites(richFile(appSettings))
        let before = try photo.text()

        var newer = appSettings
        newer.values["Exposure2012"] = "+0.50"
        newer.elements = [curve("ToneCurvePV2012", ["0, 0", "100, 90", "255, 250"])]
        guard case .written = try SidecarWriter.write(sidecar(newer), for: photo.image, reference: photo.reference) else { return XCTFail("deveria gravar") }
        let after = try photo.text()

        let mine: Set<String> = ["crs:Exposure2012", "crs:ToneCurvePV2012", "crs:ToneCurveName2012"]
        XCTAssertEqual(try everythingElse(before, except: mine), try everythingElse(after, except: mine))
        for piece in ["Batismo de outubro", "© 2026 Autor", " Legenda com espaço no começo &lt;e&gt; sinais ", "photoshop:City=\"Fortaleza\"",
                      "exif:GPSLatitude=\"3,43.0S\"", "tiff:Orientation=\"6\"", "xmp.did:00000000-1111-2222-3333-444444444444", "stEvt:action=\"saved\""] {
            XCTAssertTrue(after.contains(piece), "sumiu: \(piece)")
        }
        let file = try photo.file()
        XCTAssertEqual(file.settings.values["Exposure2012"], "+0.50")
        XCTAssertEqual(file.settings.element("ToneCurvePV2012"), newer.elements[0])
        // A lente que o Lightroom escolheu para esta foto continua.
        XCTAssertEqual(file.settings.values["LensProfileName"], "Adobe (Canon EF 135mm f/2L USM)")
        XCTAssertEqual(file.keywords, ["Batismo", "Família & amigos"])
    }

    func testSettingsTheAppNoLongerWantsLeaveTheFile() throws {
        var old = appSettings
        old.values["Dehaze"] = "+20"
        old.values["Table_ABC"] = "pixels"
        old.elements.append(XMPNode("crs:Look", children: [XMPNode("rdf:Description", attributes: [XMPAttribute("crs:Name", "Modern 04"), XMPAttribute("crs:Amount", "1")])]))
        var photo = try setUpPhoto(sidecar(old))
        photo.record.develop["Table_ABC"] = "pixels" // como a 0.8 guardava
        guard case .written = try SidecarWriter.write(sidecar(), for: photo.image, reference: photo.reference) else { return XCTFail("deveria gravar") }
        let file = try photo.file()
        XCTAssertNil(file.settings.values["Dehaze"])
        XCTAssertNil(file.settings.values["Table_ABC"])
        XCTAssertNil(file.settings.element("Look"))
        XCTAssertEqual(file.settings.values["Contrast2012"], "+15")
    }

    /// XMP gravado por uma versão antiga, com a lente presa ao preset: ao ser
    /// refeito, passa para a lente de cada foto.
    func testOldLensIsReplacedByEachPhotosLens() throws {
        var old = appSettings
        old.values["LensProfileSetup"] = "Custom"
        old.values["LensProfileName"] = "Adobe (SIGMA 35mm F1.4 DG HSM A012, Canon)"
        old.values["LensProfileDigest"] = "ABC"
        var photo = try setUpPhoto(sidecar(old))
        photo.record.develop.removeValue(forKey: "LensProfileSetup") // até a 0.10.0 não ficava no registro
        photo.record.develop.removeValue(forKey: "#")
        guard case .written = try SidecarWriter.write(sidecar(appSettings.readyForSidecar()), for: photo.image, reference: photo.reference) else { return XCTFail("deveria gravar") }
        let file = try photo.file()
        XCTAssertEqual(file.settings.values["LensProfileSetup"], "Auto")
        XCTAssertNil(file.settings.values["LensProfileName"])
        XCTAssertNil(file.settings.values["LensProfileDigest"])
    }

    func testOtherFileShapesAreCompletedInPlace() throws {
        // Nota em forma de elemento, duas descrições e outro app como autor.
        let xml = """
        <?xpacket begin="" id="W5M0MpCehiHzreSzNTczkc9d"?>
        <x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
        <rdf:Description rdf:about="" xmlns:xmp="http://ns.adobe.com/xap/1.0/"><xmp:Rating>4</xmp:Rating></rdf:Description>
        <rdf:Description rdf:about="" xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/" crs:Exposure2012="+0.20"/>
        </rdf:RDF></x:xmpmeta>
        """
        var document = try XCTUnwrap(SidecarDocument(xml))
        document.set("xmp:Rating", "4")
        XCTAssertFalse(document.isChanged)
        document.set("xmp:Rating", "2")
        document.set("crs:Exposure2012", "+0.40")
        document.set("crs:Contrast2012", "+5")
        document.set("xmpDM:pick", "0")
        document.updateKeywords(adding: ["Um"], removing: [])
        let file = try Sidecar.parse(document.xmlString())
        XCTAssertEqual(file.rating, 2)
        XCTAssertEqual(file.pick, 0)
        XCTAssertEqual(file.keywords, ["Um"])
        XCTAssertEqual(file.settings.values, ["Exposure2012": "+0.40", "Contrast2012": "+5"])
        XCTAssertTrue(document.xmlString().contains("xmlns:xmpDM=\"http://ns.adobe.com/xmp/1.0/DynamicMedia/\""))
        XCTAssertNil(SidecarDocument("<x:xmpmeta/>"))
    }

    // MARK: - Decisões numa foto que é sua

    func testDecisionReachesAnEditedPhotoWithoutTouchingTheEdit() throws {
        var photo = try setUpPhoto()
        var edited = appSettings
        edited.values["Exposure2012"] = "+1.10"
        var file = richFile(edited)
        file.pick = 1
        try photo.lightroomWrites(file)
        let before = try photo.text()

        // O app sozinho não mexe.
        XCTAssertEqual(try SidecarWriter.write(sidecar(rating: -1), for: photo.image, reference: photo.reference), .keptExisting)
        // Você rejeitou no app: só a nota (e a bandeira que contradiz) muda.
        guard case let .marked(record) = try SidecarWriter.write(sidecar(rating: -1), for: photo.image, reference: photo.reference, decision: .here(.reject)) else {
            return XCTFail("a decisão deveria ir para o arquivo")
        }
        let marks: Set<String> = ["xmp:Rating", "xmpDM:pick"]
        XCTAssertEqual(try everythingElse(before, except: marks), try everythingElse(try photo.text(), except: marks))
        XCTAssertEqual(try photo.file().rating, -1)
        XCTAssertEqual(try photo.file().pick, 0)
        photo.record = record
        XCTAssertFalse(SidecarWriter.status(for: photo.image, reference: photo.reference).isAppOwned, "a edição continua sendo sua")

        // Um XMP que já existia antes do app: a mesma coisa.
        let foreign = photo.folder.appendingPathComponent("IMG_0002.CR3")
        try richFile(edited).xml().write(to: Sidecar.sidecarURL(for: foreign), atomically: true, encoding: .utf8)
        guard case let .marked(other) = try SidecarWriter.write(sidecar(rating: -1), for: foreign, reference: .init(), decision: .here(.reject)) else { return XCTFail("deveria marcar") }
        let status = SidecarWriter.status(for: foreign, reference: .init(written: other))
        XCTAssertFalse(status.isAppOwned)
        XCTAssertEqual(try Sidecar.parse(String(contentsOf: Sidecar.sidecarURL(for: foreign), encoding: .utf8)).settings.values["Exposure2012"], "+1.10")
    }

    func testReplacingYourEditsKeepsBackupAndPhotoSpecificWork() throws {
        let photo = try setUpPhoto()
        var edited = appSettings
        edited.values["Exposure2012"] = "+1.10"
        edited.values["Dehaze"] = "+30"
        edited.values["HasCrop"] = "True"
        edited.values["CropTop"] = "0.1"
        var file = richFile(edited)
        file.extraElements += "<crs:MaskGroupBasedCorrections><rdf:Seq><rdf:li><rdf:Description crs:What=\"Correction\"/></rdf:li></rdf:Seq></crs:MaskGroupBasedCorrections>"
        try photo.lightroomWrites(file)
        let before = try photo.text()

        // Sem conseguir guardar a cópia, nada é gravado.
        struct NoSpace: Error {}
        XCTAssertThrowsError(try SidecarWriter.write(sidecar(), for: photo.image, reference: photo.reference, replacingEdits: true, backup: { _ in throw NoSpace() }))
        XCTAssertEqual(try photo.text(), before)

        var saved: Data?
        guard case let .written(record) = try SidecarWriter.write(sidecar(), for: photo.image, reference: photo.reference, replacingEdits: true, backup: { saved = $0 }) else {
            return XCTFail("deveria gravar")
        }
        XCTAssertEqual(saved, Data(before.utf8))
        let now = try photo.file()
        XCTAssertEqual(now.settings.values["Exposure2012"], "+0.35")
        XCTAssertNil(now.settings.values["Dehaze"], "a sua luz sai")
        XCTAssertEqual(now.settings.values["CropTop"], "0.1", "o recorte fica")
        XCTAssertNotNil(now.settings.element("MaskGroupBasedCorrections"), "as máscaras ficam")
        XCTAssertTrue(try photo.text().contains("Batismo de outubro"))
        XCTAssertEqual(SidecarWriter.status(for: photo.image, reference: .init(written: record)), .unchanged)
    }

    /// O Lightroom gravou uma edição entre a conferência e a gravação.
    func testEditArrivingInTheMiddleIsNotOverwritten() throws {
        let photo = try setUpPhoto()
        try photo.lightroomWrites(LightroomFile(appSettings, rating: 2))
        let status = SidecarWriter.status(for: photo.image, reference: photo.reference)
        XCTAssertTrue(status.isAppOwned)
        var edited = appSettings
        edited.values["Exposure2012"] = "+1.10"
        try photo.lightroomWrites(LightroomFile(edited, rating: 2))
        let before = try photo.text()
        var newer = appSettings
        newer.values["Contrast2012"] = "+1"
        XCTAssertEqual(try SidecarWriter.write(sidecar(newer), for: photo.image, reference: photo.reference, knownStatus: status), .keptExisting)
        XCTAssertEqual(try photo.text(), before)
        // Nem quando ainda não havia arquivo na conferência.
        XCTAssertEqual(try SidecarWriter.write(sidecar(newer), for: photo.image, reference: .init(), knownStatus: .missing), .keptExisting)
        XCTAssertEqual(try photo.text(), before)
    }

    // MARK: - Palavras-chave

    func testKeywordsAreOffByDefaultAndYoursStay() throws {
        let decision = CullDecision(verdict: .reject, rejectReasons: [.blurry])
        XCTAssertTrue(SidecarComposer.compose(decision: decision, plan: nil, output: OutputSettings(), creatorTool: "t").keywords.isEmpty)

        // Evento antigo, com as palavras-chave do app no arquivo: saem quando
        // o app regrava; as suas ficam.
        let photo = try setUpPhoto(sidecar(keywords: ["PhotoEditor: destaque", "PhotoEditor: revisar edição"]))
        var file = LightroomFile(appSettings, rating: 1)
        file.keywords = ["PhotoEditor: destaque", "Família", "PhotoEditor: revisar edição"]
        file.extraElements = "<lr:hierarchicalSubject xmlns:lr=\"http://ns.adobe.com/lightroom/1.0/\"><rdf:Bag><rdf:li>PhotoEditor: destaque</rdf:li><rdf:li>Pessoas|Família</rdf:li></rdf:Bag></lr:hierarchicalSubject>"
        try photo.lightroomWrites(file)
        guard case let .written(record) = try SidecarWriter.write(sidecar(), for: photo.image, reference: photo.reference) else { return XCTFail("deveria tirar") }
        XCTAssertEqual(try photo.file().keywords, ["Família"])
        XCTAssertFalse(try photo.text().contains("PhotoEditor:"))
        XCTAssertTrue(try photo.text().contains("Pessoas|Família"))
        XCTAssertEqual(record.keywords, [])
    }

    func testKeywordYouDeletedInLightroomDoesNotComeBack() throws {
        let words = ["PhotoEditor: destaque", "PhotoEditor: bastidores"]
        let photo = try setUpPhoto(sidecar(keywords: words))
        var file = LightroomFile(appSettings, rating: 1)
        file.keywords = ["PhotoEditor: destaque"]
        try photo.lightroomWrites(file)
        var newer = appSettings
        newer.values["Contrast2012"] = "+1"
        guard case .written = try SidecarWriter.write(sidecar(newer, keywords: words), for: photo.image, reference: photo.reference) else { return XCTFail("deveria gravar") }
        XCTAssertEqual(try photo.file().keywords, ["PhotoEditor: destaque"])
    }

    // MARK: - Notas que voltam do Lightroom

    private func change(_ from: Int?, _ to: Int?, _ marking: OutputSettings.RejectMarking = .rejectRating, pick: (Int?, Int?) = (nil, nil), kept: Int = 1) -> Verdict? {
        var output = OutputSettings()
        output.rejectMarking = marking
        output.keptRating = kept
        let base = WrittenSidecar(develop: [:], rating: from, label: nil, keywords: [], hash: "", pick: pick.0)
        return SidecarComposer.verdictChange(from: base, to: Sidecar(rating: to, pick: pick.1), output: output)
    }

    func testStarsTellKeepOrReject() {
        // Rejeitada sem estrelas, mantida com 1.
        XCTAssertEqual(change(1, 0), .reject, "você tirou a estrela")
        XCTAssertEqual(change(2, nil), .reject)
        XCTAssertEqual(change(-1, 1), .keep, "você deu uma estrela")
        XCTAssertEqual(change(-1, 3), .keep)
        XCTAssertEqual(change(1, 2), .keep)
        XCTAssertEqual(change(1, -1), .reject)
        XCTAssertNil(change(-1, 0), "as duas são sem estrelas: o Lightroom só regravou")
        XCTAssertNil(change(1, 1))
        // Mantidas sem estrelas (escolha sua): zero não diz nada.
        XCTAssertNil(change(2, 0, kept: 0))

        // Com 1 estrela nas rejeitadas.
        XCTAssertEqual(change(2, 1, .oneStar, kept: 2), .reject)
        XCTAssertEqual(change(1, 3, .oneStar, kept: 2), .keep)
        XCTAssertNil(change(2, 0, .oneStar, kept: 2))
        XCTAssertEqual(change(1, 0, .oneStar, kept: 2), .keep)

        // Sem marca nenhuma.
        XCTAssertEqual(change(1, 0, .keywordOnly), .reject)
        XCTAssertEqual(change(nil, 1, .keywordOnly), .keep)

        // Rótulo vermelho.
        var red = OutputSettings()
        red.rejectMarking = .redLabel
        func label(_ from: String?, _ to: String?) -> Verdict? {
            SidecarComposer.verdictChange(from: WrittenSidecar(develop: [:], rating: nil, label: from, keywords: [], hash: ""), to: Sidecar(label: to), output: red)
        }
        XCTAssertEqual(label(nil, "Red"), .reject)
        XCTAssertEqual(label("Red", nil), .keep)
        XCTAssertNil(label(nil, "Green"))
    }

    func testLightroomFlagsTellKeepOrReject() {
        XCTAssertEqual(change(1, 1, pick: (nil, -1)), .reject)
        XCTAssertEqual(change(-1, 0, pick: (0, 1)), .keep)
        XCTAssertNil(change(1, 1, pick: (nil, 0)), "sem bandeira é o padrão")
        XCTAssertNil(change(1, 1, pick: (1, 0)), "tirar a bandeira não diz nada")
        XCTAssertNil(change(1, 1, pick: (-1, -1)), "já contou da outra vez")
    }

    func testDecisionMadeInTheAppWins() throws {
        let photo = try setUpPhoto(sidecar(rating: -1))
        // No Lightroom: 1 estrela. No app, antes de conferir: "rejeitar" de novo.
        var file = LightroomFile(appSettings, rating: 1)
        file.keywords = ["Batismo"]
        try photo.lightroomWrites(file)
        guard case .current = try SidecarWriter.write(sidecar(rating: -1), for: photo.image, reference: photo.reference) else {
            return XCTFail("sem decisão no app, fica a nota do Lightroom")
        }
        XCTAssertEqual(try photo.file().rating, 1)
        guard case .written = try SidecarWriter.write(sidecar(rating: -1), for: photo.image, reference: photo.reference, decision: .here(.reject)) else {
            return XCTFail("a decisão feita agora no app deveria ir para o arquivo")
        }
        XCTAssertEqual(try photo.file().rating, -1)
        XCTAssertEqual(try photo.file().keywords, ["Batismo"])
        // A decisão veio do Lightroom: o arquivo já está certo.
        try photo.lightroomWrites(LightroomFile(appSettings, rating: 0))
        guard case .current = try SidecarWriter.write(sidecar(rating: -1), for: photo.image, reference: photo.reference, decision: .lightroom) else {
            return XCTFail("não precisa regravar")
        }
        XCTAssertEqual(try photo.file().rating, 0)
    }

    // MARK: - Estrelas

    func testDefaultStars() {
        func rating(_ decision: CullDecision, _ output: OutputSettings = OutputSettings()) -> Int? {
            SidecarComposer.compose(decision: decision, plan: nil, output: output, creatorTool: "t").rating
        }
        let rejected = CullDecision(verdict: .reject, rejectReasons: [.blurry])
        XCTAssertEqual(rating(rejected), -1, "sem estrelas no Lightroom")
        XCTAssertEqual(rating(CullDecision(verdict: .keep)), 1)
        XCTAssertEqual(rating(CullDecision(verdict: .keep, isHighlight: true)), 2)
        // Com "1 estrela = rejeitada", as mantidas nunca ficam com 1.
        var oneStar = OutputSettings()
        oneStar.rejectMarking = .oneStar
        XCTAssertEqual(rating(rejected, oneStar), 1)
        XCTAssertEqual(rating(CullDecision(verdict: .keep), oneStar), 2)
        XCTAssertEqual(rating(CullDecision(verdict: .keep, isHighlight: true), oneStar), 3)
        // Destaque desligado: a mesma nota das outras.
        var plain = OutputSettings()
        plain.highlightRating = 0
        XCTAssertEqual(rating(CullDecision(verdict: .keep, isHighlight: true), plain), 1)
        XCTAssertFalse(OutputSettings().writeKeywords)
    }

    func testStarsFromOlderProfiles() throws {
        func decode(_ json: String) throws -> OutputSettings { try JSONDecoder().decode(OutputSettings.self, from: Data(json.utf8)) }
        // Abrir um arquivo antigo não muda nada sozinho: os eventos prontos dependem disso.
        let factory = try decode(#"{"rejectMarking":"rejectRating","writeKeywords":true,"keptRating":2,"highlightRating":3,"highlightFraction":0.1,"ratingsVersion":3}"#)
        XCTAssertEqual([factory.keptRating, factory.highlightRating], [2, 3])
        XCTAssertTrue(factory.writeKeywords)
        XCTAssertTrue(factory.needsRatingsUpdate)
        // O perfil com as estrelas de fábrica passa para a regra nova.
        let updated = factory.updatedToCurrentRatings()
        XCTAssertEqual([updated.keptRating, updated.highlightRating], [1, 2])
        XCTAssertFalse(updated.writeKeywords)
        XCTAssertFalse(updated.needsRatingsUpdate)
        XCTAssertEqual(updated.updatedToCurrentRatings(), updated)
        // Salvar e abrir de novo mantém a regra de cada um.
        XCTAssertEqual(try JSONDecoder().decode(OutputSettings.self, from: JSONEncoder().encode(updated)), updated)
        XCTAssertTrue(try JSONDecoder().decode(OutputSettings.self, from: JSONEncoder().encode(factory)).needsRatingsUpdate)

        // Estrelas que você escolheu ficam.
        let custom = try decode(#"{"rejectMarking":"redLabel","keptRating":3,"highlightRating":5,"ratingsVersion":3}"#).updatedToCurrentRatings()
        XCTAssertEqual([custom.keptRating, custom.highlightRating], [3, 5])
        XCTAssertEqual(custom.rejectMarking, .redLabel)
        // Antes das estrelas (até a 0.7) e a 0.8.0, que marcava as rejeitadas com 1 estrela.
        let first = try decode(#"{"rejectMarking":"rejectRating","writeKeywords":true,"keptRating":0,"highlightRating":0,"highlightFraction":0.1}"#)
        XCTAssertEqual([first.keptRating, first.highlightRating], [2, 3])
        XCTAssertEqual(first.updatedToCurrentRatings().keptRating, 1)
        XCTAssertEqual(try decode(#"{"rejectMarking":"oneStar","keptRating":2,"highlightRating":3,"ratingsVersion":2}"#).rejectMarking, .rejectRating)
        // Um valor estragado não derruba o resto.
        let broken = try decode(#"{"rejectMarking":"rejectRating","keptRating":"muitas","highlightRating":4,"ratingsVersion":4}"#)
        XCTAssertEqual([broken.keptRating, broken.highlightRating], [1, 4])
    }

    // MARK: - Resumo dos ajustes

    func testFingerprintIgnoresFormatting() {
        let a = DevelopSettings(values: ["Exposure2012": "+0.35", "Tint": "+8", "ProcessVersion": "11.0", "HasSettings": "True"])
        let b = DevelopSettings(values: ["Exposure2012": "0.350000", "Tint": "8", "ProcessVersion": "11", "Version": "17.0", "Sharpness": "40"])
        XCTAssertTrue(DevelopComparison.matches(b, fingerprint: DevelopComparison.fingerprint(a)))
        let c = DevelopSettings(values: ["Exposure2012": "+0.40", "Tint": "8", "ProcessVersion": "11"])
        XCTAssertEqual(DevelopComparison.differences(c, fingerprint: DevelopComparison.fingerprint(a)), ["Exposure2012"])
    }

    /// O que passa de uma foto para outra é uma lista fechada.
    func testOnlyAllowedSettingsTravel() {
        let source = DevelopSettings(
            values: ["Exposure2012": "+0.50", "SharpenEdgeMasking": "77", "PostCropVignetteAmount": "-12", "PostCropVignetteFeather": "60",
                     "CropTop": "0.1", "HasCrop": "True", "CropAngle": "1.2", "LensBlurAmount": "50", "HDREditMode": "1", "Glow": "30",
                     "EnhanceDenoiseLumaAmount": "50", "Table_ABC": "x", "PerspectiveRotate": "2", "RawFileName": "A.CR3",
                     "LensProfileName": "Sigma", "LensManualDistortionAmount": "10", "SkyMagicAmount": "35", "CameraProfileDigest": "D"],
            elements: ["ToneCurvePV2012", "Look", "PointColors", "MaskGroupBasedCorrections", "RetouchAreas", "FilterList", "LensBlur", "SkyMagic"].map { XMPNode("crs:" + $0) }
        )
        let travels = source.portable()
        XCTAssertEqual(Set(travels.values.keys), ["Exposure2012", "SharpenEdgeMasking", "PostCropVignetteAmount", "PostCropVignetteFeather"])
        XCTAssertEqual(travels.elements.map(\.localName), ["ToneCurvePV2012", "Look", "PointColors"])
    }
}
