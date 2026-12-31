import Foundation
import XCTest
@testable import PhotoEditorCore

final class ReviewLearningTests: XCTestCase {
    private let session = UUID()

    private func item(_ id: Int, camera: String = "Canon EOS 6D", automatic: Verdict, chosen: Verdict, reasons: [CullReason] = [.missedFocus], focus: Double, threshold: Double = 0.40) -> CullFeedback {
        CullFeedback(sessionID: session, photoID: "IMG_\(id).CR2", camera: camera, automatic: automatic, chosen: chosen, reasons: automatic == .reject ? reasons : [], focus: focus, focusThreshold: threshold, date: Date(timeIntervalSince1970: Double(id)))
    }

    func testRescuedSoftCameraGetsMoreTolerant() {
        // Você salvou 6 fotos da 6D com o foco um pouco abaixo do limite, e
        // confirmou 2 que estavam bem fora.
        var feedback = (0..<6).map { item($0, automatic: .reject, chosen: .keep, focus: 0.40 - 0.02 - Double($0) * 0.01) }
        feedback.append(item(10, automatic: .reject, chosen: .reject, focus: 0.18))
        feedback.append(item(11, automatic: .reject, chosen: .reject, focus: 0.20))
        let result = CullingCalibration.compute(feedback)
        let offset = try? XCTUnwrap(result.focusOffsets["Canon EOS 6D"])
        XCTAssertNotNil(offset)
        // Tolerante o bastante para salvar todas, sem soltar as que você confirmou.
        XCTAssertLessThanOrEqual(offset ?? 0, -0.07)
        XCTAssertGreaterThan(offset ?? 0, -0.20 + 0.40 - 0.40)
        XCTAssertEqual(result.rescued, 6)
        XCTAssertTrue(result.lessons.contains { if case .focus = $0.kind { return true } else { return false } })
    }

    func testFewReviewsChangeNothing() {
        let feedback = (0..<2).map { item($0, automatic: .reject, chosen: .keep, focus: 0.35) }
        XCTAssertTrue(CullingCalibration.compute(feedback).focusOffsets.isEmpty)
    }

    func testCamerasAreLearnedSeparately() {
        var feedback = (0..<6).map { item($0, automatic: .reject, chosen: .keep, focus: 0.33) }
        feedback += (20..<26).map { item($0, camera: "Canon EOS 5D Mark III", automatic: .reject, chosen: .reject, focus: 0.33) }
        let result = CullingCalibration.compute(feedback)
        XCTAssertNotNil(result.focusOffsets["Canon EOS 6D"])
        XCTAssertNil(result.focusOffsets["Canon EOS 5D Mark III"])
    }

    func testOnlyTheLatestChoicePerPhotoCounts() {
        // Salvou e depois voltou atrás em todas: nada a aprender.
        var feedback = (0..<6).map { item($0, automatic: .reject, chosen: .keep, focus: 0.33) }
        feedback += (0..<6).map { index -> CullFeedback in
            var undo = item(index, automatic: .reject, chosen: .reject, focus: 0.33)
            undo.date = Date(timeIntervalSince1970: 1000 + Double(index))
            return undo
        }
        XCTAssertTrue(CullingCalibration.compute(feedback).focusOffsets.isEmpty)
    }

    func testRejectedKeepersNearTheLimitMakeItStricter() {
        let feedback = (0..<6).map { item($0, automatic: .keep, chosen: .reject, focus: 0.42 + Double($0) * 0.005) }
        let offset = CullingCalibration.compute(feedback).focusOffsets["Canon EOS 6D"]
        XCTAssertNotNil(offset)
        XCTAssertGreaterThan(offset ?? 0, 0)
        XCTAssertLessThanOrEqual(offset ?? 1, CullingCalibration.maxStricter)
    }

    func testOftenRescuedReasonIsReported() {
        let feedback = (0..<10).map { item($0, automatic: .reject, chosen: $0 < 8 ? .keep : .reject, reasons: [.badExpression], focus: 0.7) }
        let lessons = CullingCalibration.compute(feedback).lessons
        XCTAssertTrue(lessons.contains(.init(kind: .rescuedOften(reason: .badExpression, rescued: 8, total: 10))))
    }

    func testLearnedOffsetChangesTheDecisionAndIsRecorded() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        var photos: [PhotoAnalysis] = []
        for index in 0..<10 {
            let face = FaceInfo(bounds: NormalizedRect(x: 0.4, y: 0.3, width: 0.14, height: 0.2), captureQuality: 0.6, leftEyeOpenness: 0.3, rightEyeOpenness: 0.3, sharpness: 250, eyeFocus: index == 0 ? 0.33 : 0.5, faceFocus: index == 0 ? 0.33 : 0.5)
            photos.append(Fixtures.photo("P\(index).CR2", sharpness: 420, date: start.addingTimeInterval(Double(index) * 40), camera: "Canon EOS 6D", faces: [face]))
        }
        var settings = CullingSettings()
        XCTAssertEqual(CullingEngine.evaluate(photos, settings: settings)["P0.CR2"]?.rejectReasons, [.missedFocus])
        settings.learnedFocusOffsets["Canon EOS 6D"] = -0.10
        let decision = CullingEngine.evaluate(photos, settings: settings)["P0.CR2"]
        XCTAssertEqual(decision?.verdict, .keep)
        XCTAssertEqual(decision?.learnedFocusOffset ?? 0, -0.10, accuracy: 0.0001)
        XCTAssertEqual((decision?.baseFocusThreshold ?? 0) - (decision?.focusThreshold ?? 0), 0.10, accuracy: 0.0001)
    }

    func testOldSettingsDecodeWithoutOffsets() throws {
        let settings = try JSONDecoder().decode(CullingSettings.self, from: Data(#"{"rigor":"strict"}"#.utf8))
        XCTAssertTrue(settings.learnedFocusOffsets.isEmpty)
    }
}
