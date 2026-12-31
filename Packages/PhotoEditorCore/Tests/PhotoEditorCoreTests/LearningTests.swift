import XCTest
@testable import PhotoEditorCore

/// Dados sintéticos com regras conhecidas, para conferir se o aprendizado
/// descobre as regras sozinho.
enum SyntheticEvent {
    static let warm = LightroomPreset(id: "WARM", name: "Palco Quente", group: "Cultos", settings: DevelopSettings(values: [
        "ProcessVersion": "15.4", "Exposure2012": "+0.20", "HueAdjustmentOrange": "-10", "SaturationAdjustmentBlue": "-20", "ColorGradeMidtoneHue": "40"
    ]))
    static let cold = LightroomPreset(id: "COLD", name: "Palco Frio", group: "Cultos", settings: DevelopSettings(values: [
        "ProcessVersion": "15.4", "Exposure2012": "-0.10", "HueAdjustmentOrange": "+15", "SaturationAdjustmentBlue": "+10", "ColorGradeMidtoneHue": "210"
    ]))

    /// Cena "quente" → preset WARM; cena "fria" → COLD. A exposição final
    /// depende do brilho (fotos escuras recebem mais exposição) e a
    /// temperatura final é sempre ~25 mired mais quente que a da câmera.
    static func examples(count: Int, sources: [String] = ["Culto A", "Culto B", "Culto C"], dimension: Int = 24, seed: UInt64 = 1, denoiseAboveISO: Double? = nil) -> [ExampleRecord] {
        var generator = SplitMix64(seed: seed)
        var warmCenter = [Float](repeating: 0, count: dimension)
        var coldCenter = [Float](repeating: 0, count: dimension)
        warmCenter[0] = 3
        warmCenter[1] = 1
        coldCenter[0] = -3
        coldCenter[2] = 1
        var result: [ExampleRecord] = []
        for index in 0..<count {
            let isWarm = index % 2 == 0
            let center = isWarm ? warmCenter : coldCenter
            let print = center.map { $0 + Float(generator.nextGaussian() * 0.3) }
            let luma = Double.random(in: 0.15...0.5, using: &generator)
            let iso = [800.0, 1600, 3200, 6400][Int.random(in: 0..<4, using: &generator)]
            let asShot = Double.random(in: 3500...5500, using: &generator)
            let preset = isWarm ? warm : cold
            var settings = preset.settings
            let delta = 0.7 - 1.6 * luma
            settings.setNumber("Exposure2012", (preset.settings.double("Exposure2012") ?? 0) + delta)
            settings["WhiteBalance"] = "Custom"
            settings.setNumber("Temperature", Stats.kelvin(fromMired: Stats.mired(asShot) + 25))
            settings.setNumber("Tint", 8)
            let denoise = denoiseAboveISO.map { iso >= $0 }
            result.append(ExampleRecord(
                id: "ex\(seed)-\(index)",
                fileName: String(format: "IMG_%04ld.CR2", index),
                featurePrint: print,
                iso: iso,
                meanLuma: luma,
                asShotTemperature: asShot,
                asShotTint: 2,
                cameraModel: "Canon EOS 5D Mark III",
                presetID: preset.id,
                settings: settings,
                source: sources[index % sources.count],
                usedDenoise: denoise
            ))
        }
        return result
    }

    static func photo(warm: Bool, luma: Double, iso: Double = 1600, asShot: Double = 4500, dimension: Int = 24) -> PhotoAnalysis {
        var print = [Float](repeating: 0, count: dimension)
        print[0] = warm ? 3 : -3
        print[warm ? 1 : 2] = 1
        return PhotoAnalysis(
            id: "NEW.CR2",
            iso: iso,
            asShotTemperature: asShot,
            asShotTint: 2,
            sharpness: 300,
            exposure: ExposureStats(meanLuma: luma, highlightClip: 0, shadowClip: 0),
            featurePrint: print
        )
    }
}

