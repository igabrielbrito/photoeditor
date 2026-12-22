import XCTest
@testable import PhotoEditorCore

/// Imagens sintéticas para as medições novas.
enum Synthetic {
    /// Fundo escuro com um retângulo claro no meio (palco com canhão de luz).
    static func stage(width: Int = 120, height: Int = 80, background: UInt8 = 8, subject: UInt8 = 170, rect: NormalizedRect = NormalizedRect(x: 0.35, y: 0.2, width: 0.3, height: 0.6)) -> GrayImage {
        var pixels = [UInt8](repeating: background, count: width * height)
        for y in Int(rect.y * Double(height))..<Int(rect.maxY * Double(height)) {
            for x in Int(rect.x * Double(width))..<Int(rect.maxX * Double(width)) {
                // Textura leve para ter nitidez no assunto.
                pixels[y * width + x] = (x + y) % 2 == 0 ? subject : subject &- 30
            }
        }
        return GrayImage(width: width, height: height, pixels: pixels)
    }

    static func rgb(width: Int = 40, height: Int = 40, color: (UInt8, UInt8, UInt8)) -> RGBImage {
        var pixels: [UInt8] = []
        pixels.reserveCapacity(width * height * 3)
        for _ in 0..<(width * height) { pixels += [color.0, color.1, color.2] }
        return RGBImage(width: width, height: height, pixels: pixels)
    }

    /// Imagem neutra com um "rosto" de outra cor.
    static func face(width: Int = 60, height: Int = 60, background: (UInt8, UInt8, UInt8), skin: (UInt8, UInt8, UInt8), rect: NormalizedRect) -> RGBImage {
        var pixels: [UInt8] = []
        for y in 0..<height {
            for x in 0..<width {
                let inside = Double(x) / Double(width) >= rect.x && Double(x) / Double(width) < rect.maxX && Double(y) / Double(height) >= rect.y && Double(y) / Double(height) < rect.maxY
                let c = inside ? skin : background
                pixels += [c.0, c.1, c.2]
            }
        }
        return RGBImage(width: width, height: height, pixels: pixels)
    }

    static let stageSubject = SubjectStats(source: .person, coverage: 0.18, meanLuma: 0.55, p95Luma: 0.8, highlightClip: 0.0, faceLuma: 0.6, backgroundLuma: 0.04, backgroundShadowClip: 0.7, sharpness: 300, backgroundSharpness: 20)
}

final class SubjectAnalysisTests: XCTestCase {
    func testRegionAndMaskHelpers() {
        let image = Synthetic.stage()
        let mask = GrayImage.mask(width: 120, height: 80, rects: [NormalizedRect(x: 0.35, y: 0.2, width: 0.3, height: 0.6)])
        XCTAssertEqual(mask.coverage(), 0.18, accuracy: 0.02)
        let box = mask.boundingBox()!
        XCTAssertEqual(box.x, 0.35, accuracy: 0.02)
        XCTAssertEqual(box.width, 0.3, accuracy: 0.02)
        let inside = image.regionLuma(mask: mask)!
        let outside = image.regionLuma(mask: mask, inside: false)!
        XCTAssertGreaterThan(inside.mean, 0.5)
        XCTAssertLessThan(outside.mean, 0.05)
        XCTAssertEqual(outside.shadowClip, 0, accuracy: 0.001) // 8/255 não é "quase preto" (≤ 5)
        // Máscara menor é redimensionada sozinha.
        let small = mask.resampled(width: 30, height: 20)
        XCTAssertEqual(small.coverage(), 0.18, accuracy: 0.03)
        XCTAssertEqual(image.regionLuma(mask: small)!.mean, inside.mean, accuracy: 0.05)
        // Nitidez: assunto texturizado, fundo liso (só a borda do assunto aparece no fundo).
        let insideSharpness = image.laplacianVariance(mask: mask)!
        XCTAssertGreaterThan(insideSharpness, 1000)
        XCTAssertLessThan(image.laplacianVariance(mask: mask, inside: false)!, insideSharpness * 0.25)
    }

    func testStageSubjectIsLowKey() {
        let image = Synthetic.stage()
        let person = GrayImage.mask(width: 60, height: 40, rects: [NormalizedRect(x: 0.35, y: 0.2, width: 0.3, height: 0.6)])
        let stats = SubjectAnalyzer.analyze(.init(gray: image, personMask: person))
        XCTAssertEqual(stats.source, .person)
        XCTAssertGreaterThan(stats.meanLuma, 0.5)
        XCTAssertLessThan(stats.backgroundLuma, 0.05)
        XCTAssertTrue(stats.isLowKey)
        // A foto inteira é escura, mas o assunto não.
        XCTAssertLessThan(image.exposureStats().meanLuma, 0.2)
    }

    func testFacesAreUsedWhenThereIsNoPersonMask() {
        let image = Synthetic.stage()
        let face = FaceInfo(bounds: NormalizedRect(x: 0.42, y: 0.25, width: 0.16, height: 0.2))
        let stats = SubjectAnalyzer.analyze(.init(gray: image, faces: [face]))
        XCTAssertEqual(stats.source, .faces)
        XCTAssertNotNil(stats.faceLuma)
        XCTAssertGreaterThan(stats.keyLuma, 0.5)
    }

    func testCenterFallbackWithoutClues() {
        let flat = GrayImage(width: 40, height: 40, pixels: [UInt8](repeating: 120, count: 1600))
        let stats = SubjectAnalyzer.analyze(.init(gray: flat))
        XCTAssertEqual(stats.source, .center)
        XCTAssertEqual(stats.meanLuma, 120.0 / 255, accuracy: 0.01)
        XCTAssertFalse(stats.isLowKey)
    }
}

final class ColorAnalysisTests: XCTestCase {
    func testGrayHasNoColor() {
        let stats = ColorAnalyzer.analyze(Synthetic.rgb(color: (128, 128, 128)))
        XCTAssertEqual(stats.saturation, 0, accuracy: 0.001)
        XCTAssertTrue(stats.isNearlyMonochrome)
        XCTAssertEqual(stats.strangeColorScore, 0, accuracy: 0.001)
    }

    func testStrongBlueStageLightIsStrange() {
        let stats = ColorAnalyzer.analyze(Synthetic.rgb(color: (40, 30, 230)))
        XCTAssertGreaterThan(stats.strongColorFraction, 0.9)
        XCTAssertEqual(stats.dominantHue!, 245, accuracy: 10)
        XCTAssertGreaterThan(stats.strangeColorScore, 0.6)
    }

