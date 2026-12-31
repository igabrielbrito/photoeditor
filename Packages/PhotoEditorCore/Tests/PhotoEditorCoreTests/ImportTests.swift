import XCTest
@testable import PhotoEditorCore

final class ImportTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = try Fixtures.temporaryDirectory()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func makeFile(_ relativePath: String, bytes: Int = 64, seed: UInt8 = 1) throws -> URL {
        let url = folder.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data((0..<bytes).map { UInt8(truncatingIfNeeded: $0) &+ seed }).write(to: url)
        return url
    }

    func testScannerFindsRawFilesAndSkipsJunk() throws {
        _ = try makeFile("card/DCIM/100CANON/IMG_0001.CR2")
        _ = try makeFile("card/DCIM/100CANON/IMG_0002.cr2")
        _ = try makeFile("card/DCIM/100CANON/IMG_0002.JPG")
        _ = try makeFile("card/DCIM/100CANON/._IMG_0001.CR2")
        _ = try makeFile("card/DCIM/100CANON/.hidden.CR2")
        let card = folder.appendingPathComponent("card")

        XCTAssertTrue(ImportScanner.looksLikeCameraCard(card))
        let raws = ImportScanner.scan(card, extensions: ImportSettings().extensions)
        XCTAssertEqual(raws.map(\.fileName).sorted(), ["IMG_0001.CR2", "IMG_0002.cr2"])

        var withJPEG = ImportSettings()
        withJPEG.fileTypes = .rawAndJPEG
        XCTAssertEqual(ImportScanner.scan(card, extensions: withJPEG.extensions).count, 3)
    }

    func testPlannerSkipsAlreadyImportedAndRenamesCollisions() throws {
        let a = try makeFile("card/IMG_0001.CR2", bytes: 64)
        let b = try makeFile("card/IMG_0002.CR2", bytes: 64)
        let destination = folder.appendingPathComponent("event")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        // Mesmo nome e tamanho: já importada.
        try FileManager.default.copyItem(at: a, to: destination.appendingPathComponent("IMG_0001.CR2"))
        // Mesmo nome, outro arquivo (outra câmera).
        _ = try makeFile("event/IMG_0002.CR2", bytes: 100)

        let files = [a, b].map { SourceFile(url: $0, size: 64, modificationDate: nil) }
        let plan = ImportPlanner.plan(files: files, destinationFolder: destination, cameraTag: { _ in "6D" })
        XCTAssertEqual(plan.alreadyPresent.map(\.fileName), ["IMG_0001.CR2"])
        XCTAssertEqual(plan.items.count, 1)
        XCTAssertEqual(plan.items[0].destination.lastPathComponent, "IMG_0002_6D.CR2")
        XCTAssertTrue(plan.items[0].renamed)
    }

    func testPlannerHandlesDuplicateNamesInsideOneImport() throws {
        let a = try makeFile("cardA/IMG_0001.CR2", seed: 1)
        let b = try makeFile("cardB/IMG_0001.CR2", seed: 2)
        let destination = folder.appendingPathComponent("event")
        let files = [a, b].map { SourceFile(url: $0, size: 64, modificationDate: nil) }
        let plan = ImportPlanner.plan(files: files, destinationFolder: destination)
        XCTAssertEqual(plan.items.map(\.destination.lastPathComponent), ["IMG_0001.CR2", "IMG_0001-2.CR2"])
    }

    func testVerifiedCopy() throws {
        let source = try makeFile("card/IMG_0001.CR2", bytes: 9_000_000)
        let past = Date(timeIntervalSince1970: 1_600_000_000)
        try FileManager.default.setAttributes([.modificationDate: past], ofItemAtPath: source.path)
        let destination = folder.appendingPathComponent("IMG_0001.CR2")

        let hash = try FileCopier.copyVerified(from: source, to: destination)
        XCTAssertEqual(hash, try FileCopier.hashFile(destination))
        XCTAssertEqual(try Data(contentsOf: source), try Data(contentsOf: destination))
        let copiedDate = try FileManager.default.attributesOfItem(atPath: destination.path)[.modificationDate] as? Date
        XCTAssertEqual(copiedDate?.timeIntervalSince1970 ?? 0, past.timeIntervalSince1970, accuracy: 1)
        // Não deixa arquivo temporário para trás.
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent(".IMG_0001.CR2.partial").path))
        // Nunca sobrescreve.
        XCTAssertThrowsError(try FileCopier.copyVerified(from: source, to: destination))
    }

    func testLedgerRemembersPreviousImports() throws {
        let file = SourceFile(url: URL(fileURLWithPath: "/card/IMG_0001.CR2"), size: 10, modificationDate: Date(timeIntervalSince1970: 100))
        var ledger = ImportLedger()
        ledger.record([file], eventName: "Culto Domingo Noite", folder: URL(fileURLWithPath: "/fotos/evento"))
        let url = folder.appendingPathComponent("ledger.json")
        try ledger.save(to: url)
        let loaded = ImportLedger.load(from: url)
        let previous = loaded.previouslyImported([file])
        XCTAssertEqual(previous.count, 1)
        XCTAssertEqual(previous.first?.entry.eventName, "Culto Domingo Noite")
        XCTAssertTrue(loaded.previouslyImported([SourceFile(url: file.url, size: 11, modificationDate: file.modificationDate)]).isEmpty)
    }

    func testACardReadInAnotherTimeZoneIsNotNew() throws {
        let taken = Date(timeIntervalSince1970: 1_790_000_123)
        func file(_ date: Date) -> SourceFile { SourceFile(url: URL(fileURLWithPath: "/card/IMG_0001.CR2"), size: 24_310_552, modificationDate: date) }
        var ledger = ImportLedger()
        ledger.record([file(taken)], eventName: "Casamento", folder: URL(fileURLWithPath: "/fotos/casamento"))
        // Manaus, Fernando de Noronha, Índia e Nepal.
        for hours in [-1, 1, 8.5, 8.75] {
            XCTAssertEqual(ledger.previouslyImported([file(taken.addingTimeInterval(hours * 3600))]).count, 1, "\(hours) h")
        }
        XCTAssertTrue(ledger.previouslyImported([file(taken.addingTimeInterval(7))]).isEmpty, "outra foto, 7 segundos depois")

        // O registro das versões anteriores, com a hora inteira, vale igual.
        let entry = #"{"eventName":"Casamento","folderPath":"/fotos/casamento","importedAt":800000000}"#
        for old in [#"{"entries":{"IMG_0001.CR2|24310552|1790000123":\#(entry)}}"#, #"{"events":[\#(entry)],"photos":{"IMG_0001.CR2|24310552|1790000123":0}}"#] {
            let url = folder.appendingPathComponent("\(old.count).json")
            try Data(old.utf8).write(to: url)
            XCTAssertEqual(ImportLedger.load(from: url).previouslyImported([file(taken.addingTimeInterval(-3600))]).count, 1)
        }
    }

    func testEventNaming() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Sao_Paulo")!
        // 23/11/2025 foi um domingo.
        let sundayNight = calendar.date(from: DateComponents(year: 2025, month: 11, day: 23, hour: 19, minute: 30))!
        XCTAssertEqual(EventNaming.suggestedName(prefix: "Culto", date: sundayNight, calendar: calendar), "Culto Domingo Noite")
        XCTAssertEqual(EventNaming.folderName(eventName: "Culto / Domingo: Noite", date: sundayNight, calendar: calendar), "2025-11-23 Culto Domingo Noite")
        let wednesdayMorning = calendar.date(from: DateComponents(year: 2025, month: 11, day: 26, hour: 9))!
        XCTAssertEqual(EventNaming.suggestedName(prefix: "", date: wednesdayMorning, calendar: calendar), "Quarta Manhã")
    }

    func testCameraShortNames() {
        XCTAssertEqual(CameraNames.shortName("Canon EOS 5D Mark III"), "5DIII")
        XCTAssertEqual(CameraNames.shortName("Canon EOS 6D"), "6D")
        XCTAssertEqual(CameraNames.shortName("Canon EOS R6 Mark II"), "R6II")
        XCTAssertEqual(CameraNames.shortName(""), "CAM")
    }

    func testProfileStoreRoundTripAndPresets() throws {
        let store = ProfileStore(root: folder.appendingPathComponent("Profiles"))
        let profiles = store.loadOrCreateDefault()
        XCTAssertEqual(profiles.count, 1)
        XCTAssertEqual(profiles[0].name, "Cultos e eventos")
        XCTAssertEqual(store.loadOrCreateDefault().map(\.id), profiles.map(\.id))

        let presetFile = folder.appendingPathComponent("Palco.xmp")
        try Fixtures.presetXMP.write(to: presetFile, atomically: true, encoding: .utf8)
        try "não é xmp".write(to: folder.appendingPathComponent("Quebrado.xmp"), atomically: true, encoding: .utf8)
        let result = try store.importPresets(from: [folder], into: profiles[0].id)
        XCTAssertEqual(result.imported.map(\.name), ["Palco Quente & Suave"])
        XCTAssertEqual(result.skipped, ["Quebrado.xmp"])
        XCTAssertEqual(store.loadPresets(for: profiles[0].id).count, 1)
    }

    func testProfileDecodingToleratesMissingFields() throws {
        let json = #"{"name":"Antigo","culling":{"rigor":"strict"}}"#
        let profile = try JSONDecoder().decode(Profile.self, from: Data(json.utf8))
        XCTAssertEqual(profile.name, "Antigo")
        XCTAssertEqual(profile.culling.rigor, .strict)
        XCTAssertEqual(profile.culling.blur, .reject)
        XCTAssertTrue(profile.editing.enabled)
    }
}
