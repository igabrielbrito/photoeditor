import XCTest
@testable import PhotoEditorCore
@testable import PhotoEditorModel

/// A versão final, aberta pela primeira vez, com os dados do Dev.
@MainActor
final class HandoverTests: XCTestCase {
    private func final(_ stage: Stage) -> (model: AppModel, handover: DataHandover) {
        let support = stage.root.appendingPathComponent("Final/Dados"), caches = stage.root.appendingPathComponent("Final/Cache")
        let place = AppPlace(support: support, caches: caches, version: "1.0.0", build: "1")
        return (
            AppModel(place: place, mac: stage.mac, tools: stage.lab.tools, preferences: Preferences(defaults: stage.defaults)),
            DataHandover(from: .init(support: stage.support, caches: stage.root.appendingPathComponent("Cache")), to: .init(support: support, caches: caches))
        )
    }

    func testOpensWithEverythingFromDev() async throws {
        let stage = try Stage()
        defer { stage.close() }
        await stage.open()
        try stage.addPresets()
        try stage.shoot(6)
        let id = try await stage.importEvent("Culto")
        stage.model.setVerdict(.reject, for: ["IMG_0002.CR2"], in: id)
        try await stage.idle(id)
        stage.model.flushPendingWrites()

        let (model, handover) = final(stage)
        XCTAssertTrue(handover.isNeeded)
        var isDevOpen = true
        model.bringData(handover, isOtherOpen: { isDevOpen }, then: { model.start() })
        try await stage.wait { model.preparing?.work == .waiting }
        XCTAssertEqual(model.preparing?.title, "Feche o PhotoEditor Dev para continuar")
        XCTAssertFalse(model.started)
        model.requestImport(folder: stage.card)
        XCTAssertNil(model.importRequest, "nada começa antes de os dados chegarem")

        isDevOpen = false
        try await stage.wait { model.isReady }
        XCTAssertNil(model.preparing)
        XCTAssertEqual(model.sessions.map(\.eventName), ["Culto"])
        XCTAssertEqual(model.profiles.map(\.id), stage.model.profiles.map(\.id))
        XCTAssertEqual(Set((model.presets[model.profiles[0].id] ?? []).map(\.name)), ["Palco", "PB"])
        let isOpen = await model.loadPhotos(of: id)
        XCTAssertTrue(isOpen)
        XCTAssertEqual(model.session(id)?.photos.first { $0.id == "IMG_0002.CR2" }?.override, .reject)
        XCTAssertEqual(model.alert?.title, "Tudo o que estava no Dev está aqui")
        XCTAssertFalse(handover.isNeeded)
    }

    /// Duas cópias abertas gravariam uma por cima da outra.
    func testWaitsForTheOtherCopyToClose() async throws {
        let stage = try Stage()
        defer { stage.close() }
        await stage.open()
        let place = stage.model.place
        func copy() -> AppModel { AppModel(place: place, mac: stage.mac, tools: stage.lab.tools, preferences: Preferences(defaults: stage.defaults)) }

        var isOtherOpen = true
        let model = copy()
        model.waitToOpen(while: { isOtherOpen }, then: { model.start() })
        XCTAssertEqual(model.preparing?.title, "Feche a outra cópia do app para continuar")
        XCTAssertEqual(model.preparing?.isShown, true)
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertFalse(model.started)
        isOtherOpen = false
        try await stage.wait { model.isReady }
        XCTAssertNil(model.preparing)

        let alone = copy()
        alone.waitToOpen(while: { false }, then: { alone.start() })
        XCTAssertTrue(alone.started, "sozinho, abre na hora")
        await alone.waitForStart()
    }

    func testFailureKeepsTheDevAndCanBeTriedAgain() async throws {
        let stage = try Stage()
        defer { stage.close() }
        await stage.open()
        let (model, handover) = final(stage)
        // Um arquivo no lugar da pasta: não dá para gravar.
        let blocked = stage.root.appendingPathComponent("Final")
        try Data().write(to: blocked)
        model.bringData(handover, isOtherOpen: { false }, then: { model.start() })
        try await stage.wait { model.alert != nil }
        XCTAssertEqual(model.alert?.title, "Não deu para trazer os seus dados do Dev")
        XCTAssertFalse(model.started)

        try FileManager.default.removeItem(at: blocked)
        let retry = try XCTUnwrap(model.alert?.buttons.first)
        model.alert = nil
        retry.action()
        try await stage.wait { model.isReady }
        XCTAssertEqual(model.profiles.map(\.id), stage.model.profiles.map(\.id))
    }

    func testDevIsNewerThanThisVersion() async throws {
        let stage = try Stage()
        defer { stage.close() }
        await stage.open()
        try Data("{\"version\":99}".utf8).write(to: stage.support.appendingPathComponent("format.json"))
        let (model, handover) = final(stage)
        model.bringData(handover, isOtherOpen: { false }, then: { model.start() })
        try await stage.wait { model.dataIsNewer }
        XCTAssertFalse(model.started)
        XCTAssertTrue(handover.isNeeded, "depois de atualizar, os dados vêm")
    }

    func testPreferencesComeAlong() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "pe-\(UUID().uuidString)"))
        defaults.set(false, forKey: "showMenuBarIcon")
        let values: [String: Any] = [
            "destinationRootPath": "/Fotos/Eventos", "showMenuBarIcon": true, "finishedSetup": true,
            "lastUpdateCheck": Date(), "keptAppCopies": ["/a"], "NSWindow Frame main": "0 0 1 1", "AppleLanguages": ["pt"], "com.apple.x": 1
        ]
        Preferences.adopt(values, into: defaults)
        let preferences = Preferences(defaults: defaults)
        XCTAssertEqual(preferences.destinationRootPath, "/Fotos/Eventos")
        XCTAssertTrue(preferences.finishedSetup)
        XCTAssertFalse(preferences.showMenuBarIcon, "o que já foi escolhido aqui fica")
        for key in ["lastUpdateCheck", "keptAppCopies", "NSWindow Frame main", "com.apple.x"] { XCTAssertNil(defaults.object(forKey: key), key) }
    }
}
