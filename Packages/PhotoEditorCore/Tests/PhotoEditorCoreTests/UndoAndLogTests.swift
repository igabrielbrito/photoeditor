import Foundation
import XCTest
@testable import PhotoEditorCore

private extension UndoHistory {
    /// Desfaz na hora: `apply` aplica o passo e devolve o contrário dele.
    @discardableResult
    mutating func undo(_ apply: (Step) -> Change?) -> Step? {
        guard let step = next else { return nil }
        undid(step, inverse: apply(step))
        return step
    }

    mutating func redo(_ apply: (Step) -> Change?) {
        guard let step = nextRedo else { return }
        redid(step, inverse: apply(step))
    }
}

final class UndoTests: XCTestCase {
    private func event() -> ImportSession {
        let photos = (1...6).map { index -> SessionPhoto in
            var photo = SessionPhoto(id: "IMG_\(index).CR2", analysis: Fixtures.photo("IMG_\(index).CR2"), decision: CullDecision(verdict: index % 2 == 0 ? .reject : .keep, rejectReasons: index % 2 == 0 ? [.blurry] : [], score: 0.5), plan: EditPlan(presetID: "a", settings: DevelopSettings(values: ["Exposure2012": "+0.10"]), source: .preset))
            photo.recordWritten(WrittenSidecar(develop: [:], rating: 1, label: nil, keywords: [], hash: "h\(index)"))
            return photo
        }
        return ImportSession(eventName: "Culto", folderPath: "/tmp/culto", profileID: UUID(), eventDate: Date(), photos: photos)
    }

    func testUndoAndRedoWalkInOrder() {
        var value = 0
        var history = UndoHistory<Int>()
        func set(_ new: Int) {
            history.record(.init(name: "Mudar para \(new)", change: value))
            value = new
        }
        func swap(_ step: UndoHistory<Int>.Step) -> Int? {
            defer { value = step.change }
            return value
        }
        set(1); set(2); set(3)
        XCTAssertEqual(history.undoName, "Mudar para 3")
        XCTAssertEqual(history.undo(swap)?.name, "Mudar para 3")
        XCTAssertEqual(value, 2)
        history.undo(swap)
        XCTAssertEqual(value, 1)
        XCTAssertEqual(history.redoName, "Mudar para 2")
        history.redo(swap)
        XCTAssertEqual(value, 2)
        // Uma ação nova apaga o que dava para refazer.
        set(9)
        XCTAssertNil(history.redoName)
        history.undo(swap); history.undo(swap); history.undo(swap)
        XCTAssertEqual(value, 0)
        XCTAssertFalse(history.canUndo)
        XCTAssertNil(history.undo(swap))
    }

    /// Desfazer um ajuste leva um instante, e você já decidiu outra foto.
    func testSomethingNewWhileUndoing() throws {
        var history = UndoHistory<Int>()
        history.record(.init(name: "um", change: 1))
        history.record(.init(name: "dois", change: 2))
        let step = try XCTUnwrap(history.next)
        history.record(.init(name: "três", change: 3))
        history.undid(step, inverse: -2)
        XCTAssertFalse(history.canRedo)
        XCTAssertEqual(history.undoName, "três")
        history.undo { -$0.change }
        XCTAssertEqual(history.undoName, "um", "o que já foi desfeito não aparece de novo")

        // Refazendo: o passo volta a poder ser desfeito.
        let again = try XCTUnwrap(history.nextRedo)
        history.record(.init(name: "quatro", change: 4))
        history.redid(again, inverse: 3)
        XCTAssertFalse(history.canRedo)
        XCTAssertEqual(history.undoName, "três")
        history.undo { -$0.change }
        XCTAssertEqual(history.undoName, "quatro")
    }