    func testSkinTone() {
        let rect = NormalizedRect(x: 0.3, y: 0.3, width: 0.4, height: 0.4)
        let normal = ColorAnalyzer.analyze(Synthetic.face(background: (90, 90, 90), skin: (200, 150, 120), rect: rect), faces: [rect])
        XCTAssertEqual(normal.skinHue!, 22, accuracy: 6)
        XCTAssertLessThan(normal.strangeColorScore, 0.2)

        let magenta = ColorAnalyzer.analyze(Synthetic.face(background: (90, 90, 90), skin: (190, 90, 200), rect: rect), faces: [rect])
        XCTAssertGreaterThan(magenta.skinHueDeviation!, 60)
        XCTAssertGreaterThan(magenta.strangeColorScore, 0.6)
    }

    func testAngularDistance() {
        XCTAssertEqual(ColorAnalyzer.angularDistance(350, 10), 20)
        XCTAssertEqual(ColorAnalyzer.angularDistance(90, 270), 180)
    }
}

final class SceneTests: XCTestCase {
    func testCameraAndTripodAreBackstage() {
        var photo = Fixtures.photo("A.CR2")
        photo.sceneLabels = [SceneLabel(identifier: "camera", confidence: 0.8), SceneLabel(identifier: "tripod", confidence: 0.5), SceneLabel(identifier: "people", confidence: 0.9)]
        photo.peopleCount = 1
        let scene = SceneClassifier.assess(photo)
        XCTAssertGreaterThan(scene.backstage, 0.55)
        XCTAssertEqual(scene.primary, .backstage)
        XCTAssertEqual(scene.equipment.prefix(2), ["camera", "tripod"])
    }

    func testSoundDeskAndComputer() {
        var photo = Fixtures.photo("A.CR2")
        photo.sceneLabels = [SceneLabel(identifier: "computer_monitor", confidence: 0.6), SceneLabel(identifier: "mixing_console", confidence: 0.5)]
        XCTAssertGreaterThan(SceneClassifier.assess(photo).backstage, 0.5)
    }

    func testConcertReducesBackstage() {
        var backstage = Fixtures.photo("A.CR2")
        backstage.sceneLabels = [SceneLabel(identifier: "camera", confidence: 0.6)]
        var concert = backstage
        concert.sceneLabels! += [SceneLabel(identifier: "concert", confidence: 0.9), SceneLabel(identifier: "stage", confidence: 0.8)]
        XCTAssertLessThan(SceneClassifier.assess(concert).backstage, SceneClassifier.assess(backstage).backstage)
        XCTAssertGreaterThan(SceneClassifier.assess(concert).stage, 0.9)
    }

    func testWorshipAndPortrait() {
        var photo = Fixtures.photo("A.CR2", faces: [FaceInfo(bounds: NormalizedRect(x: 0.3, y: 0.2, width: 0.25, height: 0.3))])
        photo.handsRaised = 2
        let scene = SceneClassifier.assess(photo)
        XCTAssertEqual(scene.worship, 0.9)
        XCTAssertTrue(scene.categories.contains(.portrait))
        XCTAssertTrue(scene.categories.contains(.worship))
    }

    func testNoLabelsNoBackstage() {
        XCTAssertEqual(SceneClassifier.assess(Fixtures.photo("A.CR2")).backstage, 0)
    }
}

final class ExpressionTests: XCTestCase {
    /// Boca com cantos em `cornerY` e lábios entre `top` e `bottom` (coordenadas do Vision, y para cima).
    private func lips(cornerY: Double, top: Double, bottom: Double, tilt: Double = 0) -> [NormalizedPoint] {
        [
            NormalizedPoint(x: 0.3, y: cornerY - tilt), NormalizedPoint(x: 0.4, y: top), NormalizedPoint(x: 0.5, y: top + 0.01),
            NormalizedPoint(x: 0.6, y: top), NormalizedPoint(x: 0.7, y: cornerY + tilt), NormalizedPoint(x: 0.6, y: bottom),
            NormalizedPoint(x: 0.5, y: bottom - 0.01), NormalizedPoint(x: 0.4, y: bottom)
        ]
    }

    func testSmileAndNeutral() {
        let neutral = FaceGeometry.mouth(outer: lips(cornerY: 0.25, top: 0.28, bottom: 0.22), inner: nil)!
        let smile = FaceGeometry.mouth(outer: lips(cornerY: 0.3, top: 0.29, bottom: 0.18), inner: nil)!
        XCTAssertLessThan(neutral.smile, 0.2)
        XCTAssertGreaterThan(smile.smile, 0.7)
        XCTAssertLessThan(neutral.asymmetry, 0.01)
    }

    func testCrookedMouthIgnoresHeadTilt() {
        let crooked = FaceGeometry.mouth(outer: lips(cornerY: 0.25, top: 0.28, bottom: 0.22, tilt: 0.04), inner: nil)!
        XCTAssertGreaterThan(crooked.asymmetry, 0.15)
        // Mesma inclinação nos olhos: é a cabeça inclinada, não a boca torta.
        let leftEye = [NormalizedPoint(x: 0.25, y: 0.66), NormalizedPoint(x: 0.35, y: 0.66)]
        let rightEye = [NormalizedPoint(x: 0.65, y: 0.74), NormalizedPoint(x: 0.75, y: 0.74)]
        let tilted = FaceGeometry.mouth(outer: lips(cornerY: 0.25, top: 0.28, bottom: 0.22, tilt: 0.04), inner: nil, leftEye: leftEye, rightEye: rightEye)!
        XCTAssertLessThan(tilted.asymmetry, 0.05)
    }

    func testMouthOpenness() {
        let inner = [NormalizedPoint(x: 0.4, y: 0.3), NormalizedPoint(x: 0.5, y: 0.31), NormalizedPoint(x: 0.6, y: 0.3), NormalizedPoint(x: 0.5, y: 0.19)]
        let open = FaceGeometry.mouth(outer: lips(cornerY: 0.25, top: 0.32, bottom: 0.15), inner: inner)!
        XCTAssertGreaterThan(open.openness, 0.25)
    }

    func testHalfBlinkWithLowQualityIsAwkward() {
        let thresholds = CullingThresholds.forRigor(.balanced)
        let halfBlink = FaceInfo(bounds: NormalizedRect(x: 0.4, y: 0.3, width: 0.15, height: 0.2), captureQuality: 0.3, leftEyeOpenness: 0.16, rightEyeOpenness: 0.15)
        let assessment = ExpressionScorer.assess(halfBlink, typicalOpenness: 0.3, thresholds: thresholds)
        XCTAssertTrue(assessment.halfBlink)
        XCTAssertTrue(assessment.isAwkward)

        let good = FaceInfo(bounds: halfBlink.bounds, captureQuality: 0.8, leftEyeOpenness: 0.3, rightEyeOpenness: 0.31, smile: 0.8)
        let goodAssessment = ExpressionScorer.assess(good, typicalOpenness: 0.3, thresholds: thresholds)
        XCTAssertFalse(goodAssessment.isAwkward)
        XCTAssertTrue(goodAssessment.smiling)
        XCTAssertGreaterThan(goodAssessment.score, assessment.score + 0.3)
    }

