import Foundation
import XCTest
@testable import PhotoEditorCore

final class ExportCheckTests: XCTestCase {
    /// Uma imagem de mentira: cada `scene` é um desenho.
    private func look(_ scene: Int, light: Double = 1, noise: Int = 0, gray: Bool = false) -> PhotoLook {
        var pixels: [UInt8] = []
        for y in 0..<PhotoLook.side {
            for x in 0..<PhotoLook.side {
                let wave = 110 + 80 * sin(Double(x * (scene % 5 + 1)) / 5 + Double(scene)) * cos(Double(y * (scene % 3 + 1)) / 6)
                for channel in 0..<3 {
                    let value = wave * light * (gray ? 1 : 1 - Double(channel) * 0.15) + Double((x + y) % 2 * noise)
                    pixels.append(UInt8(min(255, max(0, value))))
                }
            }
        }
        return PhotoLook(pixels: pixels)!
    }

    private func photo(_ path: String, _ scene: Int, at second: Int? = nil, fraction: String? = nil, order: Double = 0, width: Int = 3000, height: Int = 2000, look: PhotoLook? = nil, _ change: (inout ExportedPhoto) -> Void = { _ in }) -> ExportedPhoto {
        var photo = ExportedPhoto(path: path, bytes: 1000, createdAt: Date(timeIntervalSince1970: 1_790_000_000 + order), width: width, height: height,
                                  taken: second.map { String(format: "2026:12:20 19:30:%02d", $0) }, fraction: fraction, camera: second == nil ? nil : "Canon EOS 6D",
                                  look: look ?? self.look(scene))
        change(&photo)
        return photo
    }

    func testTheSameExportTwiceKeepsTheFirst() {
        let groups = ExportCheck.groups([
            photo("Entrega 2/IMG_0001.jpg", 1, at: 5, fraction: "42", order: 100, look: look(1, noise: 1)),
            photo("Entrega 1/IMG_0001.jpg", 1, at: 5, fraction: "42", order: 0),
            photo("Entrega 3/IMG_0001-2.jpg", 1, at: 5, fraction: "42", order: 200),
            photo("Entrega 1/IMG_0002.jpg", 2, at: 9, fraction: "10", order: 1)
        ])
        XCTAssertEqual(groups.count, 1)
        XCTAssertNil(groups[0].question)
        XCTAssertEqual(groups[0].suggested, "Entrega 1/IMG_0001.jpg")
        XCTAssertEqual(groups[0].extras, ["Entrega 2/IMG_0001.jpg", "Entrega 3/IMG_0001-2.jpg"])
    }

    /// Duas fotos da mesma rajada são quase iguais, e as duas são suas.
    func testBurstFramesAreNotDuplicates() {
        XCTAssertEqual(ExportCheck.groups([
            photo("a.jpg", 1, at: 5, fraction: "10"), photo("b.jpg", 1, at: 5, fraction: "28")
        ]), [])
        // Sem a fração do segundo, o nome do RAW decide.
        XCTAssertEqual(ExportCheck.groups([
            photo("a.jpg", 1, at: 5) { $0.rawName = "IMG_0001.CR2" }, photo("b.jpg", 1, at: 5) { $0.rawName = "IMG_0002.CR2" }
        ]), [])
        // Sem nem isso, o app pergunta.
        let unsure = ExportCheck.groups([photo("Culto-1.jpg", 1, at: 5), photo("Culto-2.jpg", 1, at: 5)])
        XCTAssertEqual(unsure.map(\.question), [.lookalikes])
        XCTAssertEqual(unsure[0].extras, [])
    }

    func testTwoCamerasInTheSameSecond() {
        XCTAssertEqual(ExportCheck.groups([
            photo("a.jpg", 1, at: 5, fraction: "10"), photo("b.jpg", 1, at: 5, fraction: "10") { $0.camera = "Canon EOS R50" }
        ]), [])
        XCTAssertEqual(ExportCheck.groups([
            photo("a.jpg", 1, at: 5, fraction: "10") { $0.serial = "1" }, photo("b.jpg", 1, at: 5, fraction: "10") { $0.serial = "2" }
        ]), [])
    }

    /// Editada de novo e exportada de novo: a última é a que vale, mas quem decide é você.
    func testAnotherEditIsYourChoice() {
        let groups = ExportCheck.groups([
            photo("IMG_0001.jpg", 1, at: 5, fraction: "42", order: 0),
            photo("IMG_0001-2.jpg", 1, at: 5, fraction: "42", order: 60, look: look(1, light: 1.15)),
            photo("IMG_0001-3.jpg", 1, at: 5, fraction: "42", order: 90, look: look(1, light: 1.15))
        ])
        XCTAssertEqual(groups.map(\.question), [.edits])
        XCTAssertEqual(groups[0].suggested, "IMG_0001-2.jpg")
        XCTAssertEqual(groups[0].extras, ["IMG_0001-3.jpg"], "a cópia igual pode sair de qualquer jeito")
        XCTAssertEqual(groups[0].allButSuggested, ["IMG_0001.jpg", "IMG_0001-3.jpg"])
    }

