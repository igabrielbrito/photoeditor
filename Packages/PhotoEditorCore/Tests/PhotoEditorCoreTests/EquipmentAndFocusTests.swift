import XCTest
@testable import PhotoEditorCore

final class FocusMetricTests: XCTestCase {
    private func checker(size: Int = 64, cell: Int = 4) -> GrayImage {
        var pixels = [UInt8](repeating: 0, count: size * size)
        for y in 0..<size {
            for x in 0..<size where (x / cell + y / cell) % 2 == 0 { pixels[y * size + x] = 220 }
        }
        return GrayImage(width: size, height: size, pixels: pixels)
    }

    private func boxBlur(_ image: GrayImage, radius: Int) -> GrayImage {
        var result = [UInt8](repeating: 0, count: image.width * image.height)
        for y in 0..<image.height {
            for x in 0..<image.width {
                var sum = 0, count = 0
                for dy in -radius...radius {
                    for dx in -radius...radius {
                        let yy = min(max(y + dy, 0), image.height - 1), xx = min(max(x + dx, 0), image.width - 1)
                        sum += Int(image.pixels[yy * image.width + xx])
                        count += 1
                    }
                }
                result[y * image.width + x] = UInt8(sum / count)
            }
        }
        return GrayImage(width: image.width, height: image.height, pixels: result)
    }

    /// Textura aleatória (parecida com detalhes de uma foto).
    private func texture(size: Int = 64) -> GrayImage {
        var generator = SplitMix64(seed: 1)
        let pixels = (0..<(size * size)).map { _ in UInt8(Int.random(in: 40...220, using: &generator)) }
        return GrayImage(width: size, height: size, pixels: pixels)
    }

    func testSharpScoresHigherThanBlurred() throws {
        let sharp = boxBlur(texture(), radius: 1)
        let soft = boxBlur(sharp, radius: 2)
        let sharpFocus = try XCTUnwrap(sharp.focus())
        let softFocus = try XCTUnwrap(soft.focus())
        XCTAssertGreaterThan(sharpFocus, 0.6)
        XCTAssertLessThan(softFocus, sharpFocus - 0.2)
    }

    func testIndependentOfContrast() throws {
        // O mesmo desenho com pouco contraste mede o mesmo foco.
        let strong = boxBlur(texture(), radius: 1)
        let weak = GrayImage(width: strong.width, height: strong.height, pixels: strong.pixels.map { 100 + $0 / 8 })
        XCTAssertEqual(try XCTUnwrap(strong.focus()), try XCTUnwrap(weak.focus()), accuracy: 0.08)
    }

    func testFlatRegionCannotBeJudged() {
        let flat = GrayImage(width: 40, height: 40, pixels: [UInt8](repeating: 128, count: 1600))
        XCTAssertNil(flat.focus())
        XCTAssertNil(checker().focus(in: NormalizedRect(x: 0, y: 0, width: 0.1, height: 0.1)))
    }

    func testToneStats() {
        // Imagem "limpa": algum canal sempre escuro. Com névoa: todos os canais levantados.
        let clean = Synthetic.rgb(color: (200, 40, 30))
        let hazy = Synthetic.rgb(color: (200, 170, 160))
        let gray = GrayImage(width: 40, height: 40, pixels: [UInt8](repeating: 90, count: 1600))
        XCTAssertLessThan(ToneAnalyzer.analyze(gray: gray, color: clean).haze, 0.2)
        XCTAssertGreaterThan(ToneAnalyzer.analyze(gray: gray, color: hazy).haze, 0.55)
        let led = ToneAnalyzer.analyze(gray: gray, color: Synthetic.rgb(color: (40, 60, 250)))
        XCTAssertGreaterThan(led.coloredLights, 0.9)

        var pixels = [UInt8](repeating: 10, count: 1600)
        for index in 800..<1600 { pixels[index] = 245 }
        let tones = GrayImage(width: 40, height: 40, pixels: pixels).toneStats()
        XCTAssertEqual(tones.p95 - tones.p5, (245.0 - 10.0) / 255, accuracy: 0.01)
        XCTAssertEqual(tones.brightLights, 0.5, accuracy: 0.01)
    }
}