final class LinearAlgebraTests: XCTestCase {
    func testSolveSymmetric() throws {
        let a = Matrix(rows: 2, columns: 2, values: [4, 1, 1, 3])
        let x = try XCTUnwrap(LinearAlgebra.solveSymmetric(a, [1, 2]))
        XCTAssertEqual(x[0], 1.0 / 11, accuracy: 1e-9)
        XCTAssertEqual(x[1], 7.0 / 11, accuracy: 1e-9)
    }

    func testSymmetricEigen() {
        let a = Matrix(rows: 2, columns: 2, values: [2, 1, 1, 2])
        let result = LinearAlgebra.symmetricEigen(a)
        XCTAssertEqual(result.values[0], 3, accuracy: 1e-9)
        XCTAssertEqual(result.values[1], 1, accuracy: 1e-9)
        XCTAssertEqual(abs(result.vectors[0, 0]), 1 / 2.0.squareRoot(), accuracy: 1e-6)
    }

    func testOrthonormalize() {
        let m = Matrix(rows: 3, columns: 2, values: [1, 1, 0, 1, 0, 0])
        let q = LinearAlgebra.orthonormalizeColumns(m)
        let dot = (0..<3).reduce(0.0) { $0 + q[$1, 0] * q[$1, 1] }
        XCTAssertEqual(dot, 0, accuracy: 1e-9)
        XCTAssertEqual((0..<3).reduce(0.0) { $0 + q[$1, 1] * q[$1, 1] }, 1, accuracy: 1e-9)
    }

    func testFeatureEncoderFindsMainDirection() throws {
        let examples = SyntheticEvent.examples(count: 60)
        let encoder = try XCTUnwrap(FeatureEncoder.fit(examples.map(LearningInput.init), components: 4))
        // A principal diferença entre as cenas está na coordenada 0.
        XCTAssertGreaterThan(abs(encoder.components[0][0]), 0.9)
        let warm = try XCTUnwrap(encoder.encode(LearningInput(SyntheticEvent.photo(warm: true, luma: 0.3))!))
        let cold = try XCTUnwrap(encoder.encode(LearningInput(SyntheticEvent.photo(warm: false, luma: 0.3))!))
        XCTAssertEqual(warm.count, encoder.dimension)
        XCTAssertGreaterThan(abs(warm[0] - cold[0]), 1.5)
        // Outra versão da "impressão digital" (tamanho diferente) não é usada.
        XCTAssertNil(encoder.encode(LearningInput(featurePrint: [1, 2], iso: nil, meanLuma: 0.3, asShotTemperature: nil, asShotTint: nil)))
    }
}

final class TrainedModelTests: XCTestCase {
    func testModelLearnsPresetExposureAndWhiteBalance() throws {
        let examples = SyntheticEvent.examples(count: 120)
        let presets = [SyntheticEvent.warm, SyntheticEvent.cold]
        let model = try XCTUnwrap(TrainedModel.train(examples: examples, presets: presets))
        XCTAssertEqual(Set(model.classes), ["WARM", "COLD"])
        XCTAssertTrue(model.targetKeys.contains("Exposure2012"))
        XCTAssertTrue(model.targetKeys.contains("Temperature"))

        for (warm, luma) in [(true, 0.2), (true, 0.45), (false, 0.25), (false, 0.4)] {
            let photo = SyntheticEvent.photo(warm: warm, luma: luma)
            let prediction = try XCTUnwrap(model.predict(LearningInput(photo)!, presets: presets))
            let preset = warm ? SyntheticEvent.warm : SyntheticEvent.cold
            XCTAssertEqual(prediction.presetID, preset.id)
            let expected = (preset.settings.double("Exposure2012") ?? 0) + 0.7 - 1.6 * luma
            XCTAssertEqual(prediction.values["Exposure2012"]!, expected, accuracy: 0.12)
            let expectedTemperature = Stats.kelvin(fromMired: Stats.mired(4500) + 25)
            XCTAssertEqual(prediction.temperature!, expectedTemperature, accuracy: 120)
        }
    }