    /// Um retoque pequeno não aparece na imagem reduzida, mas aparece nos ajustes.
    func testTheSettingsTellSmallEditsApart() {
        func exported(_ path: String, _ exposure: String, order: Double) -> ExportedPhoto {
            photo(path, 1, at: 5, fraction: "42", order: order) {
                $0.read(xmp: self.xmp("crs:Exposure2012=\"\(exposure)\" crs:RawFileName=\"IMG_0001.CR2\" xmpMM:OriginalDocumentID=\"ABC\""))
            }
        }
        XCTAssertEqual(ExportCheck.groups([exported("a.jpg", "+0.30", order: 0), exported("b.jpg", "+0.30", order: 1)]).map(\.question), [nil])
        XCTAssertEqual(ExportCheck.groups([exported("a.jpg", "+0.30", order: 0), exported("b.jpg", "+0.35", order: 1)]).map(\.question), [.edits])
    }

    /// Alta e web, ou JPEG e TIFF: pode ser de propósito.
    func testSizesAndFormatsAreYourChoice() {
        let groups = ExportCheck.groups([
            photo("Web/IMG_0001.jpg", 1, at: 5, fraction: "42", order: 0, width: 1500, height: 1000),
            photo("Alta/IMG_0001.jpg", 1, at: 5, fraction: "42", order: 9)
        ])
        XCTAssertEqual(groups.map(\.question), [.sizes])
        XCTAssertEqual(groups[0].suggested, "Alta/IMG_0001.jpg")
        XCTAssertEqual(groups[0].extras, [])
        XCTAssertEqual(ExportCheck.groups([photo("IMG_0001.jpg", 1, at: 5, fraction: "42"), photo("IMG_0001.tif", 1, at: 5, fraction: "42")]).map(\.question), [.sizes])
    }

    /// Exportadas "só com o copyright": sobra a imagem.
    func testWithoutCameraData() {
        let copies = ExportCheck.groups([photo("IMG_0001.jpg", 1, order: 0), photo("IMG_0001-2.jpg", 1, order: 1), photo("IMG_0002.jpg", 2)])
        XCTAssertEqual(copies.map(\.extras), [["IMG_0001-2.jpg"]])
        XCTAssertNil(copies[0].question)
        // Com outro nome, só os bytes dão certeza.
        let other = [photo("Culto-1.jpg", 1, order: 0), photo("Culto-9.jpg", 1, order: 1)]
        XCTAssertEqual(ExportCheck.groups(other).map(\.question), [.lookalikes])
        XCTAssertEqual(ExportCheck.groups(other) { _, _ in true }.map(\.extras), [["Culto-9.jpg"]])
        // Uma com os dados e outra sem.
        XCTAssertEqual(ExportCheck.groups([photo("a.jpg", 1, at: 5), photo("b.jpg", 1)]).map(\.question), [.lookalikes])
    }

    /// Duas imagens todas pretas não são a mesma foto.
    func testPlainImagesAreNotCompared() {
        let black = PhotoLook(pixels: [UInt8](repeating: 3, count: PhotoLook.side * PhotoLook.side * 3))!
        XCTAssertEqual(ExportCheck.groups([photo("a.jpg", 0, look: black), photo("b.jpg", 0, look: black)]), [])
    }

    /// Artes feitas do mesmo modelo no Photoshop têm o mesmo número de origem.
    func testTemplatesShareTheirID() {
        func art(_ path: String, _ scene: Int) -> ExportedPhoto { photo(path, scene) { $0.originalID = "MODELO" } }
        XCTAssertEqual(ExportCheck.groups([art("a.png", 1), art("b.png", 2)]), [])
        // A mesma foto com outra luz, sem os dados da câmera.
        let twice = [art("a.jpg", 1), photo("b.jpg", 1, order: 5, look: look(1, light: 0.8)) { $0.originalID = "MODELO" }]
        XCTAssertEqual(ExportCheck.groups(twice).map(\.question), [.edits])
    }