final class FocusLevelTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_700_000_000)

    private func photo(_ id: String, camera: String, eyeFocus: Double, index: Int) -> PhotoAnalysis {
        let face = FaceInfo(bounds: NormalizedRect(x: 0.4, y: 0.3, width: 0.14, height: 0.2), captureQuality: 0.6, leftEyeOpenness: 0.3, rightEyeOpenness: 0.3, sharpness: 250, eyeFocus: eyeFocus, faceFocus: eyeFocus)
        return Fixtures.photo(id, sharpness: 420, date: start.addingTimeInterval(Double(index) * 40), camera: camera, faces: [face])
    }

    /// 16 fotos suas (5D3, olhos nítidos) e 8 de voluntários (6D, foco manual, todas mais moles).
    private func event() -> [PhotoAnalysis] {
        var photos: [PhotoAnalysis] = []
        for index in 0..<16 { photos.append(photo("MINE_\(index).CR2", camera: "Canon EOS 5D Mark III", eyeFocus: 0.78 + Double(index % 4) * 0.01, index: index)) }
        for index in 0..<8 { photos.append(photo("VOL_\(index).CR2", camera: "Canon EOS 6D", eyeFocus: 0.44 + Double(index % 3) * 0.01, index: 100 + index)) }
        return photos
    }

    func testVolunteerCameraIsJudgedSeparately() {
        var settings = CullingSettings()
        let perCamera = CullingEngine.evaluate(event(), settings: settings)
        XCTAssertEqual(perCamera["VOL_0.CR2"]?.verdict, .keep)

        settings.focusPerCamera = false
        let together = CullingEngine.evaluate(event(), settings: settings)
        XCTAssertEqual(together["VOL_0.CR2"]?.rejectReasons, [.missedFocus])
    }

    func testFocusBehindTheHeadIsRejected() {
        var photos = event()
        photos[3].faces[0].eyeFocus = 0.35 // foco atrás da cabeça
        let decision = CullingEngine.evaluate(photos, settings: CullingSettings())["MINE_3.CR2"]
        XCTAssertEqual(decision?.rejectReasons, [.missedFocus])
        XCTAssertEqual(decision?.focus ?? 0, 0.35, accuracy: 0.001)
        XCTAssertNotNil(decision?.focusThreshold)
    }

    func testLevelsChangeHowStrictFocusIs() {
        var photos = event()
        photos[5].faces[0].eyeFocus = 0.69 // um pouco mais mole que o normal desta câmera
        var settings = CullingSettings()
        XCTAssertEqual(CullingEngine.evaluate(photos, settings: settings)["MINE_5.CR2"]?.verdict, .keep)
        settings.focusLevel = .strict
        XCTAssertEqual(CullingEngine.evaluate(photos, settings: settings)["MINE_5.CR2"]?.rejectReasons, [.missedFocus])
        settings.focusLevel = .off
        photos[5].faces[0].eyeFocus = 0.1
        XCTAssertEqual(CullingEngine.evaluate(photos, settings: settings)["MINE_5.CR2"]?.verdict, .keep)
    }

    func testFaceTargetUsesFaceFocus() {
        var photos = event()
        photos[2].faces[0].eyeFocus = 0.3 // olho mole, rosto nítido
        var settings = CullingSettings()
        settings.focusTarget = .face
        XCTAssertEqual(CullingEngine.evaluate(photos, settings: settings)["MINE_2.CR2"]?.verdict, .keep)
        settings.focusTarget = .eyes
        XCTAssertEqual(CullingEngine.evaluate(photos, settings: settings)["MINE_2.CR2"]?.verdict, .reject)
    }

    func testBorderline() {
        XCTAssertTrue(CullDecision(verdict: .keep, focus: 0.62, focusThreshold: 0.6).isFocusBorderline)
        XCTAssertFalse(CullDecision(verdict: .keep, focus: 0.8, focusThreshold: 0.6).isFocusBorderline)
    }
}