    func testTalkingCrookedMouthIsAwkward() {
        let face = FaceInfo(bounds: NormalizedRect(x: 0.4, y: 0.3, width: 0.15, height: 0.2), captureQuality: 0.4, leftEyeOpenness: 0.3, rightEyeOpenness: 0.3, smile: 0.1, mouthOpenness: 0.3, mouthAsymmetry: 0.2)
        XCTAssertTrue(ExpressionScorer.assess(face, typicalOpenness: nil, thresholds: .forRigor(.balanced)).awkwardMouth)
        // Rosto bem avaliado pelo macOS: boca um pouco torta não é careta.
        var good = face
        good.captureQuality = 0.75
        XCTAssertFalse(ExpressionScorer.assess(good, typicalOpenness: nil, thresholds: .forRigor(.balanced)).isAwkward)
        // De perfil não dá para julgar.
        var profile = face
        profile.yaw = 70
        XCTAssertFalse(ExpressionScorer.assess(profile, typicalOpenness: nil, thresholds: .forRigor(.balanced)).isAwkward)
    }
}

final class SmarterCullingTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_700_000_000)

    /// Evento com rostos nítidos em todas as fotos.
    private func faceEvent(count: Int = 12) -> [PhotoAnalysis] {
        (0..<count).map { index in
            let face = FaceInfo(bounds: NormalizedRect(x: 0.4, y: 0.3, width: 0.14, height: 0.2), captureQuality: 0.6, leftEyeOpenness: 0.3, rightEyeOpenness: 0.3, sharpness: 200 + Double(index * 5))
            return Fixtures.photo(String(format: "IMG_%04ld.CR2", index), sharpness: 400 + Double(index * 10), date: start.addingTimeInterval(Double(index) * 30), faces: [face])
        }
    }

    func testRejectsGrimace() {
        var photos = faceEvent()
        photos[4].faces[0].captureQuality = 0.3
        photos[4].faces[0].leftEyeOpenness = 0.16
        photos[4].faces[0].rightEyeOpenness = 0.16
        let decision = CullingEngine.evaluate(photos, settings: CullingSettings())["IMG_0004.CR2"]
        XCTAssertEqual(decision?.rejectReasons, [.badExpression])
        // Olhos fechados de verdade continuam sendo "olhos fechados" (só marcados no perfil de cultos).
        photos[4].faces[0].leftEyeOpenness = 0.05
        photos[4].faces[0].rightEyeOpenness = 0.05
        let closed = CullingEngine.evaluate(photos, settings: Profile.makeDefault().culling)["IMG_0004.CR2"]
        XCTAssertEqual(closed?.flags, [.eyesClosed])
        XCTAssertEqual(closed?.verdict, .keep)
    }

    func testMissedFocus() {
        var photos = faceEvent()
        // Rosto borrado, fundo nítido.
        photos[6].faces[0].sharpness = 20
        photos[6].sharpness = 600
        let decision = CullingEngine.evaluate(photos, settings: CullingSettings())["IMG_0006.CR2"]
        XCTAssertEqual(decision?.rejectReasons, [.missedFocus])
        var settings = CullingSettings()
        settings.missedFocus = .ignore
        XCTAssertEqual(CullingEngine.evaluate(photos, settings: settings)["IMG_0006.CR2"]?.verdict, .keep)
    }

    func testCroppedFaceIsFlagged() {
        var photos = faceEvent()
        photos[2].faces[0].bounds = NormalizedRect(x: 0, y: 0.3, width: 0.12, height: 0.2)
        let decision = CullingEngine.evaluate(photos, settings: CullingSettings())["IMG_0002.CR2"]
        XCTAssertEqual(decision?.flags, [.croppedFace])
        XCTAssertEqual(decision?.verdict, .keep)
    }

    func testStageWithLitSubjectIsNotUnderexposed() {
        var photos = faceEvent()
        photos[3].exposure = ExposureStats(meanLuma: 0.035, highlightClip: 0.01, shadowClip: 0.7)
        XCTAssertEqual(CullingEngine.evaluate(photos, settings: CullingSettings())["IMG_0003.CR2"]?.rejectReasons, [.underexposed])
        photos[3].subject = Synthetic.stageSubject
        XCTAssertEqual(CullingEngine.evaluate(photos, settings: CullingSettings())["IMG_0003.CR2"]?.verdict, .keep)
    }

    func testBrightScreenBehindIsNotOverexposed() {
        var photos = faceEvent()
        photos[5].exposure = ExposureStats(meanLuma: 0.5, highlightClip: 0.25, shadowClip: 0)
        photos[5].subject = SubjectStats(source: .person, coverage: 0.3, meanLuma: 0.5, p95Luma: 0.8, highlightClip: 0.01, faceLuma: 0.55, backgroundLuma: 0.5)
        XCTAssertEqual(CullingEngine.evaluate(photos, settings: CullingSettings())["IMG_0005.CR2"]?.verdict, .keep)
    }

    func testBurstPrefersSmileWhenSharpnessIsSimilar() {
        var photos = faceEvent()
        let print: [Float] = [0.1, 0.2, 0.3]
        for (offset, smile) in [0.0, 0.9, 0.1].enumerated() {
            let face = FaceInfo(bounds: NormalizedRect(x: 0.4, y: 0.3, width: 0.14, height: 0.2), captureQuality: 0.6, leftEyeOpenness: 0.3, rightEyeOpenness: 0.3, sharpness: 230, smile: smile)
            photos.append(Fixtures.photo("BURST_\(offset).CR2", sharpness: 480, date: start.addingTimeInterval(5000 + Double(offset) * 0.3), faces: [face], print: print))
        }
        let decisions = CullingEngine.evaluate(photos, settings: CullingSettings())
        XCTAssertEqual(decisions["BURST_1.CR2"]?.isSequencePick, true)
        XCTAssertEqual(decisions["BURST_0.CR2"]?.rejectReasons, [.duplicate])
    }
}

final class SubjectExposureTests: XCTestCase {
    private func preset() throws -> LightroomPreset { try LightroomPreset.parse(Fixtures.presetXMP) }

    private func planner(_ configure: (inout EditingSettings) -> Void = { _ in }) throws -> EditPlanner {
        var settings = EditingSettings()
        settings.defaultPresetID = try preset().id
        configure(&settings)
        return EditPlanner(presets: [try preset()], examples: [], settings: settings)
    }