    func testHistoryHasALimitButKeepsTheLastStep() {
        var history = UndoHistory<Int>(maximumSteps: 5, maximumWeight: 100)
        for index in 0..<20 { history.record(.init(name: "\(index)", change: index)) }
        var count = 0
        while history.undo({ $0.change }) != nil { count += 1 }
        XCTAssertEqual(count, 5)
        history.record(.init(name: "leve", weight: 1, change: 0))
        history.record(.init(name: "evento inteiro", weight: 3_000, change: 0))
        XCTAssertEqual(history.undoName, "evento inteiro")
        history.undo { $0.change }
        XCTAssertFalse(history.canUndo)
    }

    func testAnalyzingAgainForgetsOnlyThatEvent() {
        let one = UUID(), two = UUID()
        var history = UndoHistory<Int>()
        history.record(.init(name: "um", event: one, change: 1))
        history.record(.init(name: "dois", event: two, change: 2))
        history.record(.init(name: "perfil", change: 3))
        history.forget(event: two)
        XCTAssertEqual(history.undoName, "perfil")
        history.undo { $0.change }
        XCTAssertEqual(history.undoName, "um")
    }

    func testStepsOfTheSamePanelBecomeOne() {
        let panel = UUID(), other = UUID()
        var event = event()
        let choices = EventChoices(event), original = event.photos
        var history = UndoHistory<EventVersion>()
        func adjust(_ ids: Set<String>, group: UUID) {
            let before = EventVersion(choices: EventChoices(event), photos: event.editPhotos(ids) { $0.decision?.score += 0.1 })
            event.intensity = event.intensity == .natural ? .balanced : .natural
            history.record(.init(name: "Ajustar Seleção", event: event.id, weight: before.photos.count, group: group, change: before)) {
                let both = $0.merged(with: $1)
                return (both, weight: both.photos.count)
            }
        }
        adjust(["IMG_1.CR2", "IMG_2.CR2"], group: panel)
        adjust(["IMG_2.CR2", "IMG_3.CR2"], group: panel)
        XCTAssertEqual(history.next?.weight, 3)
        let middle = event
        adjust(["IMG_3.CR2"], group: other)
        let last = event
        history.undo { event.apply($0.change) }
        XCTAssertEqual(event.photos, middle.photos)
        history.undo { event.apply($0.change) }
        XCTAssertEqual(event.photos, original, "um ⌘Z desfaz tudo o que foi feito no painel")
        XCTAssertEqual(EventChoices(event), choices)
        XCTAssertFalse(history.canUndo)
        history.redo { event.apply($0.change) }
        history.redo { event.apply($0.change) }
        XCTAssertEqual(event.photos, last.photos)
        XCTAssertEqual(event.intensity, last.intensity)
    }

    func testAdjustmentsGoBackButYourDecisionsAndTheFileRecordStay() {
        var event = event()
        let before = event.photos
        event.merge(decided: before.prefix(2).map { photo in
            var photo = photo
            photo.decision = CullDecision(verdict: .reject, rejectReasons: [.blurry])
            photo.plan?.settings.values["Exposure2012"] = "+0.90"
            return photo
        })
        let changed = event.versions(changedSince: before)
        XCTAssertEqual(changed.map(\.id), ["IMG_1.CR2", "IMG_2.CR2"])
        // Depois do ajuste, você decidiu uma foto e o XMP dela foi gravado.
        event.editPhotos(["IMG_1.CR2"]) {
            $0.override = .keep
            $0.recordWritten(WrittenSidecar(develop: [:], rating: 1, label: nil, keywords: [], hash: "novo"))
        }
        let redo = event.restore(changed)
        XCTAssertEqual(event.photos[0].decision, before[0].decision)
        XCTAssertEqual(event.photos[0].plan, before[0].plan)
        XCTAssertEqual(event.photos[0].override, .keep, "a sua decisão tem o próprio passo")
        XCTAssertEqual(event.photos[0].written?.hash, "novo", "o app precisa saber o que está no disco")
        event.restore(redo)
        XCTAssertEqual(event.photos[0].decision?.rejectReasons, [.blurry])
        XCTAssertEqual(event.photos[1].verdict, .reject)
    }