final class TreeEnsembleTests: XCTestCase {
    func testLearnsAnInteraction() {
        var generator = SplitMix64(seed: 5)
        var rows: [[Double]] = []
        var targets: [Double] = []
        for _ in 0..<400 {
            let a = Double.random(in: 0...1, using: &generator), b = Double.random(in: 0...1, using: &generator), noise = Double.random(in: 0...1, using: &generator)
            rows.append([a, b, noise])
            targets.append(a > 0.5 && b > 0.5 ? 10 : 0)
        }
        let model = TreeEnsemble.fit(rows: rows, targets: targets, parameters: .init(rounds: 80, depth: 3, learningRate: 0.2, minLeaf: 5))
        XCTAssertGreaterThan(model.predict([0.9, 0.9, 0.5]), 7)
        XCTAssertLessThan(model.predict([0.9, 0.1, 0.5]), 3)
        XCTAssertLessThan(model.predict([0.1, 0.9, 0.5]), 3)
        // Sobrevive ao JSON.
        let decoded = try? JSONDecoder().decode(TreeEnsemble.self, from: JSONEncoder().encode(model))
        XCTAssertEqual(decoded?.predict([0.9, 0.9, 0.5]), model.predict([0.9, 0.9, 0.5]))
    }

    func testConstantTargetsGiveConstantModel() {
        let model = TreeEnsemble.fit(rows: [[1], [2], [3], [4]], targets: [5, 5, 5, 5])
        XCTAssertEqual(model.predict([10]), 5, accuracy: 1e-9)
    }
}

/// Exemplos com estilo por equipamento: na 6D você puxa textura; na 70-200, contraste.
enum EquipmentEvent {
    static let preset = LightroomPreset(id: "BASE", name: "Base", settings: DevelopSettings(values: ["ProcessVersion": "15.4", "Texture": "+5", "Contrast2012": "+10", "Clarity2012": "+8"]))

    static func examples(count: Int = 160, seed: UInt64 = 3) -> [ExampleRecord] {
        var generator = SplitMix64(seed: seed)
        return (0..<count).map { index in
            let camera = index % 2 == 0 ? "Canon EOS 5D Mark III" : "Canon EOS 6D"
            let lens = index % 3 == 0 ? "EF70-200mm f/2.8L IS II USM" : "EF35mm f/1.4L USM"
            var print = [Float](repeating: 0, count: 12)
            // Cena e equipamento independentes: as fotos parecidas misturam câmeras e lentes.
            print[(index / 2) % 4] = 2
            print = print.map { $0 + Float(generator.nextGaussian() * 0.3) }
            var settings = preset.settings
            let noise = generator.nextGaussian()
            settings.setNumber("Texture", 5 + (camera.hasSuffix("6D") ? 12 : 0) + noise)
            settings.setNumber("Contrast2012", 10 + (lens.hasPrefix("EF70") ? 8 : 0) + noise)
            settings.setNumber("Clarity2012", 8 + noise)
            var example = ExampleRecord(
                id: "eq\(index)", fileName: String(format: "EQ_%04ld.CR2", index), featurePrint: print, iso: 1600, meanLuma: 0.3,
                asShotTemperature: 4500, asShotTint: 2, cameraModel: camera, presetID: preset.id, settings: settings,
                source: ["A", "B", "C", "D"][(index / 4) % 4]
            )
            example.lensModel = lens
            example.aperture = lens.hasPrefix("EF70") ? 2.8 : 1.4
            example.focalLength = lens.hasPrefix("EF70") ? 135 : 35
            return example
        }
    }
}