    /// Evento: rostos bem expostos (0,5) em fotos normais.
    private func eventBatch() -> BatchStats {
        let normal = SubjectStats(source: .faces, coverage: 0.2, meanLuma: 0.45, p95Luma: 0.7, faceLuma: 0.5, backgroundLuma: 0.4)
        let photos = (0..<5).map { index -> PhotoAnalysis in
            var photo = Fixtures.photo("N\(index).CR2", luma: 0.42)
            photo.subject = normal
            return photo
        }
        return BatchStats(photos: photos)
    }

    func testStageShotIsNotBrightened() throws {
        var stage = Fixtures.photo("STAGE.CR2", luma: 0.08)
        stage.exposure.shadowClip = 0.6
        stage.subject = Synthetic.stageSubject
        let plan = try planner().plan(for: stage, batch: eventBatch())
        // Pela foto inteira (0,08 vs 0,42) o app clareava +1 EV; pelo assunto, nada:
        // o rosto já está bem exposto (até escurece um pouco).
        let exposure = plan.settings.double("Exposure2012")! - 0.3
        XCTAssertLessThanOrEqual(exposure, 0.001)

        var old = stage
        old.subject = nil
        let oldPlan = try planner().plan(for: old, batch: BatchStats(medianLinearLuma: pow(0.42, 2.2), medianAsShotMired: nil))
        XCTAssertGreaterThan(oldPlan.settings.double("Exposure2012")! - 0.3, 0.9)
    }

    func testDarkSubjectIsBrightenedWithBlacksProtected() throws {
        var dark = Fixtures.photo("DARK.CR2", luma: 0.05)
        dark.subject = SubjectStats(source: .faces, coverage: 0.1, meanLuma: 0.18, p95Luma: 0.35, faceLuma: 0.2, backgroundLuma: 0.03, backgroundShadowClip: 0.6)
        let plan = try planner().plan(for: dark, batch: eventBatch())
        let shift = plan.settings.double("Exposure2012")! - 0.3
        XCTAssertGreaterThan(shift, 0.5)
        XCTAssertLessThan(plan.settings.double("Blacks2012")!, 0)
        XCTAssertTrue(plan.notes?.contains(.protectedBlacks) ?? false)
        XCTAssertTrue(plan.notes?.contains(.exposureFromSubject) ?? false)
    }

    func testHighlightGuardKeepsSubjectFromBlowingOut() throws {
        var photo = Fixtures.photo("WHITE.CR2", luma: 0.3)
        // Rosto escuro mas camisa branca quase estourada no assunto.
        photo.subject = SubjectStats(source: .person, coverage: 0.3, meanLuma: 0.3, p95Luma: 0.92, faceLuma: 0.25, backgroundLuma: 0.3)
        let plan = try planner().plan(for: photo, batch: eventBatch())
        XCTAssertLessThanOrEqual(plan.settings.double("Exposure2012")!, 0.3 + 0.05)
        XCTAssertTrue(plan.notes?.contains(.highlightGuard) ?? false)

        let free = try planner { $0.protectHighlights = false }.plan(for: photo, batch: eventBatch())
        XCTAssertGreaterThan(free.settings.double("Exposure2012")!, 0.6)
    }

    func testSeriesOfTheSamePersonIsNotPushedToTheEventBrightness() throws {
        // Evento: rostos claros (0,5). Série do pregador de pele escura (0,28), sempre com a mesma luz.
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        var photos: [PhotoAnalysis] = (0..<8).map { index in
            var photo = Fixtures.photo("N\(index).CR2", luma: 0.4, date: start.addingTimeInterval(Double(index) * 600), print: [Float(index) * 10, 0, 0])
            photo.subject = SubjectStats(source: .faces, coverage: 0.2, meanLuma: 0.5, p95Luma: 0.7, faceLuma: 0.5, backgroundLuma: 0.4)
            return photo
        }
        let preacher = (0..<5).map { index -> PhotoAnalysis in
            var photo = Fixtures.photo("P\(index).CR2", luma: 0.3, date: start.addingTimeInterval(10_000 + Double(index) * 5), print: [500, 0, Float(index) * 0.01])
            photo.subject = SubjectStats(source: .faces, coverage: 0.2, meanLuma: 0.28, p95Luma: 0.5, faceLuma: 0.28, backgroundLuma: 0.25)
            return photo
        }
        photos += preacher
        let planner = try planner()
        let alone = planner.plan(for: preacher[0], batch: BatchStats(photos: photos))
        XCTAssertGreaterThan(alone.settings.double("Exposure2012")! - 0.3, 0.7)
        let plans = planner.planAll(photos)
        XCTAssertLessThan(plans["P0.CR2"]!.settings.double("Exposure2012")! - 0.3, 0.3)
    }

    func testSubjectTargetStaysInHealthyRange() {
        // Evento inteiro fotografado escuro: o alvo não fica escuro junto.
        XCTAssertEqual(pow(ExposureMeter.subjectTarget(pow(0.15, 2.2)), 1 / 2.2), 0.30, accuracy: 0.001)
        XCTAssertEqual(pow(ExposureMeter.subjectTarget(pow(0.45, 2.2)), 1 / 2.2), 0.45, accuracy: 0.001)
    }
}

final class MonochromeTests: XCTestCase {
    private func color() throws -> LightroomPreset { try LightroomPreset.parse(Fixtures.presetXMP) }

    private func mono() -> LightroomPreset {
        LightroomPreset(id: "pb", name: "P&B Culto", settings: DevelopSettings(values: ["ConvertToGrayscale": "True", "Exposure2012": "+0.10", "Contrast2012": "+30"]))
    }

    func testDetectsMonochrome() throws {
        XCTAssertTrue(Monochrome.isMonochrome(mono()))
        XCTAssertFalse(Monochrome.isMonochrome(try color()))
        // Vale o que o preset faz: o nome, sozinho, não deixa nada em P&B.
        XCTAssertFalse(Monochrome.isMonochrome(LightroomPreset(id: "x", name: "Preto e Branco Suave", settings: DevelopSettings(values: ["Contrast2012": "+10"]))))
        XCTAssertTrue(Monochrome.isMonochrome(DevelopSettings(values: ["Saturation": "-100"])))
        XCTAssertFalse(Monochrome.isMonochrome(DevelopSettings(values: ["ConvertToGrayscale": "False"])))
    }

