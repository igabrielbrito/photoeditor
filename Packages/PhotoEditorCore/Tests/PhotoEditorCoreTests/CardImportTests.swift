import Foundation
import XCTest
@testable import PhotoEditorCore

/// Regras da importação do cartão: nada se perde, nada se mistura.
final class CardImportTests: XCTestCase {
    private var folder: URL!
    private var event: URL { folder.appendingPathComponent("event") }

    override func setUpWithError() throws {
        folder = try Fixtures.temporaryDirectory()
        try FileManager.default.createDirectory(at: event, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    @discardableResult
    private func file(_ path: String, bytes: Int = 64, seed: UInt8 = 1, date: Date? = nil) throws -> SourceFile {
        let url = folder.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data((0..<bytes).map { UInt8(truncatingIfNeeded: $0) &+ seed }).write(to: url)
        if let date { try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path) }
        return SourceFile(url: url, size: Int64(bytes), modificationDate: date)
    }

    private func names(_ plan: ImportPlan) -> [String] { plan.items.map(\.destination.lastPathComponent) }

    // MARK: - Nomes

    func testTwoCamerasNeverShareTheSameXMP() throws {
        let first = try file("a/IMG_1234.CR2")
        let second = try file("b/IMG_1234.CR3", seed: 9)
        let plan = ImportPlanner.plan(files: [first, second], destinationFolder: event, cameraTag: { $0.fileName.hasSuffix("CR3") ? "R6II" : "6D" })
        XCTAssertEqual(names(plan), ["IMG_1234.CR2", "IMG_1234_R6II.CR3"])
        let sidecars = plan.items.map { Sidecar.sidecarURL(for: $0.destination).lastPathComponent }
        XCTAssertEqual(Set(sidecars).count, 2)
    }

    func testARAWAlreadyInTheFolderKeepsItsXMP() throws {
        try file("event/IMG_1234.CR2")
        let plan = ImportPlanner.plan(files: [try file("b/IMG_1234.CR3", seed: 9)], destinationFolder: event, cameraTag: { _ in "R6II" })
        XCTAssertEqual(names(plan), ["IMG_1234_R6II.CR3"])
    }

    func testTheJPEGGoesWithItsRAW() throws {
        try file("event/IMG_0001.CR2", seed: 50)
        let files = [try file("a/IMG_0001.CR2"), try file("a/IMG_0001.JPG", bytes: 32)]
        let plan = ImportPlanner.plan(files: files.reversed(), destinationFolder: event, cameraTag: { _ in "6D" })
        XCTAssertEqual(Set(names(plan)), ["IMG_0001_6D.CR2", "IMG_0001_6D.JPG"])
        XCTAssertEqual(ImportPlanner.withoutCompanions(["IMG_0001_6D.CR2", "IMG_0001_6D.JPG", "IMG_0002.jpg"]), ["IMG_0001_6D.CR2", "IMG_0002.jpg"])
    }

    func testAJPEGWithoutRAWIsNotTakenAsTheCompanionOfAnotherCamera() throws {
        try file("event/IMG_0001.CR2", seed: 50)
        let plan = ImportPlanner.plan(files: [try file("b/IMG_0001.JPG", bytes: 32)], destinationFolder: event, cameraTag: { _ in "R50" })
        XCTAssertEqual(names(plan), ["IMG_0001_R50.JPG"])
    }

    // MARK: - Já importadas

    func testSameNameAndSizeButAnotherPhotoIsCopied() throws {
        let noon = Date(timeIntervalSince1970: 1_700_000_000)
        try file("event/IMG_0001.CR2", seed: 7, date: noon)
        let other = try file("card/IMG_0001.CR2", seed: 8, date: noon.addingTimeInterval(3_600))
        let plan = ImportPlanner.plan(files: [other], destinationFolder: event, cameraTag: { _ in "6D" })
        XCTAssertEqual(names(plan), ["IMG_0001_6D.CR2"])
        XCTAssertTrue(plan.present.isEmpty)
    }

    func testSamePhotoIsRecognizedEvenIfTheClockOfTheMacChanged() throws {
        let noon = Date(timeIntervalSince1970: 1_700_000_000)
        try file("event/IMG_0001.CR2", bytes: 2_000_000, date: noon)
        let same = try file("card/IMG_0001.CR2", bytes: 2_000_000, date: noon.addingTimeInterval(3_600))
        let plan = ImportPlanner.plan(files: [same], destinationFolder: event)
        XCTAssertTrue(plan.items.isEmpty)
        XCTAssertEqual(plan.present.map(\.destination.lastPathComponent), ["IMG_0001.CR2"])
    }

    func testARenamedPhotoIsRecognizedNextTime() throws {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        try file("event/IMG_0001.CR2", seed: 50, date: date)
        let source = try file("card/IMG_0001.CR2", seed: 3, date: date.addingTimeInterval(60))
        let first = ImportPlanner.plan(files: [source], destinationFolder: event, cameraTag: { _ in "6D" })
        try FileCopier.copyVerified(from: source.url, to: first.items[0].destination)
        let again = ImportPlanner.plan(files: [source], destinationFolder: event, cameraTag: { _ in "6D" })
        XCTAssertTrue(again.items.isEmpty)
        XCTAssertEqual(again.present.map(\.destination.lastPathComponent), ["IMG_0001_6D.CR2"])
    }

    func testTwoCardsWithTheSameNamesPlanQuickly() throws {
        let files = (0..<2).flatMap { card in
            (0..<3_000).map { SourceFile(url: URL(fileURLWithPath: "/cartao\(card)/IMG_\($0).CR2"), size: 10, modificationDate: Date(timeIntervalSince1970: Double($0))) }
        }
        let start = Date()
        let plan = ImportPlanner.plan(files: files, destinationFolder: event, cameraTag: { $0.url.path.contains("cartao1") ? "6D" : "5DIII" })
        XCTAssertEqual(plan.items.count, 6_000)
        XCTAssertEqual(Set(names(plan)).count, 6_000)
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
    }

    func testPhotosOfADeletedFolderCountAsNew() {
        let file = SourceFile(url: URL(fileURLWithPath: "/card/IMG_0001.CR2"), size: 10, modificationDate: Date(timeIntervalSince1970: 100))
        var ledger = ImportLedger()
        ledger.record([file], eventName: "Culto", folder: URL(fileURLWithPath: "/fotos/apagada"))
        XCTAssertEqual(ledger.previouslyImported([file]).count, 1)
        XCTAssertTrue(ledger.previouslyImported([file], isThere: { _ in false }).isEmpty)
    }

    // MARK: - Cópia

    func testABadFileDoesNotStopTheOthers() {
        let items = (0..<5).map { index -> ImportItem in
            let source = SourceFile(url: URL(fileURLWithPath: "/card/IMG_\(index).CR2"), size: 10, modificationDate: nil)
            return ImportItem(source: source, destination: URL(fileURLWithPath: "/fotos/IMG_\(index).CR2"), renamed: false)
        }
        var run = CopyRun(items)
        var order: [String] = []
        var attempts: [String: Int] = [:]
        while let item = run.next() {
            let name = item.source.fileName
            order.append(name)
            attempts[name, default: 0] += 1
            // A 1 falha sempre; a 3, só na primeira vez.
            if name == "IMG_1.CR2" || (name == "IMG_3.CR2" && attempts[name] == 1) {
                run.failed(item, reason: "não deu para ler o arquivo no cartão")
            } else {
                run.succeeded(item)
            }
        }
        XCTAssertEqual(order, ["IMG_0.CR2", "IMG_1.CR2", "IMG_2.CR2", "IMG_3.CR2", "IMG_4.CR2", "IMG_1.CR2", "IMG_3.CR2"])
        XCTAssertEqual(run.copied.count, 4)
        XCTAssertEqual(run.missing.map(\.name), ["IMG_1.CR2"])
        XCTAssertFalse(run.isComplete, "com uma foto faltando, o cartão não é solto")

        var fine = CopyRun(Array(items.prefix(2)))
        while let item = fine.next() { fine.succeeded(item) }
        XCTAssertTrue(fine.isComplete)
    }

    func testAFullDiskStopsAndABadFileDoesNot() {
        let posix = NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))
        let wrapped = NSError(domain: NSCocoaErrorDomain, code: 512, userInfo: [NSUnderlyingErrorKey: posix])
        XCTAssertEqual(CopyFailure.classify(posix, sourceIsThere: true), .stop("O disco do Mac encheu durante a cópia."))
        XCTAssertEqual(CopyFailure.classify(wrapped, sourceIsThere: true), .stop("O disco do Mac encheu durante a cópia."))
        XCTAssertEqual(CopyFailure.classify(NSError(domain: NSPOSIXErrorDomain, code: Int(EIO)), sourceIsThere: true), .file("não deu para ler o arquivo no cartão"))
        XCTAssertEqual(CopyFailure.classify(FileCopyError.verificationFailed("a"), sourceIsThere: true), .file("a cópia não ficou igual ao original"))
        XCTAssertEqual(CopyFailure.classify(posix, sourceIsThere: false), .stop("O cartão foi desconectado durante a cópia."))
        XCTAssertEqual(CopyFailure.classify(posix, sourceIsThere: true, destinationIsThere: false), .stop("A pasta de destino não está mais disponível."))
    }

    func testSpaceIsCheckedBeforeCopying() {
        let gigabyte: Int64 = 1_000_000_000
        XCTAssertEqual(CopySpace.check(needed: 40 * gigabyte, available: 200 * gigabyte), .fits)
        XCTAssertEqual(CopySpace.check(needed: 40 * gigabyte, available: 45 * gigabyte), .tight(remaining: 5 * gigabyte))
        XCTAssertEqual(CopySpace.check(needed: 40 * gigabyte, available: 30 * gigabyte), .missing(11 * gigabyte))
        XCTAssertEqual(CopySpace.check(needed: 40 * gigabyte, available: nil), .fits)
        XCTAssertEqual(CopySpace.check(needed: 0, available: 0), .fits)
    }

    func testLeftoversOfAnInterruptedCopyAreRemoved() throws {
        try file("event/.IMG_0001.CR2.partial")
        try file("event/IMG_0002.CR2")
        FileCopier.removeLeftovers(in: event)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: event.path), ["IMG_0002.CR2"])
    }

    func testUnreadableSourceLeavesNothingBehind() throws {
        let missing = folder.appendingPathComponent("card/IMG_9999.CR2")
        XCTAssertThrowsError(try FileCopier.copyVerified(from: missing, to: event.appendingPathComponent("IMG_9999.CR2")))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: event.path).isEmpty)
    }

    // MARK: - Evento

    func testFreeEventName() {
        let taken: Set<String> = ["Culto Domingo", "Culto Domingo 2"]
        XCTAssertEqual(EventNaming.freeName("Culto Domingo", isTaken: taken.contains), "Culto Domingo 3")
        XCTAssertEqual(EventNaming.freeName("Ensaio", isTaken: taken.contains), "Ensaio")
    }

    // MARK: - Registro

    func testTheLedgerIsSmallAndReadsTheOldFormat() throws {
        var ledger = ImportLedger()
        let files = (0..<500).map { SourceFile(url: URL(fileURLWithPath: "/card/IMG_\($0).CR2"), size: 10, modificationDate: Date(timeIntervalSince1970: Double($0))) }
        let when = Date(timeIntervalSinceReferenceDate: 700_000_000.25)
        ledger.record(files, eventName: "Culto", folder: URL(fileURLWithPath: "/fotos/culto"), at: when)
        let url = folder.appendingPathComponent("ledger.json")
        try ledger.save(to: url)
        XCTAssertEqual(ImportLedger.load(from: url), ledger)
        XCTAssertLessThan(try Data(contentsOf: url).count, 500 * 40)

        // Formato até a 0.10, com uma foto com defeito no meio.
        let old = #"{"entries":{"A|1|1":{"eventName":"Culto","folderPath":"/f","importedAt":"2026-12-01T20:00:00Z"},"B|1|1":{"eventName":3},"C|1|1":{"eventName":"Ensaio","folderPath":"/g","importedAt":"2026-12-02T20:00:00Z"}}}"#
        try Data(old.utf8).write(to: url)
        XCTAssertEqual(ImportLedger.load(from: url).entries.count, 2)
    }

    func testABrokenLedgerComesBackFromTheBackup() throws {
        let safety = DataSafety(root: folder)
        try ProfileStore(root: folder.appendingPathComponent("Profiles")).save(Profile(name: "Cultos"))
        let url = folder.appendingPathComponent("import-ledger.json")
        var ledger = ImportLedger()
        ledger.record([SourceFile(url: URL(fileURLWithPath: "/card/IMG_1.CR2"), size: 1, modificationDate: nil)], eventName: "Culto", folder: URL(fileURLWithPath: "/f"))
        try ledger.save(to: url)
        safety.dailyBackup()
        try Data("{".utf8).write(to: url)
        XCTAssertEqual(ImportLedger.load(from: url, safety: safety).entries.count, 1)
        XCTAssertNotNil(safety.takeProblems().first?.restoredFrom)
        XCTAssertEqual(ImportLedger.load(from: url, safety: safety).entries.count, 1, "o arquivo foi refeito")
    }
}