final class CorrectorTests: XCTestCase {
    func testLearnsCameraAndLensStyle() throws {
        let examples = EquipmentEvent.examples()
        // As fotos parecidas não sabem do equipamento: preveem o preset para todas.
        let predictions: [DevelopSettings?] = examples.map { _ in EquipmentEvent.preset.settings }
        let folds = examples.indices.map { $0 % 4 }
        let result = CorrectorTrainer.train(examples: examples, predictions: predictions, folds: folds, foldCount: 4)
        let corrector = try XCTUnwrap(result.corrector)
        XCTAssertTrue(corrector.heads.contains { $0.key == "Texture" })
        XCTAssertTrue(corrector.heads.contains { $0.key == "Contrast2012" })
        XCTAssertFalse(corrector.heads.contains { $0.key == "Clarity2012" }) // só ruído: não corrige

        var photo = Fixtures.photo("NEW.CR2", camera: "Canon EOS 6D")
        photo.lensModel = "EF70-200mm f/2.8L IS II USM"
        photo.aperture = 2.8
        photo.focalLength = 135
        let corrections = corrector.corrections(for: photo)
        XCTAssertEqual(corrections["Texture"] ?? 0, 12, accuracy: 3)
        XCTAssertEqual(corrections["Contrast2012"] ?? 0, 8, accuracy: 3)

        let camera = try XCTUnwrap(result.insights.first { $0.kind == .camera && $0.name == "Canon EOS 6D" })
        XCTAssertEqual(camera.adjustments.first?.key, "Texture")
        XCTAssertTrue(result.insights.contains { $0.kind == .lens && $0.name.hasPrefix("EF70") && $0.adjustments.contains { $0.key == "Contrast2012" } })

        // Sobrevive ao JSON.
        let decoded = try JSONDecoder().decode(ResidualCorrector.self, from: JSONEncoder().encode(corrector))
        XCTAssertEqual(decoded.corrections(for: photo)["Texture"] ?? 0, corrections["Texture"] ?? 0, accuracy: 1e-9)
    }

    func testTrainerUsesTheCorrectionWhenItHelps() throws {
        let examples = EquipmentEvent.examples()
        let outcome = try XCTUnwrap(LearningTrainer.run(examples: examples, presets: [EquipmentEvent.preset], settings: EditingSettings(), calibrate: false))
        let corrector = try XCTUnwrap(outcome.corrector)
        XCTAssertFalse(outcome.report.corrections?.isEmpty ?? true)
        XCTAssertFalse(outcome.report.equipment?.isEmpty ?? true)

        var settings = EditingSettings()
        settings.minimumExamples = 20
        settings.method = .neighbors
        let planner = EditPlanner(presets: [EquipmentEvent.preset], examples: examples, settings: settings, corrector: corrector)
        var photo = Fixtures.photo("NEW.CR2", camera: "Canon EOS 6D", print: [2] + [Float](repeating: 0, count: 11))
        photo.lensModel = "EF35mm f/1.4L USM"
        photo.aperture = 1.4
        photo.focalLength = 35
        let plan = planner.plan(for: photo, batch: BatchStats(photos: [photo]))
        XCTAssertGreaterThan(plan.settings.double("Texture")!, 13)
        XCTAssertTrue(plan.notes?.contains(.learnedCorrection) ?? false)

        var mine = photo
        mine.cameraModel = "Canon EOS 5D Mark III"
        XCTAssertLessThan(planner.plan(for: mine, batch: BatchStats(photos: [mine])).settings.double("Texture")!, 9)
    }

    func testNotEnoughExamples() {
        let examples = Array(EquipmentEvent.examples(count: 30))
        let result = CorrectorTrainer.train(examples: examples, predictions: examples.map { _ in EquipmentEvent.preset.settings }, folds: examples.indices.map { $0 % 3 }, foldCount: 3)
        XCTAssertNil(result.corrector)
    }