    func testYourDecisionsGoBack() {
        var event = event()
        let old = event.editPhotos(["IMG_1.CR2", "IMG_2.CR2"]) { $0.override = .reject }.map(PhotoDecision.init)
        XCTAssertEqual(event.summary.reviewed, 2)
        // A análise de outro cartão refez a seleção enquanto isso: ela fica.
        event.merge(decided: event.photos.map { photo in
            var photo = photo
            photo.decision = CullDecision(verdict: .keep, score: 0.9)
            return photo
        })
        let versions = Dictionary(uniqueKeysWithValues: old.map { ($0.id, $0) })
        event.editPhotos(Set(versions.keys)) { versions[$0.id]?.apply(to: &$0) }
        XCTAssertEqual(event.summary.reviewed, 0)
        XCTAssertEqual(event.photos[0].decision?.score, 0.9)
    }

    func testFilesThatCameBackKeepWhatTheAppKnewAboutThem() {
        var event = event()
        event.editPhotos(["IMG_1.CR2"]) { $0.recordWritten(WrittenSidecar(develop: [:], rating: 1, label: nil, keywords: [], hash: "antes")) }
        let before = event.photos
        event.editPhotos(["IMG_1.CR2", "IMG_2.CR2"]) { $0.recordWritten(WrittenSidecar(develop: [:], rating: 1, label: nil, keywords: [], hash: "trocado")) }
        event.restoreSidecarRecords(of: ["IMG_1.CR2"], from: before)
        XCTAssertEqual(event.photos[0].written?.hash, "antes")
        XCTAssertEqual(event.photos[0].writtenSidecarHash, "antes")
        XCTAssertEqual(event.photos[1].written?.hash, "trocado")
    }

    func testChangingTheProfileOfAnEventGoesBack() {
        var event = event()
        let choices = EventChoices(event), before = event.photos
        event.profileID = UUID()
        event.intensity = .natural
        event.cullingOverride = CullingSettings(enabled: false)
        event.output = OutputSettings(keptRating: 3)
        event.merge(decided: event.photos.map { photo in
            var photo = photo
            photo.plan?.settings.values["Exposure2012"] = "+0.90"
            return photo
        })
        let changed = event.versions(changedSince: before)
        XCTAssertEqual(changed.count, 6)
        let now = EventChoices(event)
        event.restore(choices)
        let redo = event.restore(changed)
        XCTAssertEqual(EventChoices(event), choices)
        XCTAssertEqual(event.photos, before)
        event.restore(now)
        event.restore(redo)
        XCTAssertEqual(event.intensity, .natural)
        XCTAssertEqual(event.photos[0].plan?.settings.values["Exposure2012"], "+0.90")
    }
}

final class ActivityLogTests: XCTestCase {
    func testLinesGoToDiskAndOldFilesRotate() throws {
        let folder = try Fixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = ActivityLog(folder: folder.appendingPathComponent("Registro"), maximumBytes: 2_000, maximumFiles: 3)
        for index in 0..<200 { log.write("análise: linha \(index)\ncontinua") }
        let files = log.files
        XCTAssertEqual(files.map(\.lastPathComponent), ["registro.log", "registro.1.log", "registro.2.log"])
        let newest = try String(contentsOf: files[0], encoding: .utf8)
        XCTAssertTrue(newest.hasSuffix("análise: linha 199 continua\n"))
        for file in files { XCTAssertLessThanOrEqual(try Data(contentsOf: file).count, 2_000) }
        // Continua no mesmo arquivo depois de reabrir o app.
        let again = ActivityLog(folder: folder.appendingPathComponent("Registro"), maximumBytes: 1_000_000, maximumFiles: 3)
        again.write("app aberto")
        again.flush()
        XCTAssertTrue(try String(contentsOf: files[0], encoding: .utf8).hasPrefix(newest))
    }

    func testAFolderThatCannotBeWrittenIsIgnored() {
        let log = ActivityLog(folder: URL(fileURLWithPath: "/proc/nao-existe"))
        log.write("nada")
        log.flush()
        XCTAssertTrue(log.files.isEmpty)
    }
}
