@testable import PhotoEditorCore
import PhotoEditorModel
import XCTest

final class PhotoNotesTests: XCTestCase {
    private func photo(_ decision: CullDecision, override: Verdict? = nil) -> SessionPhoto {
        SessionPhoto(id: "IMG_4200.CR2", analysis: PhotoAnalysis(id: "IMG_4200.CR2", sharpness: 100, exposure: ExposureStats(meanLuma: 0.4, highlightClip: 0, shadowClip: 0)), decision: decision, override: override)
    }

    func testRejectedPhotoSaysWhy() {
        let rejected = photo(CullDecision(verdict: .reject, rejectReasons: [.missedFocus, .eyesClosed]))
        XCTAssertEqual(rejected.note, "Foco no fundo")
        XCTAssertEqual(rejected.reasonText, "Foco no fundo e olhos fechados")
        XCTAssertEqual(rejected.decisionText, "Do app")
        XCTAssertEqual(rejected.verdictText, "Rejeitada pelo app")
        XCTAssertEqual(rejected.spokenDescription, "IMG_4200, rejeitada, foco no fundo e olhos fechados")
    }

    func testYourDecisionIsLocked() {
        let doubt = CullDecision(verdict: .reject, rejectReasons: [.blurry])
        let kept = photo(doubt, override: .keep)
        XCTAssertNil(kept.note, "você manteve: a dúvida do app sai da grade")
        XCTAssertEqual(kept.reasonText, "Desfocada", "mas continua no painel")
        XCTAssertEqual(kept.decisionText, "Sua, travada")
        XCTAssertEqual(kept.verdictText, "Mantida por você")
        XCTAssertEqual(kept.spokenDescription, "IMG_4200, mantida, desfocada, revisada por você")

        let rejected = photo(CullDecision(verdict: .keep), override: .reject)
        XCTAssertNil(rejected.note)
        XCTAssertEqual(rejected.reasonText, "Escolha sua")

        var bulk = photo(CullDecision(verdict: .keep), override: .keep)
        bulk.reviewedInBulk = true
        XCTAssertEqual(bulk.decisionText, "Do app, travada")
        XCTAssertEqual(bulk.verdictText, "Mantida pelo app", "você só tirou da fila")
        XCTAssertEqual(bulk.spokenDescription, "IMG_4200, mantida, revisada em conjunto")
    }

    func testKeptPhotos() {
        XCTAssertNil(photo(CullDecision(verdict: .keep)).note)
        XCTAssertNil(photo(CullDecision(verdict: .keep)).reasonText)
        XCTAssertEqual(photo(CullDecision(verdict: .keep, isHighlight: true)).note, "Destaque")
        XCTAssertEqual(photo(CullDecision(verdict: .keep, flags: [.croppedFace])).note, "Rosto cortado")
        XCTAssertEqual(photo(CullDecision(verdict: .keep, isSequencePick: true)).reasonText, "Melhor da sequência")
        var learned = CullDecision(verdict: .keep)
        learned.ruleVerdict = .reject
        XCTAssertEqual(photo(learned).decisionText, "Do app, pelo seu critério")
    }

    func testPhotosThatDidNotOpen() {
        var broken = SessionPhoto(id: "IMG_1.CR3")
        XCTAssertEqual(broken.spokenDescription, "IMG_1, esperando a análise")
        broken.analysis = PhotoAnalysis(id: "IMG_1.CR3", sharpness: 100, exposure: ExposureStats(meanLuma: 0.4, highlightClip: 0, shadowClip: 0))
        XCTAssertEqual(broken.spokenDescription, "IMG_1, esperando a seleção")
        XCTAssertEqual(broken.decisionText, "Ainda não escolhida")
        XCTAssertEqual(broken.verdictText, "Ainda não escolhida")
        XCTAssertNil(PhotoGroup([broken, broken]).verdict)
        XCTAssertEqual(PhotoGroup([broken]).kept, 0)
        broken.analysis = nil
        broken.error = "arquivo com defeito"
        XCTAssertEqual(broken.note, "Não abriu")
        XCTAssertEqual(broken.spokenDescription, "IMG_1, não abriu: arquivo com defeito")
    }

    func testEditInFewLines() {
        var settings = DevelopSettings.empty
        settings["Exposure2012"] = "+0.35"
        settings["Temperature"] = "4850"
        var photo = photo(CullDecision(verdict: .keep))
        XCTAssertEqual(photo.editFacts(presetName: nil), [])
        photo.plan = EditPlan(presetID: "p", settings: settings, source: .examples)
        XCTAssertEqual(photo.editFacts(presetName: "Palco Quente"), [
            PhotoFact("Preset", "Palco Quente"), PhotoFact("Luz", "+0,35 EV"), PhotoFact("Temperatura", "4.850 K")
        ])
        XCTAssertEqual(photo.editFacts(presetName: nil).first?.value, "Não está mais no perfil")
        settings["ConvertToGrayscale"] = "True"
        photo.plan = EditPlan(presetID: nil, settings: settings, source: .preset)
        XCTAssertEqual(photo.editFacts(presetName: nil).prefix(2), [PhotoFact("Preset", "Nenhum"), PhotoFact("Cor", "Preto e branco")])
    }

    func testCameraLine() {
        var photo = photo(CullDecision(verdict: .keep))
        XCTAssertNil(photo.cameraLine)
        photo.analysis?.shutterSeconds = 1.0 / 250
        photo.analysis?.aperture = 2.8
        photo.analysis?.iso = 3200
        photo.analysis?.focalLength = 135
        XCTAssertEqual(photo.cameraLine, "1/250 s · f/2,8 · ISO 3.200 · 135 mm")
        photo.analysis?.aperture = 4
        XCTAssertEqual(photo.cameraLine, "1/250 s · f/4 · ISO 3.200 · 135 mm")
    }

    func testGroups() {
        let kept = photo(CullDecision(verdict: .keep), override: .keep), rejected = photo(CullDecision(verdict: .reject))
        XCTAssertEqual(PhotoGroup([kept, kept]).verdict, .keep)
        XCTAssertEqual(PhotoGroup([rejected]).verdict, .reject)
        XCTAssertNil(PhotoGroup([kept, rejected]).verdict)
        XCTAssertNil(PhotoGroup([]).verdict)
        XCTAssertEqual(PhotoGroup([kept, rejected]).reviewed, 1)
    }

    /// Cada regra tem um nome só, e ele sai dos motivos que aparecem nas fotos.
    func testRulesUseTheNamesOfTheReasons() {
        XCTAssertEqual(SelectionRule.allCases.map(\.label), [
            "Desfocadas", "Foco no fundo", "Estouradas ou escuras", "Repetidas", "Olhos fechados", "Caretas", "Rostos cortados"
        ])
        let covered = Set(SelectionRule.allCases.flatMap(\.reasons))
        XCTAssertEqual(covered.union([.learned, .notChosen]), Set(CullReason.allCases), "todo motivo vem de uma regra (ou do seu critério, ou do tamanho da prévia)")
        var settings = CullingSettings()
        for rule in SelectionRule.allCases {
            settings[keyPath: rule.setting] = .ignore
            for reason in rule.reasons { XCTAssertEqual(settings.action(for: reason), .ignore, "\(reason)") }
        }
    }
}
