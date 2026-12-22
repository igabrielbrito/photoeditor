import Foundation
import XCTest
@testable import PhotoEditorCore

/// Eventos no disco: gravados em pedaços, sem perder nada quando algo estraga.
final class SessionStoreTests: XCTestCase {
    private var root: URL!
    private var sessions: URL { root.appendingPathComponent("Sessions") }
    private var safety: DataSafety!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("store-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        safety = DataSafety(root: root)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func store() -> SessionStore { SessionStore(root: sessions, safety: safety) }

    private let look = XMPNode("crs:ToneCurvePV2012", children: [XMPNode("rdf:Seq", children: [XMPNode("rdf:li", text: "0, 0"), XMPNode("rdf:li", text: "255, 255")])])

    private func event(_ count: Int, analyzed: Bool = true) -> ImportSession {
        var photos: [SessionPhoto] = []
        for index in 0..<count {
            let id = String(format: "IMG_%04d.CR3", index)
            guard analyzed else { photos.append(SessionPhoto(id: id)); continue }
            var analysis = Fixtures.photo(id, date: Date(timeIntervalSinceReferenceDate: 820_000_000 + Double(index) * 0.137), camera: index % 3 == 0 ? "Canon EOS 6D" : "Canon EOS 5D Mark III", print: (0..<32).map { Float($0 * index) * 0.001 })
            analysis.cameraSerial = index % 3 == 0 ? "111" : "222"
            var values = Dictionary(uniqueKeysWithValues: (0..<60).map { ("Setting\($0)", "+\($0)") })
            values["Exposure2012"] = String(format: "+%.2f", Double(index % 7) / 10)
            var gray = values
            gray["ConvertToGrayscale"] = "True"
            gray["Setting3"] = nil
            var plan = EditPlan(presetID: "p", settings: DevelopSettings(values: values, elements: [look]), source: .preset, referenceFiles: ["A.CR2"], notes: [.protectedBlacks])
            plan.alternatives = [EditAlternative(reason: .backstage, presetID: "q", settings: DevelopSettings(values: gray, elements: [look]), confidence: 0.4)]
            let reject = index % 4 == 0
            var photo = SessionPhoto(id: id, analysis: analysis, decision: CullDecision(verdict: reject ? .reject : .keep, rejectReasons: reject ? [.blurry] : [], score: Double(index) / Double(count)), plan: plan)
            photo.recordWritten(WrittenSidecar(develop: values, rating: 1, label: nil, keywords: [], hash: "h\(index)"))
            photos.append(photo)
        }
        return ImportSession(eventName: "Festa", folderPath: "/tmp/festa", profileID: UUID(), eventDate: Date(timeIntervalSinceReferenceDate: 820_000_000), status: .ready, photos: photos)
    }

    private func files(_ id: UUID, _ folder: String) -> [String: Date] {
        let url = sessions.appendingPathComponent(id.uuidString).appendingPathComponent(folder)
        let items = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []
        var result: [String: Date] = [:]
        for item in items { result[item.lastPathComponent] = (try? FileManager.default.attributesOfItem(atPath: item.path)[.modificationDate] as? Date) ?? .distantPast }
        return result
    }

    private func content(_ id: UUID, _ path: String) -> Data? {
        try? Data(contentsOf: sessions.appendingPathComponent(id.uuidString).appendingPathComponent(path))
    }

    func testEverythingComesBackAsItWas() throws {
        var event = event(130)
        event.photos[3].override = .keep
        event.photos[4].override = .reject
        event.photos[4].reviewedInBulk = true
        event.photos[5].preferredVersion = .backstage
        event.photos[6].error = "não leu"
        event.photos[7].analysis = nil
        event.photos[8].needsAnalysis = true
        event.photos[9].alternativeFile = "IMG_0009-PB.CR3"
        event.photos[9].alternativeWritten = WrittenSidecar(develop: ["ConvertToGrayscale": "True"], rating: nil, label: nil, keywords: [], hash: "x")
        event.intensity = .natural
        event.output = OutputSettings(keptRating: 2)
        event.profileSnapshot = Profile(name: "Cultos")
        event.missingFiles = [MissingFile(name: "IMG_9999.CR3", reason: "arquivo com defeito no cartão")]
        event.pending = PendingWork(selects: true, writes: true, attempts: 1)
        event.refreshSummary()
        try store().save(event)

        let loaded = try XCTUnwrap(store().load(event.id))
        XCTAssertEqual(loaded.photos, event.photos)
        XCTAssertEqual(loaded, event)
        XCTAssertEqual(loaded.photos[1].analysis?.captureDate, event.photos[1].analysis?.captureDate, "a fração de segundo volta igual")
        XCTAssertTrue(safety.takeProblems().isEmpty)
    }

    /// O que faltava terminar aparece já na lista, e some quando termina.
    func testUnfinishedWorkIsKept() throws {
        var event = event(3)
        try store().save(event)
        XCTAssertNil(try XCTUnwrap(store().load(event.id)).pending)
        event.pending = PendingWork(edits: true)
        try store().save(event)
        XCTAssertEqual(store().loadIndex().first?.pending, PendingWork(edits: true))
        event.pending = nil
        try store().save(event)
        XCTAssertNil(store().loadIndex().first?.pending)
        // De uma versão que não conhecia tudo.
        let old = try JSONDecoder().decode(PendingWork.self, from: Data(#"{"edits":true}"#.utf8))
        XCTAssertEqual(old, PendingWork(edits: true))
        XCTAssertTrue(try JSONDecoder().decode(PendingWork.self, from: Data("{}".utf8)).isEmpty)
    }

    func testTheListOpensWithoutReadingThePhotos() throws {
        let event = event(60)
        try store().save(event)
        // Sem os arquivos das fotos, a lista continua igual.
        try FileManager.default.removeItem(at: sessions.appendingPathComponent(event.id.uuidString).appendingPathComponent("analysis"))
        try FileManager.default.removeItem(at: sessions.appendingPathComponent(event.id.uuidString).appendingPathComponent("work"))
        let light = try XCTUnwrap(store().loadIndex().first)
        XCTAssertFalse(light.isLoaded)
        XCTAssertTrue(light.photos.isEmpty)
        XCTAssertEqual(light.eventName, "Festa")
        XCTAssertEqual(light.summary, EventSummary(event.photos))
        XCTAssertEqual(light.summary.kept, 45)
        XCTAssertEqual(light.summary.rejected, 15)
        XCTAssertEqual(light.count(of: .blurry), 15)
        XCTAssertEqual(light.summary.cameras.map(\.count), [40, 20])
        XCTAssertEqual(light.summary.cover, "IMG_0059.CR3")
    }

    func testADecisionRewritesOnlyWhatChanged() throws {
        var event = event(200)
        let store = store()
        try store.save(event)
        let analysis = files(event.id, "analysis")
        let work = files(event.id, "work")
        XCTAssertEqual(analysis.count, 4)
        XCTAssertEqual(work.count, 4)
        Thread.sleep(forTimeInterval: 0.02)

        // Decidir: só o arquivo pequeno das escolhas.
        event.photos[120].override = .reject
        try store.save(event)
        XCTAssertEqual(files(event.id, "analysis"), analysis)
        XCTAssertEqual(files(event.id, "work"), work)

        // O XMP foi gravado: só o pedaço da foto.
        event.photos[120].recordWritten(WrittenSidecar(develop: [:], rating: -1, label: nil, keywords: [], hash: "novo"))
        try store.save(event)
        XCTAssertEqual(files(event.id, "analysis"), analysis)
        XCTAssertEqual(files(event.id, "work").filter { work[$0.key] != $0.value }.map(\.key), ["0003.json"])
        XCTAssertEqual(self.store().load(event.id)?.photos, event.photos)

        // Nada mudou: nada é gravado.
        let header = sessions.appendingPathComponent(event.id.uuidString).appendingPathComponent("event.json")
        let before = try FileManager.default.attributesOfItem(atPath: header.path)[.modificationDate] as? Date
        Thread.sleep(forTimeInterval: 0.02)
        try store.save(event)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: header.path)[.modificationDate] as? Date, before)
    }

    func testAnalysisIsSavedLittleByLittle() throws {
        let complete = event(120)
        var event = event(120, analyzed: false)
        event.id = complete.id
        event.status = .analyzing
        let store = store()
        try store.save(event)
        for done in [50, 100] {
            for index in 0..<done { event.photos[index].analysis = complete.photos[index].analysis }
            try store.save(event)
        }
        // O app caiu aqui.
        let recovered = try XCTUnwrap(self.store().load(event.id))
        XCTAssertEqual(recovered.photos.filter { $0.analysis != nil }.count, 100)
        XCTAssertEqual(recovered.summary.waiting, 20)
        XCTAssertEqual(recovered.photos.map(\.id), complete.photos.map(\.id))
        XCTAssertEqual(files(event.id, "analysis").count, 2)
    }

    func testAnalyzingAgainReplacesTheOldFiles() throws {
        var event = event(100)
        let store = store()
        try store.save(event)
        XCTAssertEqual(files(event.id, "analysis").keys.sorted(), ["0001.json", "0002.json"])
        // Metade do primeiro arquivo muda: ele ainda fica.
        for index in 0..<20 { event.photos[index].analysis?.sharpness = 999 }
        try store.save(event)
        XCTAssertEqual(files(event.id, "analysis").keys.sorted(), ["0001.json", "0002.json", "0003.json"])
        XCTAssertEqual(self.store().load(event.id)?.photos, event.photos)
        // Tudo muda: sobram só os novos.
        for index in 0..<100 { event.photos[index].analysis?.sharpness = 5 }
        try store.save(event)
        XCTAssertEqual(files(event.id, "analysis").keys.sorted(), ["0004.json", "0005.json"])
        XCTAssertEqual(self.store().load(event.id)?.photos, event.photos)
    }

    func testRemovedAnalysisAndPhotosDoNotComeBack() throws {
        var event = event(110)
        let store = store()
        try store.save(event)
        event.photos[10].analysis = nil
        event.photos.removeSubrange(60..<70)
        event.photos.append(SessionPhoto(id: "NOVA.CR3"))
        try store.save(event)
        let loaded = try XCTUnwrap(self.store().load(event.id))
        XCTAssertEqual(loaded.photos, event.photos)
        XCTAssertNil(loaded.photos[10].analysis)
    }

    func testABrokenAnalysisFileCostsOnlyItsPhotos() throws {
        let event = event(150)
        try store().save(event)
        let file = sessions.appendingPathComponent(event.id.uuidString).appendingPathComponent("analysis/0002.json")
        let data = try Data(contentsOf: file)
        try data.prefix(data.count / 2).write(to: file)

        let store = store()
        let loaded = try XCTUnwrap(store.load(event.id))
        XCTAssertEqual(loaded.photos.map(\.id), event.photos.map(\.id))
        let analyzed = loaded.photos.filter { $0.analysis != nil }.count
        XCTAssertGreaterThan(analyzed, 115, "metade do arquivo ainda é aproveitada")
        XCTAssertLessThan(analyzed, 150)
        XCTAssertEqual(loaded.photos.filter { $0.plan == nil }.count, 0)
        let problem = try XCTUnwrap(safety.takeProblems().first)
        XCTAssertEqual(problem.what, "Fotos do evento Festa")
        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(problem.keptAt).path))

