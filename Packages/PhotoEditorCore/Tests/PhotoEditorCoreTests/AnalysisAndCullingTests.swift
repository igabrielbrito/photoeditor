import XCTest
@testable import PhotoEditorCore

final class AnalysisTests: XCTestCase {
    func testSharpEdgesScoreHigherThanFlatImage() {
        let width = 64, height = 64
        var checker = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 0..<width where (x / 4 + y / 4) % 2 == 0 { checker[y * width + x] = 255 }
        }
        let flat = [UInt8](repeating: 128, count: width * height)
        let sharp = GrayImage(width: width, height: height, pixels: checker)
        let blurry = GrayImage(width: width, height: height, pixels: flat)
        XCTAssertGreaterThan(sharp.regionalSharpness(), 1000)
        XCTAssertEqual(blurry.regionalSharpness(), 0, accuracy: 0.0001)
    }

    func testExposureStats() {
        var pixels = [UInt8](repeating: 0, count: 100)
        for index in 0..<25 { pixels[index] = 255 }
        let stats = GrayImage(width: 10, height: 10, pixels: pixels).exposureStats()
        XCTAssertEqual(stats.highlightClip, 0.25, accuracy: 0.0001)
        XCTAssertEqual(stats.shadowClip, 0.75, accuracy: 0.0001)
        XCTAssertEqual(stats.meanLuma, 0.25, accuracy: 0.0001)
    }

    func testStats() {
        XCTAssertEqual(Stats.median([3, 1, 2]), 2)
        XCTAssertEqual(Stats.percentile([0, 10], 0.25), 2.5)
        XCTAssertEqual(Stats.euclideanDistance([0, 0], [3, 4]), 5)
        XCTAssertEqual(Stats.kelvin(fromMired: Stats.mired(5000)), 5000, accuracy: 0.001)
    }
}

final class CullingTests: XCTestCase {
    private func event(count: Int = 12) -> [PhotoAnalysis] {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        return (0..<count).map { index in
            Fixtures.photo(String(format: "IMG_%04ld.CR2", index), sharpness: 300 + Double(index * 10), date: start.addingTimeInterval(Double(index) * 30))
        }
    }

    func testRejectsBlurryPhotoRelativeToEvent() {
        var photos = event()
        photos[3].sharpness = 25 // tremida
        let decisions = CullingEngine.evaluate(photos, settings: CullingSettings())
        XCTAssertEqual(decisions["IMG_0003.CR2"]?.verdict, .reject)
        XCTAssertEqual(decisions["IMG_0003.CR2"]?.rejectReasons, [.blurry])
        XCTAssertEqual(decisions["IMG_0004.CR2"]?.verdict, .keep)
    }

    func testBlurRuleCanJustFlag() {
        var photos = event()
        photos[3].sharpness = 25
        var settings = CullingSettings()
        settings.blur = .flag
        let decision = CullingEngine.evaluate(photos, settings: settings)["IMG_0003.CR2"]
        XCTAssertEqual(decision?.verdict, .keep)
        XCTAssertEqual(decision?.flags, [.blurry])
    }

    func testOverexposed() {
        var photos = event()
        photos[5].exposure = ExposureStats(meanLuma: 0.7, highlightClip: 0.4, shadowClip: 0)
        let decision = CullingEngine.evaluate(photos, settings: CullingSettings())["IMG_0005.CR2"]
        XCTAssertEqual(decision?.rejectReasons, [.overexposed])
    }

    func testClosedEyesOnlyFlaggedByDefaultProfile() {
        var photos = event()
        let face = FaceInfo(bounds: NormalizedRect(x: 0.4, y: 0.3, width: 0.15, height: 0.2), captureQuality: 0.6, leftEyeOpenness: 0.05, rightEyeOpenness: 0.06)
        photos[2].faces = [face]
        let profile = Profile.makeDefault()
        let decision = CullingEngine.evaluate(photos, settings: profile.culling)["IMG_0002.CR2"]
        XCTAssertEqual(decision?.verdict, .keep)
        XCTAssertEqual(decision?.flags, [.eyesClosed])

        var strict = profile.culling
        strict.eyesClosed = .reject
        XCTAssertEqual(CullingEngine.evaluate(photos, settings: strict)["IMG_0002.CR2"]?.rejectReasons, [.eyesClosed])
    }

    func testSmallBackgroundFacesAreIgnored() {
        var photos = event()
        let tiny = FaceInfo(bounds: NormalizedRect(x: 0.1, y: 0.1, width: 0.02, height: 0.03), leftEyeOpenness: 0.0, rightEyeOpenness: 0.0)
        photos[2].faces = [tiny]
        var settings = CullingSettings()
        settings.eyesClosed = .reject
        XCTAssertEqual(CullingEngine.evaluate(photos, settings: settings)["IMG_0002.CR2"]?.verdict, .keep)
    }