    func testModelSurvivesJSONRoundTrip() throws {
        let model = try XCTUnwrap(TrainedModel.train(examples: SyntheticEvent.examples(count: 40), presets: [SyntheticEvent.warm, SyntheticEvent.cold]))
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let copy = try decoder.decode(TrainedModel.self, from: encoder.encode(model))
        let input = LearningInput(SyntheticEvent.photo(warm: true, luma: 0.3))!
        XCTAssertEqual(copy.predict(input, presets: [SyntheticEvent.warm])?.presetID, model.predict(input, presets: [SyntheticEvent.warm])?.presetID)
    }

    func testNotEnoughDataGivesNoModel() {
        XCTAssertNil(TrainedModel.train(examples: SyntheticEvent.examples(count: 6), presets: [SyntheticEvent.warm, SyntheticEvent.cold]))
    }
}

final class PlannerMethodTests: XCTestCase {
    private func planner(_ method: PredictionMethod, examples: [ExampleRecord], model: TrainedModel?, isoWeight: Double? = nil) -> EditPlanner {
        var settings = EditingSettings()
        settings.minimumExamples = 10
        settings.method = method
        if let isoWeight { settings.neighborWeights.iso = isoWeight }
        return EditPlanner(presets: [SyntheticEvent.warm, SyntheticEvent.cold], examples: examples, settings: settings, model: model, preferredMethod: .combined)
    }

    func testAllMethodsPickTheRightPreset() throws {
        let examples = SyntheticEvent.examples(count: 80)
        let model = TrainedModel.train(examples: examples, presets: [SyntheticEvent.warm, SyntheticEvent.cold])
        XCTAssertNotNil(model)
        for method in [PredictionMethod.neighbors, .model, .combined, .automatic] {
            let p = planner(method, examples: examples, model: model)
            let plan = p.plan(for: SyntheticEvent.photo(warm: false, luma: 0.3), batch: BatchStats(medianLinearLuma: 0.1, medianAsShotMired: nil))
            XCTAssertEqual(plan.presetID, "COLD", "método \(method)")
            XCTAssertEqual(plan.source, .examples)
            XCTAssertEqual(plan.settings["ColorGradeMidtoneHue"], "210")
        }
        XCTAssertEqual(planner(.automatic, examples: examples, model: model).resolvedMethod, .combined)
        XCTAssertEqual(planner(.model, examples: examples, model: nil).resolvedMethod, .neighbors)
    }

    func testSuggestsDenoiseLikeYouDo() {
        let examples = SyntheticEvent.examples(count: 80, denoiseAboveISO: 3200)
        // Com peso alto no ISO (o que a calibração descobriria nesses dados).
        let p = planner(.neighbors, examples: examples, model: nil, isoWeight: 1.0)
        let highISO = p.plan(for: SyntheticEvent.photo(warm: true, luma: 0.3, iso: 6400), batch: BatchStats(medianLinearLuma: 0.1, medianAsShotMired: nil))
        let lowISO = p.plan(for: SyntheticEvent.photo(warm: true, luma: 0.3, iso: 800), batch: BatchStats(medianLinearLuma: 0.1, medianAsShotMired: nil))
        XCTAssertEqual(highISO.denoiseSuggested, true)
        XCTAssertEqual(lowISO.denoiseSuggested, false)
        let sidecar = SidecarComposer.compose(decision: nil, plan: highISO, output: OutputSettings(writeKeywords: true), creatorTool: "PhotoEditor")
        XCTAssertTrue(sidecar.keywords.contains(SidecarComposer.denoiseKeyword))
    }
}

