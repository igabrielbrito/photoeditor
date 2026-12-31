import XCTest
@testable import PhotoEditorCore

final class DataHandoverTests: XCTestCase {
    private var root = URL(fileURLWithPath: "/")
    private var handover: DataHandover { DataHandover(from: folders("dev"), to: folders("final")) }

    override func setUpWithError() throws { root = try Fixtures.temporaryDirectory() }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    private func folders(_ name: String) -> DataHandover.Folders {
        DataHandover.Folders(support: root.appendingPathComponent("support/\(name)"), caches: root.appendingPathComponent("caches/\(name)"))
    }

    private func write(_ text: String, _ path: String) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func read(_ path: String) -> String? { try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8) }
    private func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path) }

    private func fillDev() throws {
        try write("perfil", "support/dev/Profiles/A/profile.json")
        try write("exemplos", "support/dev/Profiles/A/examples.json")
        try write("evento", "support/dev/Sessions/1/session.json")
        try write("evento 2", "support/dev/Sessions/2/session.json")
        try write("cartões", "support/dev/import-ledger.json")
        try write("{\"version\":2}", "support/dev/format.json")
        try write("registro", "support/dev/Logs/app.log")
        try write("miniatura", "caches/dev/Thumbnails/1/IMG_0001.jpg")
    }

    private func everything(in folder: String) throws -> [String: String] {
        let base = root.appendingPathComponent(folder)
        var result: [String: String] = [:]
        for name in try FileManager.default.subpathsOfDirectory(atPath: base.path) {
            if let text = try? String(contentsOf: base.appendingPathComponent(name), encoding: .utf8) { result[name] = text }
        }
        return result
    }

    func testBringsEverythingAndKeepsTheOriginal() throws {
        try fillDev()
        // O app já abriu e criou as pastas dele, vazias.
        try FileManager.default.createDirectory(at: folders("final").support.appendingPathComponent("Profiles"), withIntermediateDirectories: true)
        try write("o meu registro", "support/final/Logs/app.log")
        let before = try everything(in: "support/dev")
        XCTAssertTrue(handover.isNeeded)
        XCTAssertFalse(handover.isFromNewerVersion)

        var steps: [Int] = []
        let result = try handover.run { done, total in
            XCTAssertEqual(total, 6)
            steps.append(done)
        }
        XCTAssertEqual(result, DataHandover.Result(copied: 6, failed: []))
        XCTAssertEqual(steps, Array(0...6))
        XCTAssertEqual(read("support/final/Profiles/A/examples.json"), "exemplos")
        XCTAssertEqual(read("support/final/Sessions/2/session.json"), "evento 2")
        XCTAssertEqual(read("support/final/import-ledger.json"), "cartões")
        XCTAssertEqual(read("support/final/format.json"), "{\"version\":2}")
        XCTAssertEqual(read("caches/final/Thumbnails/1/IMG_0001.jpg"), "miniatura")
        XCTAssertEqual(read("support/final/Logs/app.log"), "o meu registro")
        XCTAssertEqual(try everything(in: "support/dev"), before, "o Dev continua como estava")
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: folders("final").support.path).contains { $0.hasPrefix(".") })
        XCTAssertFalse(handover.isNeeded, "é uma vez só")
    }

    func testOnlyInAnEmptyApp() throws {
        XCTAssertFalse(handover.isNeeded, "não há nada no Dev")
        try fillDev()
        try write("o meu perfil", "support/final/Profiles/B/profile.json")
        XCTAssertFalse(handover.isNeeded, "a versão final já tem os dados dela")
        try FileManager.default.removeItem(at: folders("final").support)
        XCTAssertTrue(handover.isNeeded)
    }

    /// Fechou depois de copiar e antes de pôr tudo no lugar: continua.
    func testContinuesWhereItStopped() throws {
        try fillDev()
        let staging = "support/final/.vindo-de-outro-canal"
        try write("", "\(staging)/.completa")
        try write("evento", "\(staging)/Sessions/1/session.json")
        try write("perfil", "support/final/Profiles/A/profile.json")
        XCTAssertTrue(handover.isNeeded)
        _ = try handover.run()
        XCTAssertEqual(read("support/final/Sessions/1/session.json"), "evento")
        XCTAssertEqual(read("support/final/Profiles/A/profile.json"), "perfil")
        XCTAssertFalse(exists(staging))
        XCTAssertFalse(handover.isNeeded)
    }

    /// Fechou no meio da cópia: a sobra sai, e a cópia começa de novo.
    func testHalfCopiedDataIsNeverUsed() throws {
        try fillDev()
        try write("metade", "support/final/.vindo-de-outro-canal/Sessions/1/session.json")
        XCTAssertTrue(handover.isNeeded)
        XCTAssertEqual(try handover.run().copied, 6)
        XCTAssertEqual(read("support/final/Sessions/1/session.json"), "evento")
    }

    func testNewerDevData() throws {
        try fillDev()
        try write("{\"version\":99}", "support/dev/format.json")
        XCTAssertTrue(handover.isFromNewerVersion)
    }

    /// Sem lugar para gravar: nada fica pela metade, e dá para tentar de novo.
    func testFailureLeavesNothingBehind() throws {
        try fillDev()
        // A pasta do app final não pode ser criada: há um arquivo no lugar dela.
        try write("", "support/final")
        XCTAssertThrowsError(try handover.run())
        XCTAssertFalse(exists("caches/final/Thumbnails"))
        try FileManager.default.removeItem(at: root.appendingPathComponent("support/final"))
        XCTAssertTrue(handover.isNeeded)
        XCTAssertEqual(try handover.run().copied, 6)
    }
}
