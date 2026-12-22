import Foundation
import XCTest
@testable import PhotoEditorCore
@testable import PhotoEditorModel

/// Memória, disco, cópias de segurança e diagnóstico.
final class DataFlowTests: XCTestCase {
    @MainActor
    func testOnlyTheLastEventsStayInMemory() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let model = await stage.open()
        var events: [UUID] = []
        for index in 0..<5 {
            try stage.shoot(6, from: 1 + index * 10, folder: "10\(index)CANON")
            events.append(try await stage.importEvent("Culto \(index)"))
        }
        model.flushPendingWrites()
        try await stage.wait { model.releaseUnused(); return model.sessions.filter(\.isLoaded).count == 3 }
        XCTAssertEqual(Set(model.sessions.filter(\.isLoaded).map(\.id)), Set(events.suffix(3)))
        // Uma decisão num evento que saiu da memória espera ele abrir.
        let first = events[0]
        XCTAssertEqual(model.session(first)?.summary.photos, 6)
        model.setVerdict(.reject, for: ["IMG_0001.CR2"], in: first)
        XCTAssertNil(model.undoName)
        model.selection = .session(first)
        try await stage.wait { model.session(first)?.isLoaded == true }
        model.setVerdict(.reject, for: ["IMG_0001.CR2"], in: first)
        XCTAssertEqual(model.session(first)?.summary.reviewed, 1)
        // A janela de revisão segura o evento dela.
        model.hold(events[1])
        try await stage.wait { model.session(events[1])?.isLoaded == true }
        for id in events.suffix(3) { model.selection = .session(id) }
        model.flushPendingWrites()
        await model.learnReviews(of: first)
        try await stage.wait { model.releaseUnused(); return model.session(first)?.isLoaded == false }
        XCTAssertEqual(model.session(events[1])?.isLoaded, true)
        model.letGo(events[1])
        // O ⌘Z num evento que saiu da memória lê de novo.
        XCTAssertEqual(model.undoName, "Rejeitar Foto")
        await model.undoNow()
        XCTAssertNil(stage.photo("IMG_0001.CR2", of: first)?.override)
        XCTAssertEqual(try stage.rating("IMG_0001.CR2", of: first), -1)
        await model.settleSidecars(first)
        XCTAssertEqual(try stage.rating("IMG_0001.CR2", of: first), 1)
    }

    @MainActor
    func testTheWindowsBehindTheReviewWaitForAPause() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let model = await stage.open()
        try stage.shoot(6)
        let id = try await stage.importEvent("Culto")
        try stage.shoot(6, from: 11, folder: "101CANON")
        let other = try await stage.importEvent("Ensaio")
        XCTAssertEqual(model.shown, model.sessions)
        // Na grade, a escolha aparece na hora.
        model.setVerdict(.reject, for: ["IMG_0001.CR2"], in: id)
        XCTAssertEqual(model.shown(id)?.summary.reviewed, 1)
        // Na revisão, só ela mostra na hora; as outras esperam você parar.
        model.reviewMoved(toFront: true, of: id)
        model.setVerdict(.reject, for: ["IMG_0002.CR2"], in: id)
        model.setVerdict(.keep, for: ["IMG_0003.CR2"], in: id)
        XCTAssertEqual(model.session(id)?.summary.reviewed, 3)
        XCTAssertEqual(model.shown(id)?.summary.reviewed, 1)
        try await stage.wait { model.shown == model.sessions }
        XCTAssertEqual(model.shown(id)?.summary.reviewed, 3)
        // Outro evento continua aparecendo na hora.
        model.setVerdict(.keep, for: ["IMG_0011.CR2"], in: other)
        XCTAssertEqual(model.shown(other)?.summary.reviewed, 1)
        // Voltou para a outra janela: ela já está em dia.
        model.setVerdict(.keep, for: ["IMG_0004.CR2"], in: id)
        XCTAssertEqual(model.shown(id)?.summary.reviewed, 3)
        model.reviewMoved(toFront: false, of: other)
        XCTAssertEqual(model.shown(id)?.summary.reviewed, 3, "a revisão da frente é a do outro evento")
        model.reviewMoved(toFront: false, of: id)
        XCTAssertEqual(model.shown, model.sessions)
        model.setVerdict(nil, for: ["IMG_0004.CR2"], in: id)
        XCTAssertEqual(model.shown(id)?.summary.reviewed, 3)
    }

    @MainActor
    func testClosingTheAppRightAfterADecision() async throws {
        let stage = try Stage()
        defer { stage.close() }
        try stage.shoot(10)
        let model = await stage.open()
        let id = try await stage.importEvent()
        model.setVerdict(.reject, for: ["IMG_0001.CR2"], in: id)
        model.setVerdict(.keep, for: ["IMG_0005.CR2"], in: id)
        model.flushPendingWrites()
        XCTAssertEqual(try stage.rating("IMG_0001.CR2", of: id), -1)
        XCTAssertEqual(try stage.rating("IMG_0005.CR2", of: id), 1)
        let again = await stage.open()
        await again.loadPhotos(of: id)
        XCTAssertEqual(again.session(id)?.photos.first?.override, .reject)
        XCTAssertEqual(again.session(id)?.reviewsChanged, true, "ainda falta ensinar")
    }

    @MainActor
    func testAFullDiskWarnsOnceAndKeepsTrying() async throws {
        let stage = try Stage()
        defer { stage.close() }
        try stage.shoot(10)
        let model = await stage.open()
        let id = try await stage.importEvent()
        await model.saveNow(id)
        // A pasta do evento vira um arquivo: nada mais grava ali.
        let folder = model.sessionStore.folder(for: id), aside = stage.root.appendingPathComponent("aside")
        try FileManager.default.moveItem(at: folder, to: aside)
        try Data("x".utf8).write(to: folder)
        model.setVerdict(.reject, for: ["IMG_0001.CR2"], in: id)
        await model.saveNow(id)
        await model.saveNow(id)
        XCTAssertEqual(model.alert?.title, "Não foi possível salvar")
        model.alert = nil
        XCTAssertNil(model.alert)
        XCTAssertTrue(model.pendingSaves.contains(id))
        try FileManager.default.removeItem(at: folder)
        try FileManager.default.moveItem(at: aside, to: folder)
        await model.saveNow(id)
        XCTAssertFalse(model.pendingSaves.contains(id))
        let again = await stage.open()
        await again.loadPhotos(of: id)
        XCTAssertEqual(again.session(id)?.photos.first?.override, .reject)
    }

    @MainActor
    func testAlertsWaitTheirTurn() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let model = stage.model
        model.alert = AppAlert(title: "Um", message: "")
        model.alert = AppAlert(title: "Dois", message: "")
        XCTAssertEqual(model.alert?.title, "Um")
        model.alert = nil
        XCTAssertNil(model.alert)
        try await stage.wait { model.alert?.title == "Dois" }
    }

    @MainActor
    func testExportAndRestore() async throws {
        let stage = try Stage()
        defer { stage.close() }
        var model = await stage.open()
        try stage.addPresets()
        var profile = model.profiles[0]
        profile.name = "O meu"
        model.save(profile)
        let target = stage.root.appendingPathComponent("Exportado")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        model.exportData(to: target)
        try await stage.wait { model.alert != nil }
        XCTAssertEqual(model.alert?.title, "Exportado")
        model.alert = nil
        let exported = target.appendingPathComponent(try XCTUnwrap(FileManager.default.contentsOfDirectory(atPath: target.path).first))
        let inside = await model.profiles(in: exported)
        XCTAssertEqual(inside.map(\.name), ["O meu"])

        profile.name = "Estragado"
        model.save(profile)
        model.restoreProfiles(from: stage.pictures)
        try await stage.wait { model.alert != nil }
        XCTAssertEqual(model.alert?.title, "Não é uma cópia do app")
        model.alert = nil
        model.restoreProfiles(from: exported)
        try await stage.wait { model.alert != nil }
        XCTAssertEqual(model.profiles.map(\.name), ["O meu"])
        try await stage.wait { model.presets[profile.id]?.count == 2 }
        // O de antes também ficou guardado.
        let info = await model.storageInfo()
        XCTAssertTrue(info.backups.contains { $0.isKept })
        XCTAssertGreaterThan(info.backupBytes, 0)
        model = await stage.open()
        XCTAssertEqual(model.profiles.map(\.name), ["O meu"])
    }

    @MainActor
    func testDiagnosticsHaveNoNames() async throws {
        let stage = try Stage()
        defer { stage.close() }
        try stage.shoot(10)
        let model = await stage.open()
        let id = try await stage.importEvent("Casamento da Ana")
        var profile = model.profiles[0]
        profile.name = "Perfil Secreto"
        model.save(profile)
        model.flushPendingWrites()
        let file = stage.root.appendingPathComponent(model.diagnosticsName)
        model.saveDiagnostics(to: file)
        try await stage.wait { model.alert != nil }
        XCTAssertEqual(model.alert?.title, "Diagnóstico salvo")
        // O arquivador de mentira só copia a pasta.
        var all = ""
        for item in try FileManager.default.contentsOfDirectory(at: file, includingPropertiesForKeys: nil) { all += (try? String(contentsOf: item, encoding: .utf8)) ?? "" }
        XCTAssertTrue(all.contains("Eventos: 1"))
        XCTAssertTrue(all.contains(ActivityLog.label(id).components(separatedBy: " ").last ?? "?"))
        XCTAssertTrue(all.contains("10 fotos, 10 analisadas"))
        for secret in ["Ana", "Secreto", "IMG_", stage.root.path] { XCTAssertFalse(all.contains(secret), "vazou: \(secret)") }
    }

    @MainActor
    func testOldBackupsLeaveByThemselves() async throws {
        let stage = try Stage()
        defer { stage.close() }
        await stage.open()
        let backups = stage.support.appendingPathComponent("Backups"), manager = FileManager.default
        func folder(_ path: String) throws -> URL {
            let url = backups.appendingPathComponent(path)
            try manager.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        }
        let now = Date(), old = Int(now.addingTimeInterval(-31 * 86_400).timeIntervalSince1970 * 1000), recent = Int(now.addingTimeInterval(-29 * 86_400).timeIntervalSince1970 * 1000)
        let oldRemoved = try folder("Removidos/\(old)/x"), newRemoved = try folder("Removidos/\(recent)/x")
        let oldEdits = try folder("XMP/\(old) \(UUID().uuidString)"), newEdits = try folder("XMP/\(recent) \(UUID().uuidString)")
        let kept = try folder("2026-01-10 antes da 0.11.0/Profiles"), events = try folder("2026-01-10 antes da 0.11.0/Sessions")
        AppModel.removeOldBackups(stage.model.safety)
        for gone in [oldRemoved, oldEdits, events] { XCTAssertFalse(manager.fileExists(atPath: gone.path), gone.path) }
        for stays in [newRemoved, newEdits, kept] { XCTAssertTrue(manager.fileExists(atPath: stays.path), stays.path) }
    }

    @MainActor
    func testKeepingPhotosOnTheMac() async throws {
        let stage = try Stage()
        defer { stage.close() }
        stage.lab.isInCloud = true
        try stage.shoot(6)
        let model = await stage.open()
        let id = try await stage.importEvent()
        XCTAssertNil(model.session(id)?.keepDownloaded)
        stage.lab.onlyInCloud = ["IMG_0001.CR2", "IMG_0002.CR2"]
        await model.refreshCloudStatus(id)
        XCTAssertEqual(model.cloudOnly[id], 2)
        model.keepDownloaded(id)
        XCTAssertTrue(model.cloudDownloads.contains(id))
        try await stage.wait { stage.lab.onlyInCloud.isEmpty }
        await model.refreshCloudStatus(id)
        XCTAssertEqual(model.cloudOnly[id], 0)
        try await stage.wait { stage.lab.pinned == [true] }
        XCTAssertEqual(model.session(id)?.keepDownloaded, true)
    }
}