final class LearningTrainerTests: XCTestCase {
    func testTrainerEvaluatesByEventAndBeatsTheBaseline() throws {
        let examples = SyntheticEvent.examples(count: 72)
        var settings = EditingSettings()
        settings.defaultPresetID = SyntheticEvent.warm.id
        var stages: [String] = []
        let outcome = try XCTUnwrap(LearningTrainer.run(examples: examples, presets: [SyntheticEvent.warm, SyntheticEvent.cold], settings: settings, calibrate: true) { stage, _ in
            if stages.last != stage { stages.append(stage) }
        })
        let report = outcome.report
        XCTAssertTrue(report.groupedByEvent)
        XCTAssertEqual(report.eventCount, 3)
        XCTAssertEqual(report.exampleCount, 72)
        XCTAssertTrue(report.modelTrained)
        XCTAssertNotNil(outcome.model)
        let best = try XCTUnwrap(report.best)
        XCTAssertGreaterThan(best.presetAccuracy ?? 0, 0.9)
        XCTAssertLessThan(best.exposureError ?? 1, 0.15)
        // Sem aprendizado (só o preset padrão), o erro é bem maior.
        XCTAssertGreaterThan(report.baseline.exposureError ?? 0, (best.exposureError ?? 0) * 2)
        XCTAssertEqual(report.perPreset.count, 2)
        XCTAssertTrue(stages.contains("Calibrando a comparação"))
        XCTAssertEqual(stages.last, "Pronto")
        // O relatório pode ser salvo.
        XCTAssertNoThrow(try JSONEncoder().encode(report))
    }

    func testTooFewExamples() {
        XCTAssertNil(LearningTrainer.run(examples: SyntheticEvent.examples(count: 10), presets: [SyntheticEvent.warm], settings: EditingSettings()))
    }

    func testFoldsWithoutEventsAreRandom() {
        let examples = SyntheticEvent.examples(count: 30, sources: [""])
        let folds = LearningTrainer.makeFolds(examples)
        XCTAssertFalse(folds.grouped)
        XCTAssertEqual(Set(folds.assignment).count, folds.count)
    }
}

final class AuxiliarySidecarTests: XCTestCase {
    func testReadsTextXMP() {
        let xml = """
        <x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
        <rdf:Description rdf:about="" xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/" crs:DenoiseAmount="50" crs:Exposure2012="+0.10"/>
        </rdf:RDF></x:xmpmeta>
        """
        let contents = AuxiliarySidecar.read(Data(xml.utf8))
        XCTAssertTrue(contents.isStructured)
        XCTAssertTrue(contents.mentionsDenoise)
        XCTAssertEqual(contents.settings["DenoiseAmount"], "50")
        XCTAssertTrue(AuxiliarySidecar.usesDenoise(contents.settings))
    }

    func testFindsAttributesInsideBinaryData() {
        var data = Data([0x00, 0x01, 0xFF, 0x10])
        data += Data(#"junk crs:EnhanceDenoiseLumaAmount="40" more crs:Texture="+12" "#.utf8)
        data += Data([0x00, 0x00, 0x9A])
        let contents = AuxiliarySidecar.read(data)
        XCTAssertTrue(contents.isStructured)
        XCTAssertTrue(contents.mentionsDenoise)
        XCTAssertEqual(contents.settings["EnhanceDenoiseLumaAmount"], "40")
        XCTAssertEqual(contents.settings["Texture"], "+12")
    }

    func testUnknownBinaryOnlyDetectsDenoise() {
        let contents = AuxiliarySidecar.read(Data([0x01, 0x02]) + Data("AIDenoise".utf8))
        XCTAssertFalse(contents.isStructured)
        XCTAssertTrue(contents.mentionsDenoise)
    }

    func testDenoiseOffIsNotUsage() {
        XCTAssertFalse(AuxiliarySidecar.usesDenoise(DevelopSettings(values: ["DenoiseAmount": "0"])))
        XCTAssertFalse(AuxiliarySidecar.usesDenoise(DevelopSettings(values: ["EnhanceDenoiseAlreadyApplied": "False"])))
        XCTAssertFalse(AuxiliarySidecar.usesDenoise(DevelopSettings(values: ["Exposure2012": "+1.00"])))
    }
}

final class LiveAndTimingTests: XCTestCase {
    func testRunningBlurDetector() {
        var detector = RunningBlurDetector()
        for value in [300.0, 320, 280, 310, 305, 295, 330, 290, 315] {
            XCTAssertFalse(detector.add(value))
        }
        XCTAssertTrue(detector.add(30))
        XCTAssertTrue(detector.add(5))
        XCTAssertFalse(detector.add(300))
    }