    func testConvertKeepsPerPhotoAdjustments() throws {
        let color = try color()
        var edit = color.settings
        edit.setNumber("Exposure2012", 0.8) // preset +0.30, foto +0.50
        edit["WhiteBalance"] = "Custom"
        edit.setNumber("Temperature", 4100)
        let converted = Monochrome.convert(edit, from: color, to: mono())
        XCTAssertEqual(converted["ConvertToGrayscale"], "True")
        XCTAssertEqual(converted.double("Exposure2012")!, 0.6, accuracy: 0.001) // +0.10 + 0.50
        XCTAssertEqual(converted["Temperature"], "4100")
        XCTAssertEqual(converted["Contrast2012"], "+30")

        let flagOnly = Monochrome.convert(edit, from: color, to: nil)
        XCTAssertEqual(flagOnly["ConvertToGrayscale"], "True")
        XCTAssertEqual(flagOnly.double("Exposure2012")!, 0.8, accuracy: 0.001)
    }

    func testPreferredPresetIsTheMostUsed() {
        let a = LightroomPreset(id: "a", name: "A P&B", settings: DevelopSettings(values: ["ConvertToGrayscale": "True"]))
        let b = LightroomPreset(id: "b", name: "B P&B", settings: DevelopSettings(values: ["ConvertToGrayscale": "True"]))
        let example = ExampleRecord(id: "1", fileName: "1.CR2", featurePrint: [0], iso: nil, meanLuma: 0.3, asShotTemperature: nil, asShotTint: nil, cameraModel: nil, presetID: "b", settings: b.settings)
        XCTAssertEqual(Monochrome.preferredPreset(presets: [a, b], examples: [example], configuredID: nil)?.id, "b")
        XCTAssertEqual(Monochrome.preferredPreset(presets: [a, b], examples: [], configuredID: nil)?.id, "a")
        XCTAssertEqual(Monochrome.preferredPreset(presets: [a, b], examples: [example], configuredID: "a")?.id, "a")
    }

    func testAlternativeFileNames() {
        XCTAssertEqual(AlternativeFiles.fileName(for: "IMG_1234.CR2", tag: "PB"), "IMG_1234-PB.CR2")
        XCTAssertEqual(AlternativeFiles.fileName(for: "DCIM/100CANON/IMG_1.CR2", tag: "COR"), "DCIM/100CANON/IMG_1-COR.CR2")
    }
}

final class SceneRuleTests: XCTestCase {
    private func color() throws -> LightroomPreset { try LightroomPreset.parse(Fixtures.presetXMP) }
    private let mono = LightroomPreset(id: "pb", name: "P&B Culto", settings: DevelopSettings(values: ["ConvertToGrayscale": "True", "Contrast2012": "+30"]))

    private func backstagePhoto() -> PhotoAnalysis {
        var photo = Fixtures.photo("CAM.CR2", print: [9, 9, 9])
        photo.sceneLabels = [SceneLabel(identifier: "camera", confidence: 0.85), SceneLabel(identifier: "tripod", confidence: 0.6)]
        photo.peopleCount = 1
        return photo
    }

    private func planner(rules: SceneRules = SceneRules(), examples: [ExampleRecord] = [], allowMonochrome: Bool = true) throws -> EditPlanner {
        var settings = EditingSettings()
        settings.defaultPresetID = try color().id
        settings.sceneRules = rules
        settings.minimumExamples = 3
        return EditPlanner(presets: [try color(), mono], examples: examples, settings: settings, context: PlanningContext(allowMonochrome: allowMonochrome))
    }

    /// Evento sem P&B: nem os bastidores, nem o P&B aprendido, nem sugestão.
    func testEventWithoutMonochrome() throws {
        let rules = SceneRules(backstage: .apply, strangeColor: .apply)
        let backstage = try planner(rules: rules, allowMonochrome: false).plan(for: backstagePhoto(), batch: BatchStats(photos: [backstagePhoto()]))
        XCTAssertFalse(backstage.isMonochrome)
        XCTAssertTrue((backstage.alternatives ?? []).allSatisfy { !$0.isMonochrome })
        XCTAssertFalse(SidecarComposer.planKeywords(backstage).contains(SidecarComposer.monochromeSuggestionKeyword))
        XCTAssertFalse(backstage.notes?.contains(.backstageMonochrome) ?? false)

        let color = try color()
        let examples = (0..<5).map { index -> ExampleRecord in
            var settings = mono.settings
            settings["Exposure2012"] = "+0.20"
            return ExampleRecord(id: "e\(index)", fileName: "E\(index).CR2", featurePrint: [1, 1, Float(index) * 0.01], iso: 1600, meanLuma: 0.35, asShotTemperature: nil, asShotTint: nil, cameraModel: nil, presetID: index < 4 ? "pb" : color.id, settings: index < 4 ? settings : color.settings)
        }
        let photo = Fixtures.photo("NEW.CR2", print: [1, 1, 0])
        XCTAssertTrue(try planner(examples: examples).plan(for: photo, batch: BatchStats(photos: [photo])).isMonochrome)
        let learned = try planner(examples: examples, allowMonochrome: false).plan(for: photo, batch: BatchStats(photos: [photo]))
        XCTAssertFalse(learned.isMonochrome)
        XCTAssertNotEqual(learned.presetID, "pb")
        XCTAssertTrue((learned.alternatives ?? []).allSatisfy { !$0.isMonochrome })
    }

    func testBackstageBecomesMonochromeWithColorVersionKept() throws {
        let plan = try planner().plan(for: backstagePhoto(), batch: BatchStats(photos: [backstagePhoto()]))
        XCTAssertTrue(plan.isMonochrome)
        XCTAssertEqual(plan.presetID, "pb")
        XCTAssertTrue(plan.notes?.contains(.backstageMonochrome) ?? false)
        XCTAssertEqual(plan.alternatives?.first?.reason, .colorVersion)
        XCTAssertFalse(plan.alternatives!.first!.isMonochrome)
        let keywords = SidecarComposer.planKeywords(plan)
        XCTAssertTrue(keywords.contains(SidecarComposer.backstageKeyword))
        XCTAssertFalse(keywords.contains(SidecarComposer.monochromeSuggestionKeyword))
    }

    func testSuggestOnly() throws {
        let plan = try planner(rules: SceneRules(backstage: .suggest)).plan(for: backstagePhoto(), batch: BatchStats(photos: [backstagePhoto()]))
        XCTAssertFalse(plan.isMonochrome)
        XCTAssertEqual(plan.suggestions.first?.reason, .backstage)
        XCTAssertTrue(plan.suggestions.first!.isMonochrome)
        XCTAssertTrue(SidecarComposer.planKeywords(plan).contains(SidecarComposer.monochromeSuggestionKeyword))
    }

    func testIgnoredRuleDoesNothing() throws {
        let plan = try planner(rules: SceneRules(backstage: .ignore, strangeColor: .ignore)).plan(for: backstagePhoto(), batch: BatchStats(photos: [backstagePhoto()]))
        XCTAssertFalse(plan.isMonochrome)
        XCTAssertTrue(plan.suggestions.isEmpty)
    }