    func testKeepsBestOfSequence() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let print: [Float] = [0.1, 0.2, 0.3]
        var photos = event()
        photos.append(Fixtures.photo("BURST_1.CR2", sharpness: 350, date: start.addingTimeInterval(5000), print: print))
        photos.append(Fixtures.photo("BURST_2.CR2", sharpness: 900, date: start.addingTimeInterval(5000.3), print: print))
        photos.append(Fixtures.photo("BURST_3.CR2", sharpness: 500, date: start.addingTimeInterval(5000.6), print: print))
        let decisions = CullingEngine.evaluate(photos, settings: CullingSettings())
        XCTAssertEqual(decisions["BURST_2.CR2"]?.verdict, .keep)
        XCTAssertEqual(decisions["BURST_2.CR2"]?.isSequencePick, true)
        XCTAssertEqual(decisions["BURST_1.CR2"]?.rejectReasons, [.duplicate])
        XCTAssertEqual(decisions["BURST_3.CR2"]?.rejectReasons, [.duplicate])
        XCTAssertNotNil(decisions["BURST_1.CR2"]?.sequenceID)
    }

    func testDifferentScenesAreNotASequence() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let photos = [
            Fixtures.photo("A.CR2", date: start, print: [0, 0, 0]),
            Fixtures.photo("B.CR2", date: start.addingTimeInterval(1), print: [5, 5, 5])
        ]
        XCTAssertEqual(SequenceGrouper.group(photos, maxGapSeconds: 2, maxDistance: 0.6), [["A.CR2"], ["B.CR2"]])
    }

    func testTwoCamerasAreNeverTheSameSequence() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let photos = [
            Fixtures.photo("A.CR2", date: start, camera: "Canon EOS 5D Mark III", print: [0, 0, 0]),
            Fixtures.photo("B.CR2", date: start.addingTimeInterval(0.2), camera: "Canon EOS 6D", print: [0, 0, 0])
        ]
        XCTAssertEqual(SequenceGrouper.group(photos, maxGapSeconds: 2, maxDistance: 0.6).count, 2)
    }

    func testDisabledCullingKeepsEverything() {
        var photos = event()
        photos[3].sharpness = 1
        var settings = CullingSettings()
        settings.enabled = false
        XCTAssertTrue(CullingEngine.evaluate(photos, settings: settings).values.allSatisfy { $0.verdict == .keep })
    }

    func testHighlights() {
        var output = OutputSettings()
        output.highlightRating = 5
        output.highlightFraction = 0.25
        let decisions = CullingEngine.evaluate(event(), settings: CullingSettings(), output: output)
        XCTAssertEqual(decisions.values.filter(\.isHighlight).count, 3)
    }

    /// A mais nítida do evento, com um sorriso, mas quase preta: fica, e o destaque é outra.
    func testAVeryDarkPhotoIsKeptButIsNotAHighlight() {
        let smile = FaceInfo(bounds: NormalizedRect(x: 0.4, y: 0.3, width: 0.15, height: 0.2), captureQuality: 0.8, leftEyeOpenness: 0.3, rightEyeOpenness: 0.3, smile: 0.9)
        func light(_ face: Double) -> SubjectStats {
            SubjectStats(source: .faces, coverage: 0.2, meanLuma: face, p95Luma: min(1, face + 0.3), faceLuma: face, backgroundLuma: 0.05)
        }
        var output = OutputSettings()
        output.highlightRating = 2
        output.highlightFraction = 0.1

        var photos = event()
        for index in photos.indices { photos[index].subject = light(0.5) }
        photos[4].sharpness = 2000
        photos[4].faces = [smile]
        XCTAssertEqual(CullingEngine.evaluate(photos, settings: CullingSettings(), output: output).filter(\.value.isHighlight).keys.sorted(), ["IMG_0004.CR2"])

        photos[4].subject = light(0.15)
        let dark = CullingEngine.evaluate(photos, settings: CullingSettings(), output: output)
        XCTAssertEqual(dark["IMG_0004.CR2"]?.verdict, .keep)
        XCTAssertEqual(dark["IMG_0004.CR2"]?.isHighlight, false)
        XCTAssertEqual(dark.values.filter(\.isHighlight).count, 1)

        // Num evento todo escuro, a mesma foto é uma das melhores.
        for index in photos.indices { photos[index].subject = light(0.15) }
        XCTAssertEqual(CullingEngine.evaluate(photos, settings: CullingSettings(), output: output).filter(\.value.isHighlight).keys.sorted(), ["IMG_0004.CR2"])
    }
}