    func testApplyCorrections() {
        var plan = EditPlan(presetID: nil, settings: DevelopSettings(values: ["Exposure2012": "+0.30", "Texture": "+5", "WhiteBalance": "Custom", "Temperature": "4000"]), source: .examples)
        EditPlanner.apply(["Exposure2012": 0.2, "Texture": 6, "Temperature": 10, "Sharpness": 8], to: &plan, photo: Fixtures.photo("A.CR2", asShot: 4500))
        XCTAssertEqual(plan.settings.double("Exposure2012")!, 0.5, accuracy: 0.001)
        XCTAssertEqual(plan.settings["Texture"], "+11")
        XCTAssertEqual(plan.settings.double("Sharpness")!, 48, accuracy: 0.001)
        // +10 mired a partir de 4000 K = 250 → 260 mired ≈ 3850 K
        XCTAssertEqual(plan.settings.double("Temperature")!, 3850, accuracy: 51)
        XCTAssertTrue(plan.notes?.contains(.learnedCorrection) ?? false)
    }
}

final class SceneWhiteBalanceTests: XCTestCase {
    func testTemperatureIsAlignedWithinTheScene() throws {
        let preset = try LightroomPreset.parse(Fixtures.presetXMP)
        // Você costuma deixar 25 mired mais quente que a câmera.
        let examples = (0..<10).map { index -> ExampleRecord in
            var settings = preset.settings
            settings["WhiteBalance"] = "Custom"
            settings.setNumber("Temperature", Stats.kelvin(fromMired: Stats.mired(4500) + 25))
            return ExampleRecord(id: "w\(index)", fileName: "W\(index).CR2", featurePrint: [0, 0, Float(index) * 0.01], iso: 1600, meanLuma: 0.35, asShotTemperature: 4500, asShotTint: 4, cameraModel: nil, presetID: preset.id, settings: settings)
        }
        var settings = EditingSettings()
        settings.minimumExamples = 5
        settings.doubleCheck = false
        let planner = EditPlanner(presets: [preset], examples: examples, settings: settings)
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        // Mesma cena; a câmera (balanço automático) variou com a plateia.
        let photos = [4400.0, 4500, 4450, 5200].enumerated().map { index, kelvin in
            Fixtures.photo("C\(index).CR2", date: start.addingTimeInterval(Double(index) * 5), print: [0, 0, 0.005 * Float(index)], asShot: kelvin)
        }
        let alone = planner.plan(for: photos[3], batch: BatchStats(photos: photos)).settings.double("Temperature")!
        let plans = planner.planAll(photos, groups: [photos.map(\.id)])
        let aligned = try XCTUnwrap(plans["C3.CR2"]?.settings.double("Temperature"))
        let others = try XCTUnwrap(plans["C0.CR2"]?.settings.double("Temperature"))
        XCTAssertLessThan(abs(aligned - others), abs(alone - others))
        XCTAssertTrue(plans["C3.CR2"]?.notes?.contains(.consistentWhiteBalance) ?? false)
    }
}

final class CorrectionSummaryTests: XCTestCase {
    func testSummarizesWhatYouChanged() {
        let app = DevelopSettings(values: ["Exposure2012": "+0.20", "Temperature": "4500", "Texture": "0"])
        var pairs: [(app: DevelopSettings, appPresetID: String?, final: DevelopSettings, finalPresetID: String?)] = []
        for index in 0..<10 {
            var final = app
            final.setNumber("Exposure2012", 0.5)
            if index < 6 { final.setNumber("Temperature", 4300) }
            if index == 0 { final["ConvertToGrayscale"] = "True" }
            pairs.append((app, "A", final, index == 1 ? "B" : "A"))
        }
        let summary = CorrectionSummary.compute(pairs)
        XCTAssertEqual(summary.photoCount, 10)
        XCTAssertEqual(summary.presetChanged, 1)
        XCTAssertEqual(summary.toMonochrome, 1)
        let exposure = summary.changes.first { $0.key == "Exposure2012" }
        XCTAssertEqual(exposure?.mean ?? 0, 0.3, accuracy: 0.001)
        XCTAssertEqual(exposure?.count, 10)
        XCTAssertEqual(summary.changes.first { $0.key == "Temperature" }?.mean ?? 0, -200, accuracy: 0.001)
        XCTAssertNil(summary.changes.first { $0.key == "Texture" })
    }
}