    func testYourHistoryWinsOverTheRule() throws {
        // Você editou fotos de bastidores parecidas e deixou todas coloridas.
        let color = try color()
        let examples = (0..<5).map { index in
            ExampleRecord(id: "e\(index)", fileName: "E\(index).CR2", featurePrint: [9, 9, Float(index) * 0.01], iso: 1600, meanLuma: 0.35, asShotTemperature: nil, asShotTint: nil, cameraModel: nil, presetID: color.id, settings: color.settings, sceneLabels: [SceneLabel(identifier: "camera", confidence: 0.9)])
        }
        let plan = try planner(examples: examples).plan(for: backstagePhoto(), batch: BatchStats(photos: [backstagePhoto()]))
        XCTAssertFalse(plan.isMonochrome)
        XCTAssertTrue(plan.notes?.contains(.historyOverrodeRule) ?? false)
        XCTAssertEqual(plan.suggestions.first?.reason, .backstage)
    }

    func testLearnsMonochromeFromSimilarPhotos() throws {
        // Fotos parecidas: 4 de 5 em P&B (sem preset reconhecido, só o botão P&B do Lightroom).
        let color = try color()
        let examples = (0..<5).map { index -> ExampleRecord in
            var settings = color.settings
            if index < 4 { settings["ConvertToGrayscale"] = "True" }
            return ExampleRecord(id: "e\(index)", fileName: "E\(index).CR2", featurePrint: [1, 1, Float(index) * 0.01], iso: 1600, meanLuma: 0.35, asShotTemperature: nil, asShotTint: nil, cameraModel: nil, presetID: color.id, settings: settings)
        }
        let photo = Fixtures.photo("NEW.CR2", print: [1, 1, 0])
        let plan = try planner(examples: examples).plan(for: photo, batch: BatchStats(photos: [photo]))
        XCTAssertTrue(plan.isMonochrome)
        XCTAssertTrue(plan.notes?.contains(.learnedMonochrome) ?? false)
        XCTAssertGreaterThan(plan.monochromeLikelihood!, 0.6)
    }

    func testSwapToAlternativeAndBack() throws {
        var photo = SessionPhoto(id: "CAM.CR2", analysis: backstagePhoto())
        photo.setPlan(try planner().plan(for: backstagePhoto(), batch: BatchStats(photos: [backstagePhoto()])))
        XCTAssertTrue(photo.plan!.isMonochrome)
        let colorID = photo.plan!.alternatives!.first!.id
        XCTAssertTrue(photo.useAlternative(colorID))
        XCTAssertFalse(photo.plan!.isMonochrome)
        XCTAssertEqual(photo.preferredVersion, .colorVersion)
        XCTAssertEqual(photo.plan!.alternatives?.first?.reason, .original)

        // Reprocessar mantém a escolha.
        photo.setPlan(try planner().plan(for: backstagePhoto(), batch: BatchStats(photos: [backstagePhoto()])))
        XCTAssertFalse(photo.plan!.isMonochrome)

        // Voltar para a primeira escolha.
        XCTAssertTrue(photo.useAlternative(photo.plan!.alternatives!.first(where: { $0.reason == .original })!.id))
        XCTAssertTrue(photo.plan!.isMonochrome)
        XCTAssertNil(photo.preferredVersion)
    }

    /// Trocar de versão e voltar deixa tudo como era, mesmo com duas do mesmo motivo.
    func testVersionsComeBackExactly() {
        func settings(_ contrast: String) -> DevelopSettings { DevelopSettings(values: ["Contrast2012": contrast]) }
        var photo = SessionPhoto(id: "A.CR2")
        photo.plan = EditPlan(presetID: "um", settings: settings("+10"), source: .examples, alternatives: [
            EditAlternative(reason: .otherPreset, presetID: "dois", settings: settings("+20")),
            EditAlternative(reason: .otherPreset, presetID: "três", settings: settings("+30")),
            EditAlternative(reason: .backstage, presetID: "quatro", settings: settings("+40"))
        ])
        let first = photo, last = photo.plan!.alternatives![1]
        photo.useAlternative(last.id)
        XCTAssertEqual(photo.plan?.settings, settings("+30"))
        let chosen = photo
        PhotoVersion(first).apply(to: &photo)
        XCTAssertEqual(photo, first)
        PhotoVersion(chosen).apply(to: &photo)
        XCTAssertEqual(photo, chosen)

        // Um plano novo, sem essa versão: vale a primeira escolha dele, e a sua continua guardada.
        photo.setPlan(EditPlan(presetID: "um", settings: settings("+15"), source: .examples))
        XCTAssertEqual(photo.plan?.settings, settings("+15"))
        XCTAssertEqual(photo.preferredVersion, .otherPreset)
        // Um plano feito quando você ainda usava outra versão: volta para a de agora.
        photo.preferredVersion = nil
        photo.setPlan(chosen.plan)
        XCTAssertEqual(photo.plan, first.plan)
    }
}

final class LearnedExposureAndConsistencyTests: XCTestCase {
    private func color() throws -> LightroomPreset { try LightroomPreset.parse(Fixtures.presetXMP) }

    func testExposureAdaptsToSubjectLight() throws {
        let preset = try color()
        // Você deixou o rosto (0,4 na câmera) com +0,50 EV.
        let subject = SubjectStats(source: .faces, coverage: 0.2, meanLuma: 0.4, p95Luma: 0.6, faceLuma: 0.4, backgroundLuma: 0.35)
        let examples = (0..<8).map { index -> ExampleRecord in
            var settings = preset.settings
            settings.setNumber("Exposure2012", 0.5)
            return ExampleRecord(id: "e\(index)", fileName: "E\(index).CR2", featurePrint: [0, 0, Float(index) * 0.01], iso: 1600, meanLuma: 0.35, asShotTemperature: nil, asShotTint: nil, cameraModel: nil, presetID: preset.id, settings: settings, subject: subject)
        }
        var settings = EditingSettings()
        settings.minimumExamples = 5
        settings.neighborWeights.exposureAdaptation = 1
        settings.neighborWeights.luma = 0
        settings.neighborWeights.subject = 0
        let planner = EditPlanner(presets: [preset], examples: examples, settings: settings)

        // Mesma cena, mas o rosto saiu uma parada mais escuro.
        var photo = Fixtures.photo("NEW.CR2", luma: 0.3, print: [0, 0, 0])
        let darker = pow(0.4, 2.2) / 2
        photo.subject = SubjectStats(source: .faces, coverage: 0.2, meanLuma: pow(darker, 1 / 2.2), p95Luma: 0.5, faceLuma: pow(darker, 1 / 2.2), backgroundLuma: 0.3)
        let plan = planner.plan(for: photo, batch: BatchStats(photos: [photo]))
        XCTAssertEqual(plan.settings.double("Exposure2012")!, 1.5, accuracy: 0.051)
        XCTAssertTrue(plan.notes?.contains(.exposureFromSubject) ?? false)

        settings.neighborWeights.exposureAdaptation = 0
        let fixed = EditPlanner(presets: [preset], examples: examples, settings: settings).plan(for: photo, batch: BatchStats(photos: [photo]))
        XCTAssertEqual(fixed.settings.double("Exposure2012")!, 0.5, accuracy: 0.051)
    }