    func testTimingsAddUpAcrossParts() {
        var event = ImportSession(eventName: "Culto", folderPath: "/tmp/culto", profileID: UUID(), eventDate: Date())
        for (seconds, files, bytes) in [(60.0, 300, Int64(6_000_000_000)), (40.0, 200, Int64(4_000_000_000))] {
            event.addTimings { $0.copySeconds += seconds; $0.copiedFiles += files; $0.copiedBytes += bytes }
            event.addTimings { $0.analysisSeconds += seconds * 1.5; $0.analyzedPhotos += files }
        }
        let total = event.timings!
        XCTAssertEqual(total.copiedFiles, 500)
        XCTAssertEqual(total.totalSeconds, 250)
        XCTAssertEqual(total.copySpeed!, 100_000_000, accuracy: 1)
        XCTAssertEqual(total.photosPerSecond!, 500.0 / 150, accuracy: 0.001)
    }
}

/// A precisão que o app mostra é a do que chega ao Lightroom, em eventos que
/// ele não viu.
final class FinalResultTests: XCTestCase {
    private let preset = LightroomPreset(id: "cor", name: "Cor", settings: DevelopSettings(values: ["Exposure2012": "+0.10", "HueAdjustmentOrange": "-6", "SaturationAdjustmentBlue": "-20", "ParametricShadows": "+5"]))
    private let start = Date(timeIntervalSince1970: 1_700_000_000)

    /// Cenas de 6 fotos, cada uma com a sua luz. O branco automático varia de
    /// foto em foto; você deixou a mesma temperatura na cena inteira.
    private func event(_ name: String, day: Int, scenes: Int, preset: LightroomPreset? = nil, seed: UInt64) -> [ExampleRecord] {
        let preset = preset ?? self.preset
        var generator = SplitMix64(seed: seed)
        return (0..<scenes * 6).map { index in
            let scene = index / 6
            let light = 3600 + Double(scene % 5) * 250
            var photo = Fixtures.photo(String(format: "IMG_%04ld.CR2", index + 1), date: start.addingTimeInterval(Double(day) * 86400 + Double(scene) * 600 + Double(index % 6) * 4), print: [Float(scene % 5), Float(scene % 3) * 0.7, Float(generator.nextGaussian() * 0.03)], asShot: Stats.kelvin(fromMired: Stats.mired(light) + generator.nextGaussian() * 9))
            photo.asShotTint = 4
            photo.shutterSeconds = 1.0 / 200
            photo.aperture = 2.8
            photo.meteringVersion = 2
            photo.subject = SubjectStats(source: .faces, coverage: 0.1, meanLuma: 0.4, p95Luma: 0.6, faceLuma: Double.random(in: 0.25...0.6, using: &generator), backgroundLuma: 0.25)
            var settings = preset.settings
            settings.setNumber("Exposure2012", 0.3)
            settings["WhiteBalance"] = "Custom"
            settings.setNumber("Temperature", (Stats.kelvin(fromMired: Stats.mired(light) - 15) / 50).rounded() * 50)
            settings.setNumber("Tint", 8)
            return ExampleRecord(id: "\(name)-\(index)", analysis: photo, featurePrint: photo.featurePrint!, presetID: preset.id, settings: settings, source: name)
        }
    }

    private func run(_ examples: [ExampleRecord], presets: [LightroomPreset]? = nil, change: (inout EditingSettings) -> Void = { _ in }) throws -> LearningReport {
        var settings = EditingSettings()
        settings.defaultPresetID = preset.id
        change(&settings)
        return try XCTUnwrap(LearningTrainer.run(examples: examples, presets: presets ?? [preset], settings: settings, calibrate: false, now: start.addingTimeInterval(86400 * 40), context: PlanningContext(recency: .off))).report
    }

