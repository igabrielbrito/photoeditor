import Foundation
import XCTest
@testable import PhotoEditorCore
@testable import PhotoEditorModel

/// Os avisos do evento: quais aparecem, em que ordem e o que cada um faz.
final class NoticesTests: XCTestCase {
    @MainActor
    func testAFinishedEventHasNothingToSay() async throws {
        let stage = try Stage()
        defer { stage.close() }
        try stage.shoot(20)
        let model = await stage.open()
        let id = try await stage.importEvent()
        XCTAssertEqual(model.notices(for: model.session(id)!), [])
    }

    @MainActor
    func testTheMostImportantComesFirst() async throws {
        let stage = try Stage()
        defer { stage.close() }
        try stage.shoot(20)
        stage.lab.analyzer.fail(["IMG_0002.CR2"])
        let model = await stage.open()
        let id = try await stage.importEvent()
        model.cloudOnly[id] = 3
        model.lightroomEdits[id] = 5
        model.criterionOffers[id] = CriterionOffer(remaining: 12, toKeep: 1, toReject: 2)
        model.update(id) { event in
            event.missingFiles = [MissingFile(name: "IMG_0099.CR2", reason: "a cópia não ficou igual ao original")]
            event.openedInLightroomAt = Date(timeIntervalSinceNow: -60)
            event.sidecarsUpdatedAt = Date()
        }
        model.lightroomRunning = true
        model.lightroomLaunchedAt = Date(timeIntervalSinceNow: -60)
        let notices = model.notices(for: model.session(id)!)
        XCTAssertEqual(notices.map(\.id), ["criterion", "reopenLightroom", "onlyInCloud", "missingFiles", "failed", "lightroomEdits"])
        XCTAssertEqual(notices.first?.text, "Pelo que você revisou, 3 das 12 fotos que faltam mudariam: 2 rejeitadas e 1 mantida.")
        XCTAssertEqual(Set(notices.map(\.id)).count, notices.count)

        model.dismissCriterion(id)
        model.dismissMissingFiles(id)
        XCTAssertEqual(model.notices(for: model.session(id)!).map(\.id), ["reopenLightroom", "onlyInCloud", "failed", "lightroomEdits"])
        // Enquanto reabre, o aviso diz o que está acontecendo.
        stage.mac.state = LightroomState(isRunning: true, launchedAt: Date(timeIntervalSinceNow: -60))
        stage.mac.quits = false
        model.reopenLightroom(id)
        XCTAssertEqual(model.notices(for: model.session(id)!).first, .reopeningLightroom(waitsForYou: false))
        try await stage.wait { model.waitingLightroomQuit }
        XCTAssertEqual(model.notices(for: model.session(id)!).first, .reopeningLightroom(waitsForYou: true))
        XCTAssertFalse(model.notices(for: model.session(id)!).contains(.reopenLightroom))
        model.cancelLightroomReopen()
    }

    @MainActor
    func testClocksThatDoNotMatch() async throws {
        let stage = try Stage()
        defer { stage.close() }
        try stage.shoot(20)
        let model = await stage.open()
        let id = try await stage.importEvent()
        model.update(id) { event in
            event.summary.cameras = [
                CameraCount(identity: CameraIdentity(model: "Canon EOS 5D Mark III"), count: 90, first: Date(timeIntervalSinceReferenceDate: 820_000_000), last: Date(timeIntervalSinceReferenceDate: 820_007_200)),
                CameraCount(identity: CameraIdentity(model: "Canon EOS R50"), count: 40, first: Date(timeIntervalSinceReferenceDate: 819_950_000), last: Date(timeIntervalSinceReferenceDate: 819_953_600))
            ]
        }
        let notices = model.notices(for: model.session(id)!)
        XCTAssertEqual(notices.map(\.id), ["clocks"])
        XCTAssertTrue(notices[0].text.hasPrefix("As horas das câmeras não combinam: 5D Mark III das "), notices[0].text)
        XCTAssertTrue(notices[0].text.contains(", R50 das "), notices[0].text)
        XCTAssertEqual(notices[0].action, "Acertar…")
        model.acceptClocks(id)
        XCTAssertEqual(model.notices(for: model.session(id)!), [])
    }