    /// Colorida e preto e branco são duas entregas; duas em preto e branco, não.
    func testBlackAndWhiteIsAnotherPhoto() {
        let color = photo("IMG_0001.jpg", 1, at: 5, fraction: "42", order: 0)
        let gray = photo("IMG_0001-2.jpg", 1, at: 5, fraction: "42", order: 5, look: look(1, gray: true))
        XCTAssertEqual(ExportCheck.groups([color, gray]), [])
        let again = photo("PB/IMG_0001.jpg", 1, at: 5, fraction: "42", order: 9, look: look(1, gray: true))
        let groups = ExportCheck.groups([color, gray, again])
        XCTAssertEqual(groups.map { $0.photos.map(\.path) }, [["IMG_0001-2.jpg", "PB/IMG_0001.jpg"]])
        // Os ajustes também dizem (a cena quase não tem cor).
        func plain(_ path: String, _ settings: String, order: Double) -> ExportedPhoto {
            photo(path, 1, at: 5, fraction: "42", order: order, look: look(1, gray: true)) { $0.read(xmp: self.xmp("crs:Exposure2012=\"+0.30\" \(settings)")) }
        }
        XCTAssertEqual(ExportCheck.groups([plain("a.jpg", "", order: 0), plain("b.jpg", "crs:ConvertToGrayscale=\"True\"", order: 1)]), [])
    }

    func testCopyNames() {
        for name in ["IMG_0001", "IMG_0001-2", "img_0001 2", "IMG_0001 (3)", "IMG_0001 copy", "IMG_0001 cópia 2"] {
            XCTAssertTrue(ExportCheck.isCopyName("IMG_0001", name), name)
        }
        for name in ["IMG_0002", "IMG_00012", "IMG_0001-Editar", "IMG_0001-"] { XCTAssertFalse(ExportCheck.isCopyName("IMG_0001", name), name) }
        // Nestes, o número é de outra foto.
        XCTAssertFalse(ExportCheck.isCopyName("Culto", "Culto-2"))
        XCTAssertFalse(ExportCheck.isCopyName("Culto-1", "Culto-1"))
        XCTAssertFalse(ExportCheck.isCopyName("2026-12-20 19-30-05", "2026-12-20 19-30-05-2"))
    }

    func testReadsWhatLightroomWrites() {
        var photo = ExportedPhoto(path: "a.png")
        photo.read(xmp: xmp("exif:DateTimeOriginal=\"2026-12-20T19:30:05.420-03:00\" tiff:Model=\"Canon EOS 6D\" aux:SerialNumber=\"0123\" crs:RawFileName=\"IMG_0001.CR2\" xmpMM:OriginalDocumentID=\"ABC\""))
        XCTAssertEqual(photo.taken, "20261220193005")
        XCTAssertEqual(photo.fraction, "42")
        XCTAssertEqual(photo.camera, "Canon EOS 6D")
        XCTAssertEqual(photo.serial, "0123")
        XCTAssertEqual(photo.rawName, "IMG_0001.CR2")
        XCTAssertEqual(photo.originalID, "ABC")
        XCTAssertNil(photo.edit, "sem ajustes, não há edição para comparar")
        XCTAssertEqual(ExportedPhoto(path: "a", taken: "0000:00:00 00:00:00").taken, nil)
        XCTAssertEqual(ExportedPhoto(path: "a", taken: "2026:12:20 19:30:05", fraction: "00").fraction, nil)
    }

    func testFindsTheXMPInsideTheFile() {
        let file = Data([0xFF, 0xD8, 0xFF, 0xE1, 0, 1]) + Data(xmp("crs:RawFileName=\"á.CR2\"").utf8) + Data([0, 0xFF, 0xD9])
        XCTAssertEqual(ExportedPhoto.xmp(in: file), xmp("crs:RawFileName=\"á.CR2\""))
        XCTAssertNil(ExportedPhoto.xmp(in: Data([0xFF, 0xD8])))
        XCTAssertNil(ExportedPhoto.xmp(in: Data("<x:xmpmeta cortado".utf8)))
    }

    /// Três mil fotos sem nenhum dado: a pior pasta.
    func testALargeFolderIsQuick() {
        let photos = (0..<3000).map { photo("\($0).jpg", $0) }
        let start = Date()
        XCTAssertFalse(ExportCheck.groups(Array(photos.prefix(600)) + [photo("x.jpg", 7, order: 9)]).isEmpty)
        _ = ExportCheck.groups(photos.map { var photo = $0; photo.look = look(Int(photo.stem)!, light: 0.3 + Double(Int(photo.stem)! % 97) / 100); return photo })
        XCTAssertLessThan(Date().timeIntervalSince(start), 20)
    }

    private func xmp(_ attributes: String) -> String {
        """
        <x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#"><rdf:Description rdf:about="" xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/" \(attributes)/></rdf:RDF></x:xmpmeta>
        """
    }
}
