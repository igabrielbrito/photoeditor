import XCTest
@testable import PhotoEditorCore

/// Rajadas, dois fotógrafos ao mesmo tempo e o momento que só tem uma foto.
final class MomentsTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 820_000_000)
    private let five = "Canon EOS 5D Mark III", six = "Canon EOS 6D"

    /// Uma foto da cena `scene` (cenas diferentes não se parecem).
    private func photo(_ id: String, at seconds: Double, camera: String? = nil, serial: String? = nil, scene: Float, drift: Float = 0, sharpness: Double = 400) -> PhotoAnalysis {
        var photo = PhotoAnalysis(id: id, captureDate: start.addingTimeInterval(seconds), cameraModel: camera ?? five, sharpness: sharpness, exposure: ExposureStats(meanLuma: 0.4, highlightClip: 0, shadowClip: 0), featurePrint: [scene * 3, drift, 0.2])
        photo.cameraSerial = serial
        return photo
    }

    /// Rajadas de 4 fotos, uma a cada 20 segundos.
    private func bursts(_ count: Int, name: String, camera: String, serial: String? = nil, offset: Double, scene: Float) -> [PhotoAnalysis] {
        (0..<count).flatMap { burst in
            (0..<4).map { photo("\(name)_\(burst)_\($0).CR2", at: offset + Double(burst) * 20 + Double($0) * 0.3, camera: camera, serial: serial, scene: scene + Float(burst)) }
        }
    }

    private func repeated(_ photos: [PhotoAnalysis]) -> Int {
        CullingEngine.evaluate(photos, settings: CullingSettings()).values.filter { $0.rejectReasons.contains(.duplicate) }.count
    }

    func testTwoPhotographersAtTheSameTime() {
        let mine = bursts(10, name: "A", camera: five, offset: 0, scene: 0)
        let theirs = bursts(10, name: "B", camera: six, offset: 0.15, scene: 100)
        XCTAssertEqual(repeated(mine), 30)
        XCTAssertEqual(repeated(theirs), 30)
        // Intercaladas no relógio: as mesmas repetidas.
        XCTAssertEqual(repeated(mine + theirs), 60)
        XCTAssertEqual(repeated((mine + theirs).shuffled()), 60)
        // Dois corpos do mesmo modelo.
        let twin = bursts(10, name: "C", camera: five, serial: "222", offset: 0.15, scene: 100)
        let first = mine.map { photo -> PhotoAnalysis in var photo = photo; photo.cameraSerial = "111"; return photo }
        XCTAssertEqual(repeated(first + twin), 60)
        // As escolhas não dependem da ordem em que as fotos chegam.
        let one = CullingEngine.evaluate(mine + theirs, settings: CullingSettings()), other = CullingEngine.evaluate(theirs + mine, settings: CullingSettings())
        XCTAssertEqual(one.filter { $0.value.verdict == .keep }.keys.sorted(), other.filter { $0.value.verdict == .keep }.keys.sorted())
    }

    func testLongSceneIsNotOneSequence() {
        // 40 fotos em 70 segundos, mudando aos poucos.
        let slow = (0..<40).map { photo("S_\($0).CR2", at: Double($0) * 1.75, scene: 0, drift: Float($0) * 0.08) }
        let groups = SequenceGrouper.sequences(slow, settings: CullingSettings())
        XCTAssertGreaterThanOrEqual(groups.count, 4)
        XCTAssertEqual(groups.joined().map { $0 }, slow.map(\.id))
        let kept = CullingEngine.evaluate(slow, settings: CullingSettings()).values.filter { $0.verdict == .keep }.count
        XCTAssertEqual(kept, groups.count)
        // Parada na mesma cena por um minuto: uma a cada 10 segundos.
        let still = (0..<61).map { photo("P_\($0).CR2", at: Double($0), scene: 0) }
        XCTAssertEqual(SequenceGrouper.sequences(still, settings: CullingSettings()).count, 6)
        // Uma rajada de verdade continua uma só.
        let burst = (0..<24).map { photo("R_\($0).CR2", at: Double($0) / 6, scene: 0) }
        XCTAssertEqual(SequenceGrouper.sequences(burst, settings: CullingSettings()).count, 1)
    }

    func testPrintsFromDifferentVersionsAreNotCompared() {
        var old = photo("A.CR2", at: 0, scene: 0), new = photo("B.CR2", at: 1.5, scene: 0)
        XCTAssertEqual(SequenceGrouper.group([old, new], maxGapSeconds: 2, maxDistance: 0.6).count, 1)
        old.printRevision = 1
        new.printRevision = 2
        XCTAssertEqual(SequenceGrouper.group([old, new], maxGapSeconds: 2, maxDistance: 0.6).count, 2)
        // Tão perto uma da outra, é a mesma rajada.
        new.captureDate = start.addingTimeInterval(0.2)
        XCTAssertEqual(SequenceGrouper.group([old, new], maxGapSeconds: 2, maxDistance: 0.6).count, 1)
    }

    /// Um evento com fotos boas, uma cena por minuto.
    private func goodEvent() -> [PhotoAnalysis] {
        (0..<20).map { photo(String(format: "G_%02ld.CR2", $0), at: Double($0) * 60, scene: Float($0), sharpness: 300 + Double($0) * 10) }
    }

    private func select(_ photos: [PhotoAnalysis], _ change: (inout CullingSettings) -> Void = { _ in }) -> [String: CullDecision] {
        var settings = CullingSettings()
        change(&settings)
        return EventProcessor.select(photos, settings: settings, output: OutputSettings(), learned: nil)
    }

    func testTheOnlyPhotoOfAMomentStays() throws {
        var photos = goodEvent()
        // A única foto de alguém, tremida.
        photos.append(photo("UNICA.CR2", at: 2000, scene: 500, sharpness: 12))
        // Um momento com três fotos, todas tremidas: fica a melhor.
        photos.append(photo("M1.CR2", at: 3000, scene: 600, sharpness: 9))
        photos.append(photo("M2.CR2", at: 3006, scene: 600, sharpness: 15))
        photos.append(photo("M3.CR2", at: 3012, scene: 600, sharpness: 10))
        // Um momento que tem uma boa: a tremida sai.
        photos.append(photo("N1.CR2", at: 4000, scene: 700, sharpness: 12))
        photos.append(photo("N2.CR2", at: 4008, scene: 700))

        let decisions = select(photos)
        let only = try XCTUnwrap(decisions["UNICA.CR2"])
        XCTAssertEqual(only.verdict, .keep)
        XCTAssertTrue(only.isOnlyOfMoment)
        XCTAssertEqual(only.flags, [.blurry], "o problema continua à vista")
        XCTAssertEqual(only.rejectReasons, [])
        XCTAssertEqual(only.rulesVerdict, .reject, "para o app aprender com o que as regras diriam")
        XCTAssertFalse(only.changedByLearning)
        XCTAssertFalse(only.isHighlight)
        XCTAssertEqual(["M1.CR2", "M2.CR2", "M3.CR2"].filter { decisions[$0]?.verdict == .keep }, ["M2.CR2"])
        XCTAssertEqual(decisions["N1.CR2"]?.verdict, .reject)
        XCTAssertEqual(decisions["N2.CR2"]?.isOnlyOfMoment, false)
        XCTAssertEqual(decisions["G_03.CR2"]?.isOnlyOfMoment, false, "foto boa não precisa da marca")

        // Volta igual do disco, e dá para desligar.
        let decoded = try JSONDecoder().decode(CullDecision.self, from: JSONEncoder().encode(only))
        XCTAssertEqual(decoded, only)
        XCTAssertEqual(select(photos) { $0.keepOnePerMoment = false }["UNICA.CR2"]?.verdict, .reject)
    }

    func testAMomentIsPerCamera() {
        var photos = goodEvent()
        photos.append(photo("MINHA.CR2", at: 5000, camera: five, serial: "1", scene: 800, sharpness: 12))
        photos.append(photo("DELE.CR2", at: 5001, camera: six, serial: "2", scene: 800))
        // A boa do outro fotógrafo não é a sua foto.
        XCTAssertEqual(select(photos)["MINHA.CR2"]?.verdict, .keep)
    }

    func testAFailedShotNextToAGoodOneIsNotAMoment() {
        var photos = goodEvent()
        // Tremida, ela nem se parece com a boa de 2 segundos depois.
        photos.append(photo("RUIM.CR2", at: 5000, scene: 900, sharpness: 12))
        photos.append(photo("BOA.CR2", at: 5002, scene: 901))
        XCTAssertEqual(select(photos)["RUIM.CR2"]?.verdict, .reject)
    }

    func testAccidentalShotsAreNotMoments() {
        var photos = goodEvent()
        var black = photo("PRETA.CR2", at: 6000, scene: 1000, sharpness: 2)
        black.exposure = ExposureStats(meanLuma: 0.005, highlightClip: 0, shadowClip: 0.99)
        photos.append(black)
        photos.append(photo("BORRAO.CR2", at: 7000, scene: 1100, sharpness: 2))
        var person = photo("PESSOA.CR2", at: 8000, scene: 1200, sharpness: 2)
        person.peopleCount = 1
        photos.append(person)
        let decisions = select(photos)
        XCTAssertEqual(decisions["PRETA.CR2"]?.verdict, .reject)
        XCTAssertEqual(decisions["BORRAO.CR2"]?.verdict, .reject)
        XCTAssertEqual(decisions["PESSOA.CR2"]?.verdict, .keep, "tem alguém: vai do jeito que estiver")
    }

    private func face(_ width: Double, eyes: Double, yaw: Double = 0) -> FaceInfo {
        FaceInfo(bounds: NormalizedRect(x: 0.3, y: 0.3, width: width, height: width), captureQuality: 0.6, leftEyeOpenness: eyes, rightEyeOpenness: eyes, yaw: yaw)
    }

    func testOneClosedEyeInAGroup() {
        func flags(_ faces: [FaceInfo]) -> [CullReason] {
            var photos = goodEvent()
            photos[5].faces = faces
            return select(photos)["G_05.CR2"]?.allReasons ?? []
        }
        XCTAssertEqual(flags([face(0.15, eyes: 0.05)]), [.eyesClosed])
        XCTAssertEqual(flags([face(0.12, eyes: 0.05), face(0.12, eyes: 0.3)]), [.eyesClosed])
        // Cinco pessoas, uma piscou.
        let open = (0..<4).map { _ in face(0.1, eyes: 0.3) }
        XCTAssertEqual(flags(open + [face(0.1, eyes: 0.05)]), [])
        XCTAssertEqual(flags(open + [face(0.1, eyes: 0.05), face(0.1, eyes: 0.05), face(0.1, eyes: 0.05)]), [.eyesClosed])
        // A pessoa que piscou é o assunto; as outras estão no fundo.
        XCTAssertEqual(flags(open + [face(0.25, eyes: 0.05)]), [.eyesClosed])
        // De perfil, o olho sai mal medido.
        XCTAssertEqual(flags([face(0.15, eyes: 0.05, yaw: 60)]), [])
    }

    func testFaceInFocusIsNotBlurry() {
        var photos = goodEvent()
        // Fundo todo desfocado, rosto em foco.
        photos[7].sharpness = 15
        photos[7].faces = [FaceInfo(bounds: NormalizedRect(x: 0.4, y: 0.2, width: 0.2, height: 0.3), sharpness: 18, eyeFocus: 0.7)]
        XCTAssertEqual(select(photos)["G_07.CR2"]?.verdict, .keep)
        XCTAssertEqual(select(photos)["G_07.CR2"]?.allReasons, [])
        // Com o rosto fora de foco também, sai.
        photos[7].faces[0].eyeFocus = 0.1
        XCTAssertEqual(select(photos) { $0.keepOnePerMoment = false }["G_07.CR2"]?.rejectReasons, [.blurry])
    }

    /// Quando o app aprende que você rejeita fotos assim, ainda sobra uma de cada momento.
    func testLearningAlsoKeepsOnePerMoment() {
        let photos = goodEvent()
        let model = SelectionModel(ensemble: TreeEnsemble.fit(rows: [Array(repeating: 0, count: SelectionFeatures.names.count)], targets: [0]), threshold: 0.5, margin: 0, labels: 100, kept: 50, rejected: 50, accuracy: 0.9, rulesAccuracy: 0.7)
        let decisions = EventProcessor.select(photos, settings: CullingSettings(), output: OutputSettings(), learned: model)
        let first = decisions["G_00.CR2"]
        XCTAssertEqual(first?.keepChance ?? 1, 0, accuracy: 0.001)
        XCTAssertEqual(first?.verdict, .keep)
        XCTAssertEqual(first?.isOnlyOfMoment, true)
        XCTAssertEqual(first?.changedByLearning, false)
        XCTAssertEqual(first?.flags, [], "o seu critério não é um problema da foto")
        XCTAssertEqual(first?.rulesVerdict, .keep)
        // Com outra foto do mesmo momento, uma sai.
        let pair = photos + [photo("PAR.CR2", at: 0.5 * 20, scene: 0)]
        let both = EventProcessor.select(pair, settings: CullingSettings(), output: OutputSettings(), learned: model)
        XCTAssertEqual(["G_00.CR2", "PAR.CR2"].filter { both[$0]?.verdict == .keep }.count, 1)
    }

    func testClocksThatDoNotMatch() {
        func camera(_ name: String, _ count: Int, from: Double, to: Double) -> CameraCount {
            CameraCount(identity: CameraIdentity(model: name), count: count, first: start.addingTimeInterval(from * 3600), last: start.addingTimeInterval(to * 3600))
        }
        let mine = camera("Canon EOS 5D Mark III", 900, from: 18, to: 21)
        XCTAssertNil(ClockGap.find(in: [mine]))
        XCTAssertNil(ClockGap.find(in: [mine, camera("Canon EOS 6D", 300, from: 17, to: 19)]))
        // Quem chegou depois.
        XCTAssertNil(ClockGap.find(in: [mine, camera("Canon EOS 6D", 300, from: 22, to: 23)]))
        // Doze horas de diferença, e um ano.
        let wrong = camera("Canon EOS R50", 300, from: 6, to: 9)
        XCTAssertEqual(ClockGap.find(in: [mine, wrong]), ClockGap(main: mine, other: wrong))
        let year = camera("Canon EOS 6D", 80, from: -24 * 365, to: -24 * 365 + 2)
        XCTAssertEqual(ClockGap.find(in: [mine, wrong, year])?.other, year)
        // Três fotos de teste não são um fotógrafo.
        XCTAssertNil(ClockGap.find(in: [mine, camera("Canon EOS R50", 3, from: 6, to: 6.1)]))
    }

    func testEachCameraHasItsHours() {
        var photos = goodEvent().map { SessionPhoto(id: $0.id, analysis: $0) }
        photos.append(SessionPhoto(id: "B.CR2", analysis: photo("B.CR2", at: 900, camera: six, scene: 1)))
        let cameras = EventSummary(photos).cameras
        XCTAssertEqual(cameras.map(\.count), [20, 1])
        XCTAssertEqual(cameras[0].first, start)
        XCTAssertEqual(cameras[0].last, start.addingTimeInterval(19 * 60))
        XCTAssertEqual(cameras[1].first, cameras[1].last)
    }
}