    @MainActor
    func testAStoppedImportAsksToGoOn() async throws {
        let stage = try Stage()
        defer { stage.close() }
        try stage.shoot(30)
        let model = await stage.open()
        let hold = DispatchSemaphore(value: 0)
        stage.lab.analyzer.onEach { count in if count == 10 { hold.wait() } }
        let id = try XCTUnwrap(model.startImport(stage.order()))
        try await stage.wait { stage.lab.analyzer.analyzed.count >= 10 }
        XCTAssertEqual(model.notices(for: model.session(id)!), [], "com a análise rodando, só ela aparece")
        model.pause(id)
        hold.signal()
        try await stage.wait { !model.isBusy(id) }
        let left = model.session(id)!.summary.waiting
        XCTAssertGreaterThan(left, 0)
        XCTAssertEqual(model.notices(for: model.session(id)!), [.stopped(left: left)])
        XCTAssertEqual(EventNotice.stopped(left: 1).text, "A importação parou antes do fim. Falta 1 foto.")
        stage.lab.analyzer.onEach(nil)
        model.resume(id)
        try await stage.idle(id)
        XCTAssertEqual(model.notices(for: model.session(id)!), [])
    }

    @MainActor
    func testBrokenPhotosCanBeTriedAgain() async throws {
        let stage = try Stage()
        defer { stage.close() }
        try stage.shoot(20)
        stage.lab.analyzer.fail(["IMG_0002.CR2", "IMG_0003.CR2"])
        let model = await stage.open()
        let id = try await stage.importEvent()
        XCTAssertEqual(model.notices(for: model.session(id)!), [.failed(2)])
        let count = stage.lab.analyzer.analyzed.count
        stage.lab.analyzer.fail([])
        model.retryFailed(id)
        try await stage.wait { model.session(id)?.summary.failed == 0 && !model.isBusy(id) }
        try await stage.idle(id)
        XCTAssertEqual(stage.lab.analyzer.analyzed.count, count + 2, "só as que faltavam")
        XCTAssertEqual(model.session(id)?.summary.analyzed, 20)
        XCTAssertEqual(try stage.rating("IMG_0002.CR2", of: id), 1)
        XCTAssertEqual(model.notices(for: model.session(id)!), [])
    }