    func testSceneConsistencyUnifiesPreset() throws {
        let preset = try color()
        var other = preset
        other.id = "outro"
        other.name = "Outro"
        other.settings["SaturationAdjustmentBlue"] = "+30"
        // Exemplos: cena X sempre com o preset principal; só um exemplo isolado com o outro.
        var examples = (0..<6).map { index in
            ExampleRecord(id: "x\(index)", fileName: "X\(index).CR2", featurePrint: [0, 0, Float(index) * 0.02], iso: 1600, meanLuma: 0.35, asShotTemperature: nil, asShotTint: nil, cameraModel: nil, presetID: preset.id, settings: preset.settings)
        }
        examples += (0..<3).map { index in
            ExampleRecord(id: "y\(index)", fileName: "Y\(index).CR2", featurePrint: [0.5, 0.5, 0.5 + Float(index) * 0.01], iso: 1600, meanLuma: 0.35, asShotTemperature: nil, asShotTint: nil, cameraModel: nil, presetID: other.id, settings: other.settings)
        }
        var settings = EditingSettings()
        settings.minimumExamples = 5
        settings.neighborWeights.neighbors = 3
        let planner = EditPlanner(presets: [preset, other], examples: examples, settings: settings)

        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let photos = [
            Fixtures.photo("A.CR2", date: start, print: [0, 0, 0.01]),
            Fixtures.photo("B.CR2", date: start.addingTimeInterval(10), print: [0.02, 0, 0.02]),
            Fixtures.photo("C.CR2", date: start.addingTimeInterval(20), print: [0.4, 0.4, 0.45]),
            Fixtures.photo("D.CR2", date: start.addingTimeInterval(30), print: [0.03, 0, 0.03])
        ]
        // C sozinha escolheria o outro preset.
        XCTAssertEqual(planner.plan(for: photos[2], batch: BatchStats(photos: photos)).presetID, other.id)
        let plans = planner.planAll(photos, groups: [photos.map(\.id)])
        XCTAssertEqual(plans["C.CR2"]?.presetID, preset.id)
        XCTAssertTrue(plans["C.CR2"]?.notes?.contains(.sceneConsistency) ?? false)
        XCTAssertEqual(plans["C.CR2"]?.suggestions.first?.presetID, other.id)

        var off = settings
        off.consistentScenes = false
        let independent = EditPlanner(presets: [preset, other], examples: examples, settings: off).planAll(photos, groups: [photos.map(\.id)])
        XCTAssertEqual(independent["C.CR2"]?.presetID, other.id)
    }

    func testBackstagePhotoKeepsMonochromeInsideAColorScene() throws {
        let color = try color()
        let mono = LightroomPreset(id: "pb", name: "P&B", settings: DevelopSettings(values: ["ConvertToGrayscale": "True"]))
        var settings = EditingSettings()
        settings.defaultPresetID = color.id
        let planner = EditPlanner(presets: [color, mono], examples: [], settings: settings)
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        var photos = (0..<4).map { Fixtures.photo("S\($0).CR2", date: start.addingTimeInterval(Double($0)), print: [0, 0, 0]) }
        photos[1].sceneLabels = [SceneLabel(identifier: "camera", confidence: 0.9), SceneLabel(identifier: "tripod", confidence: 0.7)]
        let plans = planner.planAll(photos, groups: [photos.map(\.id)])
        XCTAssertTrue(plans["S1.CR2"]!.isMonochrome)
        XCTAssertFalse(plans["S0.CR2"]!.isMonochrome)

        // Numa sequência de bastidores, a foto em que a câmera não foi reconhecida acompanha as outras.
        var backstage = photos
        for index in [0, 1, 2] { backstage[index].sceneLabels = photos[1].sceneLabels }
        let unified = planner.planAll(backstage, groups: [backstage.map(\.id)])
        XCTAssertTrue(unified["S3.CR2"]!.isMonochrome)
        XCTAssertTrue(unified["S3.CR2"]!.notes!.contains(.sceneConsistency))
    }

    func testRunnerUpPresetIsSuggestedWhenTheVoteIsClose() throws {
        let preset = try color()
        var other = preset
        other.id = "outro"
        other.settings["SaturationAdjustmentBlue"] = "+30"
        var examples = (0..<4).map { index in
            ExampleRecord(id: "a\(index)", fileName: "A\(index).CR2", featurePrint: [0, 0, Float(index) * 0.01], iso: 1600, meanLuma: 0.35, asShotTemperature: nil, asShotTint: nil, cameraModel: nil, presetID: preset.id, settings: preset.settings)
        }
        examples += (0..<3).map { index in
            ExampleRecord(id: "b\(index)", fileName: "B\(index).CR2", featurePrint: [0, 0, 0.005 + Float(index) * 0.01], iso: 1600, meanLuma: 0.35, asShotTemperature: nil, asShotTint: nil, cameraModel: nil, presetID: other.id, settings: other.settings)
        }
        var settings = EditingSettings()
        settings.minimumExamples = 5
        let plan = EditPlanner(presets: [preset, other], examples: examples, settings: settings).plan(for: Fixtures.photo("N.CR2", print: [0, 0, 0.01]), batch: BatchStats(medianLinearLuma: 0, medianAsShotMired: nil))
        XCTAssertEqual(plan.suggestions.first?.presetID, plan.presetID == preset.id ? other.id : preset.id)
        XCTAssertTrue(SidecarComposer.planKeywords(plan, presetNames: [other.id: "Outro", preset.id: "Principal"]).contains(where: { $0.hasPrefix("PhotoEditor: testar") }))
    }
}

final class CompatibilityTests: XCTestCase {
    func testOldProfileDecodesWithNewDefaults() throws {
        let json = #"{"name":"Antigo","culling":{"blur":"flag"},"editing":{"neighborWeights":{"neighbors":5}}}"#
        let profile = try JSONDecoder().decode(Profile.self, from: Data(json.utf8))
        XCTAssertEqual(profile.culling.blur, .flag)
        XCTAssertEqual(profile.culling.expression, .reject)
        XCTAssertEqual(profile.culling.croppedFace, .flag)
        XCTAssertEqual(profile.editing.sceneRules.backstage, .apply)
        XCTAssertTrue(profile.editing.exposureBySubject)
        XCTAssertEqual(profile.editing.neighborWeights.neighbors, 5)
        XCTAssertEqual(profile.editing.neighborWeights.exposureAdaptation, 0.5)
        XCTAssertEqual(profile.editing.alternativeOutput, .keyword)
    }