        // Salvar grava de novo o que foi aproveitado.
        try store.save(loaded)
        XCTAssertEqual(self.store().load(event.id)?.photos, loaded.photos)
        XCTAssertTrue(safety.takeProblems().isEmpty)
    }

    func testBrokenWorkKeepsAnalysisAndChoices() throws {
        var event = event(60)
        event.photos[2].override = .reject
        try store().save(event)
        let file = sessions.appendingPathComponent(event.id.uuidString).appendingPathComponent("work/0001.json")
        try Data("{lixo".utf8).write(to: file)
        let store = store()
        let loaded = try XCTUnwrap(store.load(event.id))
        XCTAssertEqual(loaded.photos.filter { $0.analysis != nil }.count, 60)
        XCTAssertEqual(loaded.photos[2].override, .reject)
        XCTAssertNil(loaded.photos[2].plan)
        XCTAssertNil(loaded.photos[2].written, "sem o registro, o XMP da foto fica protegido")
        XCTAssertNotNil(loaded.photos[55].plan)
        XCTAssertEqual(safety.takeProblems().count, 1)
        try store.save(loaded)
        XCTAssertEqual(self.store().load(event.id)?.photos, loaded.photos)
    }

    func testBrokenChoicesUseThePreviousFile() throws {
        var event = event(20)
        let store = store()
        event.photos[1].override = .reject
        try store.save(event)
        event.photos[2].override = .reject
        try store.save(event)
        try Data("[".utf8).write(to: sessions.appendingPathComponent(event.id.uuidString).appendingPathComponent("choices.json"))
        let loaded = try XCTUnwrap(self.store().load(event.id))
        XCTAssertEqual(loaded.photos[1].override, .reject)
        XCTAssertNil(loaded.photos[2].override)
        XCTAssertEqual(safety.takeProblems().first?.what, "Escolhas do evento Festa")
    }

    func testABrokenHeaderUsesThePreviousOne() throws {
        var event = event(5)
        let store = store()
        try store.save(event)
        event.eventName = "Festa de Gala"
        try store.save(event)
        try Data().write(to: sessions.appendingPathComponent(event.id.uuidString).appendingPathComponent("event.json"))
        XCTAssertEqual(self.store().loadIndex().first?.eventName, "Festa")
        XCTAssertEqual(safety.takeProblems().first?.what, "Evento Festa")
        XCTAssertEqual(self.store().load(event.id)?.photos.count, 5)
    }

    func testSavingALightEventKeepsThePhotos() throws {
        let event = event(30)
        let store = store()
        try store.save(event)
        store.forget(event.id)
        var light = try XCTUnwrap(store.loadIndex().first)
        light.eventName = "Outro nome"
        try store.save(light)
        let loaded = try XCTUnwrap(self.store().load(event.id))
        XCTAssertEqual(loaded.eventName, "Outro nome")
        XCTAssertEqual(loaded.photos, event.photos)
    }

    func testOldEventsAreConvertedAndTheOriginalIsKept() throws {
        // Como a 0.10 gravava: um arquivo só, datas em texto e impressão por extenso.
        var event = event(75)
        for index in event.photos.indices {
            event.photos[index].analysis?.captureDate = Date(timeIntervalSince1970: 1_796_000_000 + Double(index))
        }
        event.photos[3].override = .keep
        let old = JSONEncoder()
        old.dateEncodingStrategy = .iso8601
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: old.encode(event)) as? [String: Any])
        var photos = try XCTUnwrap(object["photos"] as? [[String: Any]])
        for index in photos.indices {
            var analysis = try XCTUnwrap(photos[index]["analysis"] as? [String: Any])
            analysis["featurePrint"] = event.photos[index].analysis?.featurePrint?.map { Double($0) }
            photos[index]["analysis"] = analysis
        }
        object["photos"] = photos
        object["summary"] = nil
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        let file = sessions.appendingPathComponent("\(event.id.uuidString).json")
        try JSONSerialization.data(withJSONObject: object).write(to: file)

        let store = store()
        XCTAssertTrue(store.loadIndex().isEmpty)
        XCTAssertEqual(store.legacyEvents(), [event.id])
        let backup = root.appendingPathComponent("Backups/antes/Sessions")
        let light = try XCTUnwrap(store.convertLegacy(event.id, backup: backup) { $0.output = OutputSettings(keptRating: 2) })
        XCTAssertEqual(light.summary.kept, event.summary.kept)
        XCTAssertTrue(store.legacyEvents().isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: backup.appendingPathComponent(file.lastPathComponent).path))
        let loaded = try XCTUnwrap(store.load(event.id))
        XCTAssertEqual(loaded.photos.count, 75)
        XCTAssertEqual(loaded.photos[3].override, .keep)
        XCTAssertEqual(loaded.photos[10].analysis?.captureDate, event.photos[10].analysis?.captureDate)
        XCTAssertEqual(loaded.photos[10].plan, event.photos[10].plan)
        XCTAssertEqual(loaded.photos[10].analysis?.featurePrint?.count, 32)
        XCTAssertEqual(loaded.output?.keptRating, 2)
    }

    func testAnUnreadableOldEventIsSetAside() throws {
        let id = UUID()
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        try Data("{\"id\":".utf8).write(to: sessions.appendingPathComponent("\(id.uuidString).json"))
        XCTAssertNil(store().convertLegacy(id, backup: root.appendingPathComponent("b")))
        let problem = try XCTUnwrap(safety.takeProblems().first)
        XCTAssertNotNil(problem.keptAt)
        XCTAssertTrue(store().legacyEvents().isEmpty)
    }

    func testRemovedEventsLeaveTheDisk() throws {
        let event = event(3)
        let store = store()
        try store.save(event)
        try store.delete(event.id)
        XCTAssertNil(store.load(event.id))
        XCTAssertTrue(store.loadIndex().isEmpty)
    }

    func testRemovedEventCanComeBack() throws {
        let event = event(60)
        let store = store(), trash = root.appendingPathComponent("Removidos")
        try store.save(event)
        try store.delete(event.id, keepingIn: trash)
        XCTAssertNil(store.load(event.id))
        XCTAssertTrue(store.loadIndex().isEmpty)
        let back = try XCTUnwrap(store.restore(event.id, from: trash))
        XCTAssertFalse(back.isLoaded)
        XCTAssertEqual(back.eventName, event.eventName)
        XCTAssertEqual(store.load(event.id)?.photos, event.photos)
        XCTAssertNil(try store.restore(event.id, from: trash), "já voltou")
        // Removido de novo: fica a cópia mais nova.
        try store.delete(event.id, keepingIn: trash)
        XCTAssertEqual(try store.restore(event.id, from: trash)?.id, event.id)
    }

    /// Uma gravação que ainda estava na fila quando o evento saiu da lista.
    func testALateSaveDoesNotBringARemovedEventBack() throws {
        var event = event(3)
        let store = store(), trash = root.appendingPathComponent("Removidos")
        try store.save(event)
        try store.delete(event.id, keepingIn: trash)
        try store.save(event)
        XCTAssertTrue(store.loadIndex().isEmpty)
        XCTAssertNotNil(try store.restore(event.id, from: trash))
        // De volta, ele grava como sempre.
        event.eventName = "Outro nome"
        try store.save(event)
        XCTAssertEqual(store.loadIndex().map(\.eventName), ["Outro nome"])
    }

    func testPackedSettingsAreExactlyTheSame() {
        var table = SettingsTable()
        var all: [(DevelopSettings, PackedSettings)] = []
        var generator = SplitMix64(seed: 11)
        for index in 0..<200 {
            var values = Dictionary(uniqueKeysWithValues: (0..<40).map { ("K\($0)", "\(index % 5)-\($0)") })
            for _ in 0..<Int.random(in: 0...6, using: &generator) { values["K\(Int.random(in: 0..<40, using: &generator))"] = "\(Int.random(in: 0..<99, using: &generator))" }
            for _ in 0..<Int.random(in: 0...3, using: &generator) { values["K\(Int.random(in: 0..<40, using: &generator))"] = nil }
            if index % 9 == 0 { values["Extra\(index)"] = "1" }
            let settings = DevelopSettings(values: values, elements: index % 2 == 0 ? [look] : [])
            all.append((settings, table.pack(settings)))
        }
        for (settings, packed) in all { XCTAssertEqual(table.unpack(packed), settings) }
        XCTAssertLessThan(table.bases.count, 30)
        XCTAssertEqual(table.elements.count, 1)
    }
}