    @MainActor
    func testTheLensOfThePresetIsFixedOnlyWhenYouAsk() async throws {
        let stage = try Stage()
        defer { stage.close() }
        var old = try OldData(stage, photos: 20)
        // Como a 0.9 gravava: a correção da lente em que o preset foi feito.
        for index in old.event.photos.indices {
            var values = ["Exposure2012": "+0.35", "LensProfileEnable": "1", "LensProfileSetup": "Custom"]
            values["LensProfileName"] = "Adobe (SIGMA 35mm F1.4 DG HSM A012, Canon)"
            old.event.photos[index].plan?.settings = DevelopSettings(values: values)
        }
        SidecarBatch.write(&old.event, profile: old.profile, options: .init(creatorTool: "PhotoEditor 0.9.0"))
        for index in old.event.photos.indices {
            let url = Sidecar.sidecarURL(for: old.folder.appendingPathComponent(old.event.photos[index].id))
            let text = try String(contentsOf: url, encoding: .utf8)
                .replacingOccurrences(of: "crs:LensProfileSetup=\"Auto\"", with: "crs:LensProfileSetup=\"Custom\"\n   crs:LensProfileName=\"Adobe (SIGMA 35mm F1.4 DG HSM A012, Canon)\"")
            try text.write(to: url, atomically: true, encoding: .utf8)
            old.event.photos[index].written?.develop["LensProfileSetup"] = nil
            old.event.photos[index].written?.hash = ContentHash.hex(ContentHash.fnv1a64(Data(text.utf8)))
            old.event.photos[index].written?.appMarks = nil
            old.event.photos[index].writtenSidecarHash = old.event.photos[index].written?.hash
        }
        try old.write(to: stage)
        let model = await stage.open(), id = old.event.id
        // Uma delas você editou no Lightroom: essa não muda.
        try stage.editInLightroom("IMG_0001.CR2", of: id, ["Exposure2012": "+0.80"], rating: 1)
        let mine = try stage.text("IMG_0001.CR2", of: id), other = try stage.text("IMG_0002.CR2", of: id)
        model.selection = .session(id)
        _ = await model.loadPhotos(of: id)
        await model.checkLightroom(id)
        XCTAssertTrue(model.notices(for: model.session(id)!).contains(.presetLens(19)))
        XCTAssertEqual(try stage.text("IMG_0002.CR2", of: id), other, "abrir o evento não muda nada")

        model.fixPresetLens(id)
        await model.settleSidecars(id)
        let fixed = try Sidecar.parse(stage.text("IMG_0002.CR2", of: id)).settings
        XCTAssertEqual(fixed.values["LensProfileSetup"], "Auto")
        XCTAssertNil(fixed.values["LensProfileName"])
        XCTAssertEqual(fixed.values["Exposure2012"], "+0.35")
        XCTAssertEqual(try stage.text("IMG_0001.CR2", of: id), mine)
        await model.checkLightroom(id)
        XCTAssertFalse(model.notices(for: model.session(id)!).contains { $0.id == "presetLens" })
    }

    /// Nenhum aviso fica sem texto, e quem pede uma ação tem botão.
    func testEveryNoticeReadsWell() {
        let offer = CriterionOffer(remaining: 1204, toKeep: 1, toReject: 0)
        let all: [EventNotice] = [
            .openingLightroom, .reopeningLightroom(waitsForYou: false), .reopeningLightroom(waitsForYou: true), .stopped(left: 0), .stopped(left: 1204),
            .onCard, .criterion(offer), .reopenLightroom, .downloading(1), .onlyInCloud(1), .onlyInCloud(1204), .missingFiles([MissingFile(name: "a", reason: "b")]),
            .failed(1), .failed(2), .presetLens(1), .presetLens(2), .lightroomEdits(1), .lightroomEdits(3016),
            .lesson(EventLesson(id: UUID(), eventName: "Festa de Gala", profileName: "Igreja", reviews: 312)), .outdated(1), .outdated(2)
        ]
        for notice in all {
            XCTAssertTrue(notice.text.hasSuffix(".") || notice.text.hasSuffix("…"), notice.text)
            XCTAssertFalse(notice.symbol.isEmpty)
            XCTAssertFalse(notice.help.isEmpty)
            XCTAssertEqual(notice.action == nil, notice.isWorking, notice.text)
            XCTAssertFalse(notice.text.contains("1204") || notice.text.contains("3016"), notice.text)
        }
        // Este só informa: o app grava sozinho quando a pasta volta.
        let gone = EventNotice.folderGone(path: "/Volumes/Fotos/Festa")
        XCTAssertNil(gone.action)
        XCTAssertFalse(gone.isWorking)
        XCTAssertTrue(gone.help.contains("/Volumes/Fotos/Festa"))
        XCTAssertEqual(EventNotice.criterion(offer).text, "Pelo que você revisou, 1 das 1.204 fotos que faltam mudaria: 1 mantida.")
        XCTAssertEqual(EventNotice.onlyInCloud(1).text, "1 foto está só no iCloud, e o Lightroom espera o download para mostrar.")
        XCTAssertEqual(EventNotice.lightroomEdits(3016).text, "Você editou 3.016 fotos no Lightroom. O app pode aprender com elas.")
    }
}