final class UpdateCatalogTests: XCTestCase {
    func testParsesAssetNames() {
        let parsed = UpdateCatalog.parse(assetName: "PhotoEditor-Dev-0.3.0-build18-sdk27.zip")
        XCTAssertEqual(parsed, .init(appName: "PhotoEditor-Dev", version: "0.3.0", build: 18, variant: "sdk27"))
        XCTAssertEqual(UpdateCatalog.parse(assetName: "PhotoEditor-1.2.0-build40-sdk26.zip")?.appName, "PhotoEditor")
        XCTAssertNil(UpdateCatalog.parse(assetName: "capturas.zip"))
        XCTAssertNil(UpdateCatalog.parse(assetName: "PhotoEditor-Dev-0.3.0-build18-sdk27.dmg"))
    }

    func testComparesVersions() {
        XCTAssertTrue(UpdateCatalog.isNewer(version: "0.4.0", build: 1, than: "0.3.9", currentBuild: 90))
        XCTAssertTrue(UpdateCatalog.isNewer(version: "0.3.0", build: 19, than: "0.3.0", currentBuild: 18))
        XCTAssertFalse(UpdateCatalog.isNewer(version: "0.3.0", build: 18, than: "0.3.0", currentBuild: 18))
        XCTAssertFalse(UpdateCatalog.isNewer(version: "0.2.9", build: 99, than: "0.3.0", currentBuild: 1))
        XCTAssertTrue(UpdateCatalog.isNewer(version: "1.0", build: 1, than: "0.9.9", currentBuild: 1))
    }

    func testPicksTheRightFile() throws {
        let json = """
        {"name": "PhotoEditor Dev 0.4.0 (build 25)", "assets": [
          {"name": "PhotoEditor-Dev-0.4.0-build25-sdk26.zip", "browser_download_url": "https://example.com/a26.zip", "size": 10},
          {"name": "PhotoEditor-Dev-0.4.0-build25-sdk27.zip", "browser_download_url": "https://example.com/a27.zip", "size": 11, "digest": "sha256:\(String(repeating: "Ab", count: 32))"},
          {"name": "PhotoEditor-Dev-0.3.0-build18-sdk27.zip", "browser_download_url": "https://example.com/old.zip"},
          {"name": "PhotoEditor-0.4.0-build25-sdk27.zip", "browser_download_url": "https://example.com/prod.zip"}
        ]}
        """
        let release = try XCTUnwrap(UpdateCatalog.release(fromGitHubJSON: Data(json.utf8), appName: "PhotoEditor-Dev"))
        XCTAssertEqual(release.assetName, "PhotoEditor-Dev-0.4.0-build25-sdk27.zip")
        XCTAssertEqual(release.build, 25)
        XCTAssertEqual(release.size, 11)
        XCTAssertEqual(release.checksum, String(repeating: "ab", count: 32))
        XCTAssertNil(UpdateCatalog.release(fromGitHubJSON: Data(json.utf8), appName: "PhotoEditor")?.checksum)
        XCTAssertEqual(UpdateCatalog.release(fromGitHubJSON: Data(json.utf8), appName: "PhotoEditor")?.downloadURL.absoluteString, "https://example.com/prod.zip")
        XCTAssertEqual(UpdateCatalog.release(fromGitHubJSON: Data(json.utf8), appName: "PhotoEditor-Dev", preferredVariants: ["sdk26"])?.downloadURL.absoluteString, "https://example.com/a26.zip")
        XCTAssertNil(UpdateCatalog.release(fromGitHubJSON: Data("{}".utf8), appName: "PhotoEditor-Dev"))
    }

