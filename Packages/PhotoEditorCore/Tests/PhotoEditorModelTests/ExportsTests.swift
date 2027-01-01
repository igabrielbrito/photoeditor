import Foundation
import XCTest
@testable import PhotoEditorCore
@testable import PhotoEditorModel

@MainActor
final class ExportsTests: XCTestCase {
    /// Três entregas: a foto 1 saiu três vezes, a 2 foi editada de novo, a 3 está certa.
    private func deliveries(_ stage: Stage) throws -> URL {
        let folder = stage.root.appendingPathComponent("Exportadas")
        try export("1 19:30:05 42 1.0", to: folder, "Entrega 1/IMG_0001.jpg", at: 0)
        try export("2 19:30:09 10 1.0", to: folder, "Entrega 1/IMG_0002.jpg", at: 1)
        try export("3 19:31:00 77 1.0", to: folder, "Entrega 1/IMG_0003.jpg", at: 2)
        try export("1 19:30:05 42 1.0", to: folder, "Entrega 2/IMG_0001.jpg", at: 100)
        try export("2 19:30:09 10 1.3", to: folder, "Entrega 2/IMG_0002.jpg", at: 101)
        try export("1 19:30:05 42 1.0", to: folder, "Entrega 3/IMG_0001-2.jpg", at: 200)
        try Data("raw".utf8).write(to: folder.appendingPathComponent("Entrega 3/IMG_0009.CR2"))
        stage.lab.trashFolder = stage.root.appendingPathComponent("Lixo")
        return folder
    }

    private func export(_ text: String, to folder: URL, _ path: String, at second: Double) throws {
        let url = folder.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        let date = Date(timeIntervalSince1970: 1_790_000_000 + second)
        try FileManager.default.setAttributes([.modificationDate: date, .creationDate: date], ofItemAtPath: url.path)
    }

    private func files(_ folder: URL) -> [String] {
        (ExportFile.list(folder) ?? []).map(\.path)
    }

    private func check(_ model: AppModel, _ folder: URL) async {
        model.checkExports(in: folder)
        await model.exportWork?.value
    }

    func testTheRepeatedOnesGoToTheTrashAndComeBack() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let model = await stage.open(), folder = try deliveries(stage), all = files(folder)
        await check(model, folder)
        XCTAssertEqual(model.selection, .exports)
        XCTAssertEqual(model.exports.stage, .ready)
        XCTAssertEqual(model.exports.photos, 6)
        XCTAssertEqual(model.exports.copies.count, 1)
        XCTAssertEqual(model.exports.questions.map(\.question), [.edits])
        // (No Linux, a data de criação não muda: a ordem entre iguais pode variar.)
        XCTAssertEqual(model.exports.leaving.count, 2)