    func testMeasuresWhatReachesLightroom() throws {
        let examples = event("A", day: 0, scenes: 6, seed: 1) + event("B", day: 7, scenes: 6, seed: 2) + event("C", day: 14, scenes: 6, seed: 3)
        let whole = try run(examples)
        let alone = try run(examples) { $0.consistentScenes = false }
        XCTAssertEqual(whole.measurement, LearningReport.currentMeasurement)
        XCTAssertFalse(whole.isOutdated)
        // A mesma temperatura na cena inteira: o erro de foto em foto some.
        let neighbors = try XCTUnwrap(whole.metrics(for: .neighbors)?.temperatureMiredError), single = try XCTUnwrap(alone.metrics(for: .neighbors)?.temperatureMiredError)
        XCTAssertLessThan(neighbors, single * 0.75)
        XCTAssertLessThanOrEqual(try XCTUnwrap(whole.best).score, try XCTUnwrap(alone.best).score)
    }

    /// O evento medido não ensina nada para a própria medida.
    func testTheMeasuredEventIsNeverInTheTraining() throws {
        var other = preset
        other.id = "outro"
        other.name = "Outro"
        other.settings["HueAdjustmentOrange"] = "+25"
        other.settings["SaturationAdjustmentBlue"] = "+18"
        // As mesmas cenas, um preset em cada evento: sem ver o evento, não há como acertar.
        let report = try run(event("A", day: 0, scenes: 5, seed: 1) + event("B", day: 7, scenes: 5, preset: other, seed: 1), presets: [preset, other])
        XCTAssertTrue(report.groupedByEvent)
        XCTAssertEqual(report.folds, 2)
        XCTAssertEqual(report.results.map { $0.metrics.presetAccuracy }, Array(repeating: 0, count: report.results.count))
    }

    func testOneEventIsSplitByScene() {
        let examples = event("A", day: 0, scenes: 12, seed: 4)
        let photos = examples.map(\.analysis)
        let scenes = LearningTrainer.scenes(of: examples, photos: photos).flatMap(\.scenes)
        XCTAssertEqual(scenes.map(\.count), Array(repeating: 6, count: 12))
        let folds = LearningTrainer.makeFolds(examples, scenes: scenes)
        XCTAssertFalse(folds.grouped)
        XCTAssertEqual(Set(folds.assignment).count, 5)
        for scene in scenes { XCTAssertEqual(Set(scene.map { folds.assignment[$0] }).count, 1) }
        // Uma cena só: não há como separar por cena, separa por foto.
        XCTAssertEqual(Set(LearningTrainer.makeFolds(examples, scenes: [Array(examples.indices)]).assignment).count, 5)
    }

    func testTheSampleKeepsWholeScenes() {
        let examples = event("A", day: 0, scenes: 20, seed: 5) + event("B", day: 7, scenes: 20, seed: 6)
        let sample = LearningTrainer.pick(examples, limit: 60)
        XCTAssertEqual(sample.count, 60)
        let scenes = LearningTrainer.scenes(of: sample, photos: sample.map(\.analysis)).flatMap(\.scenes)
        XCTAssertEqual(scenes.count, 10)
        XCTAssertTrue(scenes.allSatisfy { $0.count == 6 })
        XCTAssertEqual(LearningTrainer.pick(examples, limit: 60).map(\.id), sample.map(\.id))
    }

    /// Depois de uma mudança no macOS, só se comparam impressões da mesma conta.
    func testMixedPrintsAreNotCompared() throws {
        var examples = event("A", day: 0, scenes: 5, seed: 1) + event("B", day: 7, scenes: 5, seed: 2) + event("C", day: 14, scenes: 5, seed: 3)
        for index in examples.indices { examples[index].printRevision = index < 30 ? 3 : 2 }
        XCTAssertEqual(LearningTrainer.comparable(examples).count, 60)
        // Vale a conta que este Mac faz agora, mesmo com menos fotos.
        XCTAssertEqual(LearningTrainer.comparable(examples, revision: 3).count, 30)
        XCTAssertEqual(LearningTrainer.comparable(examples, revision: 4).count, 60)
        let report = try run(examples)
        XCTAssertEqual(report.exampleCount, 90)
        XCTAssertEqual(report.evaluatedCount, 60)
    }
}