    func testOldAnalysisDecodes() throws {
        let json = #"{"id":"A.CR2","sharpness":100,"exposure":{"meanLuma":0.3,"highlightClip":0,"shadowClip":0},"faces":[{"bounds":{"x":0.1,"y":0.1,"width":0.2,"height":0.2}}]}"#
        let analysis = try JSONDecoder().decode(PhotoAnalysis.self, from: Data(json.utf8))
        XCTAssertNil(analysis.subject)
        XCTAssertNil(analysis.faces[0].smile)
        XCTAssertEqual(analysis.keyLuma, 0.3)
    }
}

final class DeepLearningTests: XCTestCase {
    /// Exemplos sintéticos com a análise nova: fotos de "bastidores" (câmera,
    /// tripé) que você deixa em P&B e fotos de palco coloridas.
    private func examples(count: Int = 60) -> [ExampleRecord] {
        var generator = SplitMix64(seed: 3)
        let mono = LightroomPreset(id: "PB", name: "P&B Bastidores", settings: DevelopSettings(values: ["ProcessVersion": "15.4", "ConvertToGrayscale": "True", "Contrast2012": "+25"]))
        return (0..<count).map { index -> ExampleRecord in
            let backstage = index % 3 == 0
            var print = [Float](repeating: 0, count: 16)
            print[0] = backstage ? 2 : -2
            print = print.map { $0 + Float(generator.nextGaussian() * 0.4) }
            let preset = backstage ? mono : SyntheticEvent.warm
            let labels = backstage ? [SceneLabel(identifier: "camera", confidence: 0.8)] : [SceneLabel(identifier: "stage", confidence: 0.8)]
            let subject = SubjectStats(source: .faces, coverage: 0.2, meanLuma: 0.45, p95Luma: 0.7, faceLuma: 0.5, backgroundLuma: backstage ? 0.35 : 0.08)
            return ExampleRecord(
                id: "d\(index)", fileName: "D\(index).CR2", featurePrint: print, iso: 3200, meanLuma: 0.3,
                asShotTemperature: 4500, asShotTint: 2, cameraModel: nil, presetID: preset.id, settings: preset.settings,
                source: ["Culto A", "Culto B", "Culto C"][(index / 3) % 3], subject: subject,
                color: ColorStats(saturation: backstage ? 0.15 : 0.35, colorfulness: 0.3, strongColorFraction: 0.1), sceneLabels: labels
            )
        }
    }

    private var presets: [LightroomPreset] {
        [SyntheticEvent.warm, LightroomPreset(id: "PB", name: "P&B Bastidores", settings: DevelopSettings(values: ["ProcessVersion": "15.4", "ConvertToGrayscale": "True", "Contrast2012": "+25"]))]
    }

    func testModelV2LearnsMonochromeAndDeepFeatures() throws {
        let model = try XCTUnwrap(TrainedModel.train(examples: examples(), presets: presets))
        XCTAssertEqual(model.version, TrainedModel.currentVersion)
        XCTAssertFalse(model.isOutdated)
        XCTAssertTrue(model.encoder.usesDeepFeatures)
        XCTAssertNotNil(model.monochromeWeights)

        var backstage = Fixtures.photo("NEW.CR2", luma: 0.3, print: [2] + [Float](repeating: 0, count: 15), iso: 3200, asShot: 4500)
        backstage.subject = SubjectStats(source: .faces, coverage: 0.2, meanLuma: 0.45, p95Luma: 0.7, faceLuma: 0.5, backgroundLuma: 0.35)
        backstage.sceneLabels = [SceneLabel(identifier: "camera", confidence: 0.8)]
        let prediction = try XCTUnwrap(model.predict(LearningInput(backstage)!, presets: presets))
        XCTAssertGreaterThan(prediction.monochrome!, 0.5)
        XCTAssertEqual(prediction.presetID, "PB")

        // Forçar cor escolhe um preset colorido.
        XCTAssertEqual(model.predict(LearningInput(backstage)!, presets: presets, forcedMonochrome: false)?.presetID, SyntheticEvent.warm.id)

        // Sobrevive ao JSON.
        let data = try JSONEncoder().encode(model)
        XCTAssertEqual(try JSONDecoder().decode(TrainedModel.self, from: data), model)
    }

    func testOldModelWithoutNewFieldsStillWorks() throws {
        // Exemplos antigos (sem análise nova) geram um modelo que só usa os dados da câmera.
        let old = SyntheticEvent.examples(count: 40)
        let model = try XCTUnwrap(TrainedModel.train(examples: old, presets: [SyntheticEvent.warm, SyntheticEvent.cold]))
        XCTAssertFalse(model.encoder.usesDeepFeatures)
        // Simula um arquivo gravado pela versão anterior (sem os campos novos).
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(model)) as! [String: Any]
        json["version"] = 1
        json.removeValue(forKey: "monochromeClasses")
        var encoder = json["encoder"] as! [String: Any]
        encoder.removeValue(forKey: "metadataVersion")
        json["encoder"] = encoder
        let decoded = try JSONDecoder().decode(TrainedModel.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertTrue(decoded.isOutdated)
        XCTAssertNotNil(decoded.predict(LearningInput(SyntheticEvent.photo(warm: true, luma: 0.3))!, presets: [SyntheticEvent.warm, SyntheticEvent.cold]))
    }

    func testTrainerReportsMonochromeAccuracy() throws {
        let outcome = try XCTUnwrap(LearningTrainer.run(examples: examples(), presets: presets, settings: EditingSettings(), calibrate: false))
        let best = try XCTUnwrap(outcome.report.best)
        XCTAssertGreaterThan(best.monochromeAccuracy ?? 0, 0.85)
        XCTAssertEqual(outcome.report.deepExampleCount, 60)
        XCTAssertEqual(outcome.report.monochromeExampleCount, 20)
    }

    func testNewReasonsHaveKeywords() {
        let decision = CullDecision(verdict: .reject, rejectReasons: [.badExpression], flags: [.croppedFace, .missedFocus])
        let sidecar = SidecarComposer.compose(decision: decision, plan: nil, output: OutputSettings(writeKeywords: true), creatorTool: "Teste")
        XCTAssertTrue(sidecar.keywords.contains("PhotoEditor: careta"))
        XCTAssertTrue(sidecar.keywords.contains("PhotoEditor: rosto cortado"))
        XCTAssertTrue(sidecar.keywords.contains("PhotoEditor: foco no fundo"))
    }
}