    /// Sem o código do GitHub, ou com um diferente, o app não instala.
    func testOnlyAcceptsThePublishedFile() {
        let code = String(repeating: "0f", count: 32)
        var release = AppRelease(version: "1.0.0", build: 1, assetName: "a.zip", downloadURL: URL(fileURLWithPath: "/a.zip"), checksum: code)
        XCTAssertTrue(release.accepts(sha256: code.uppercased()))
        XCTAssertFalse(release.accepts(sha256: String(repeating: "00", count: 32)))
        release.checksum = nil
        XCTAssertFalse(release.accepts(sha256: code))
        XCTAssertNil(UpdateCatalog.checksum(nil))
        XCTAssertNil(UpdateCatalog.checksum("md5:\(code)"))
        XCTAssertNil(UpdateCatalog.checksum("sha256:123"))
        XCTAssertNil(UpdateCatalog.checksum("sha256:" + String(repeating: "zz", count: 32)))
    }

    func testReadsWhatIsNew() {
        let body = """
        ## O que mudou

        ### Nada se perde
        - **Espaço conferido antes.** O app avisa
          quando as fotos não cabem.
        - Segundo item.

        ### Sem itens

        ### Lightroom
        - Só um.

        ---
        Última versão de desenvolvimento.
        - isto não é novidade
        """
        XCTAssertEqual(ReleaseNote.read(body), [
            ReleaseNote(title: "Nada se perde", items: ["**Espaço conferido antes.** O app avisa quando as fotos não cabem.", "Segundo item."]),
            ReleaseNote(title: "Lightroom", items: ["Só um."]),
        ])
        XCTAssertEqual(ReleaseNote.read("## O que mudou\r\n- Direto\r\n## Outra coisa\r\n- fora"), [ReleaseNote(title: "", items: ["Direto"])])
        XCTAssertEqual(ReleaseNote.read("Última versão de desenvolvimento."), [])
        XCTAssertEqual(ReleaseNote.read(nil), [])
    }
}

final class NewFieldsCompatibilityTests: XCTestCase {
    func testOldSettingsAndExamplesDecode() throws {
        let culling = try JSONDecoder().decode(CullingSettings.self, from: Data(#"{"rigor":"strict"}"#.utf8))
        XCTAssertEqual(culling.focusLevel, .normal)
        XCTAssertEqual(culling.focusTarget, .eyes)
        XCTAssertTrue(culling.focusPerCamera)

        let example = ExampleRecord(id: "x", fileName: "X.CR2", featurePrint: [1, 2], iso: 100, meanLuma: 0.3, asShotTemperature: nil, asShotTint: nil, cameraModel: "C", presetID: nil, settings: .empty)
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(example)) as! [String: Any]
        json.removeValue(forKey: "lensModel")
        let decoded = try JSONDecoder().decode(ExampleRecord.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(decoded.lensModel)
        XCTAssertEqual(decoded.analysis.sharpness, 0)

        let session = try JSONDecoder().decode(ImportSession.self, from: JSONEncoder().encode(ImportSession(eventName: "E", folderPath: "/tmp", profileID: UUID(), eventDate: Date())))
        XCTAssertNil(session.cullingOverride)
        XCTAssertNil(session.learnedAt)
    }
}

final class BurstFullResolutionTests: XCTestCase {
    func testSharpestEyesWinTheBurstWhenCheckedAtFullResolution() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let print: [Float] = [0.2, 0.1, 0.3]
        var photos: [PhotoAnalysis] = []
        for (offset, full) in [0.55, 0.71, 0.6].enumerated() {
            let face = FaceInfo(bounds: NormalizedRect(x: 0.4, y: 0.3, width: 0.14, height: 0.2), captureQuality: 0.6, leftEyeOpenness: 0.3, rightEyeOpenness: 0.3, sharpness: 240, eyeFocus: 0.7, faceFocus: 0.7, eyeFocusFull: full)
            photos.append(Fixtures.photo("B\(offset).CR2", sharpness: 480, date: start.addingTimeInterval(Double(offset) * 0.3), faces: [face], print: print))
        }
        let decisions = CullingEngine.evaluate(photos, settings: CullingSettings())
        XCTAssertEqual(decisions["B1.CR2"]?.isSequencePick, true)
        XCTAssertEqual(decisions["B0.CR2"]?.rejectReasons, [.duplicate])
    }
}