        await model.trashExports()
        XCTAssertNil(model.alert)
        XCTAssertEqual(files(folder).count, 4)
        XCTAssertEqual(files(folder).filter { $0.contains("IMG_0001") }.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("Entrega 3/IMG_0009.CR2").path))
        XCTAssertEqual(model.exports.removed, 2)
        XCTAssertEqual(model.exports.copies, [])
        XCTAssertEqual(model.exports.questions.count, 1)
        XCTAssertTrue(model.exports.leaving.isEmpty)

        XCTAssertEqual(model.undoName, "Mover 2 Fotos para o Lixo")
        let undone = await model.undoNow()
        XCTAssertNotNil(undone)
        XCTAssertEqual(files(folder), all)
        let redone = await model.redoNow()
        XCTAssertNotNil(redone)
        XCTAssertEqual(files(folder).count, 4)
    }

    func testYouChooseBetweenEdits() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let model = await stage.open(), folder = try deliveries(stage)
        await check(model, folder)
        let group = try XCTUnwrap(model.exports.questions.first)
        XCTAssertEqual(model.exports.leaving(group), [])
        model.exports.keepSuggested()
        XCTAssertTrue(model.exports.keepsSuggested)
        XCTAssertEqual(model.exports.leaving(group).count, 1)
        // Uma sempre fica.
        XCTAssertFalse(model.exports.toggle(group.suggested, in: group))
        model.exports.keepOnly("Entrega 1/IMG_0002.jpg", in: group)
        XCTAssertEqual(model.exports.leaving(group).map(\.path), ["Entrega 2/IMG_0002.jpg"])
        // Voltar ao app não esquece a escolha, nem lê tudo de novo.
        let read = stage.lab.exportsRead.count
        try export("4 20:00:00 5 1.0", to: folder, "Entrega 3/IMG_0004.jpg", at: 300)
        model.becameActive()
        await model.exportWork?.value
        XCTAssertEqual(stage.lab.exportsRead.count, read + 1)
        XCTAssertEqual(model.exports.leaving(group).map(\.path), ["Entrega 2/IMG_0002.jpg"])
        model.exports.keepAll()
        XCTAssertEqual(model.exports.leaving(group), [])
    }

    /// Entre conferir e clicar, a pasta pode mudar: a última cópia nunca sai.
    func testNeverTrashesTheLastCopy() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let model = await stage.open(), folder = try deliveries(stage)
        await check(model, folder)
        let group = try XCTUnwrap(model.exports.copies.first), out = Set(model.exports.leaving(group).map(\.path))
        let kept = try XCTUnwrap(group.photos.first { !out.contains($0.path) })
        try FileManager.default.removeItem(at: folder.appendingPathComponent(kept.path))
        await model.trashExports()
        XCTAssertEqual(files(folder).filter { $0.contains("IMG_0001") }.count, 2)
        XCTAssertNotNil(model.alert)
        XCTAssertNil(model.undoName)
    }

    func testWhenTheTrashRefuses() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let model = await stage.open(), folder = try deliveries(stage)
        stage.lab.trashFolder = nil
        await check(model, folder)
        await model.trashExports()
        XCTAssertEqual(files(folder).count, 6)
        XCTAssertEqual(model.alert?.title, "2 fotos continuam na pasta")
        XCTAssertEqual(model.exports.stage, .ready)
    }

    func testFoldersThatCannotBeChecked() async throws {
        let stage = try Stage()
        defer { stage.close() }
        try stage.shoot(1)
        let model = await stage.open()
        await check(model, stage.card)
        XCTAssertEqual(model.exports.stage, .onCard)
        await check(model, stage.root.appendingPathComponent("Não existe"))
        XCTAssertEqual(model.exports.stage, .missing)
        let folder = try deliveries(stage)
        stage.lab.onlyInCloud = ["IMG_0003.jpg"]
        try Data("x".utf8).write(to: folder.appendingPathComponent("quebrada.jpg"))
        await check(model, folder)
        XCTAssertEqual(model.exports.onlyInCloud, 1)
        XCTAssertEqual(model.exports.unreadable, 1)
        XCTAssertEqual(model.exports.leftOutText, "1 foto está só na nuvem e ficou de fora. Baixe no Finder e confira de novo. 1 arquivo não abriu.")
        // Sem novidade na pasta, nada é lido de novo (nem o que não abre).
        let read = stage.lab.exportsRead.count
        model.checkExports()
        await model.exportWork?.value
        XCTAssertEqual(stage.lab.exportsRead.count, read)
        XCTAssertEqual(model.exports.unreadable, 1)
        // O app abre de novo e lembra da pasta.
        let again = await stage.open()
        XCTAssertEqual(again.preferences.exportCheckFolder?.path, folder.path)
    }

    /// O JPEG que a câmera fez junto com o RAW não é uma exportação.
    func testCameraJPEGsAreLeftAlone() throws {
        let stage = try Stage()
        defer { stage.close() }
        let folder = stage.root.appendingPathComponent("Evento")
        try export("1 19:30:05 42 1.0", to: folder, "IMG_0001.JPG", at: 0)
        try export("raw", to: folder, "IMG_0001.CR2", at: 0)
        try export("1 19:30:05 42 1.0", to: folder, "Prontas/IMG_0001.jpg", at: 9)
        XCTAssertEqual(files(folder), ["Prontas/IMG_0001.jpg"])
    }
}
