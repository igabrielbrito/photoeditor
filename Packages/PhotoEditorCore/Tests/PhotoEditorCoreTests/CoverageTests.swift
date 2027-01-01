import XCTest
@testable import PhotoEditorCore

/// O que não pode faltar em cada tipo de evento.
final class CoverageTests: XCTestCase {
    private func face(_ width: Double = 0.14, yaw: Double = 0, smile: Double = 0.1, x: Double = 0.4, y: Double = 0.3, person: Int? = nil, noise: Double = 0) -> FaceInfo {
        var info = FaceInfo(bounds: NormalizedRect(x: x, y: y, width: width, height: width * 1.4), captureQuality: 0.5, smile: smile, yaw: yaw)
        info.print = person.map { person in
            var values = [Float](repeating: 0, count: FacePrint.size)
            values[person] = 1
            values[100] = Float(noise)
            return FacePrint(values: values)
        }
        return info
    }

    private func photo(_ id: String, _ seconds: Double, labels: [String] = [], faces: [FaceInfo] = [], people: Int = 0, hands: Int = 0, bad: Bool = false, score: Double = 0.5, shutter: Double = 1 / 320, iso: Double = 1600) -> SessionPhoto {
        var photo = EventClocksTests.photo(id, seconds, camera: "Canon EOS 6D", verdict: bad ? .reject : .keep)
        photo.analysis?.faces = faces
        photo.analysis?.peopleCount = max(people, faces.count)
        photo.analysis?.handsRaised = hands
        photo.analysis?.sceneLabels = labels.map { SceneLabel(identifier: $0, confidence: 0.8) }
        photo.analysis?.shutterSeconds = shutter
        photo.analysis?.iso = iso
        photo.decision?.score = score
        return photo
    }

    private func event(_ kind: EventKind, _ photos: [SessionPhoto]) -> ImportSession {
        var session = EventClocksTests.event(photos)
        session.kind = kind
        session.choosesFirst = true
        return session
    }

    /// Escolhe a prévia e devolve o evento com ela.
    private func chosen(_ session: ImportSession, size: PreviewSize?, fixed: Set<String> = [], removed: Set<String> = []) -> ImportSession {
        var session = session
        var decisions = Dictionary(uniqueKeysWithValues: session.photos.map { ($0.id, $0.decision!) })
        PreviewChooser.apply(to: &decisions, photos: session.photos.analyses, map: session.map, size: size, fixed: fixed, removed: removed)
        for index in session.photos.indices { session.photos[index].decision = decisions[session.photos[index].id] }
        session.refreshSummary()
        return session
    }

    private func kept(_ session: ImportSession) -> Set<String> { Set(session.photos.filter { $0.verdict == .keep }.map(\.id)) }

    // MARK: - Tipo

    func testTheNameSuggestsTheKind() {
        XCTAssertEqual(EventKind.suggested(by: "Casamento Marina e Davi"), .wedding)
        XCTAssertEqual(EventKind.suggested(by: "Conferência de Jovens"), .special)
        XCTAssertEqual(EventKind.suggested(by: "Culto da Virada"), .special)
        XCTAssertEqual(EventKind.suggested(by: "Culto Domingo Noite"), .service)
        XCTAssertNil(EventKind.suggested(by: "Passeio"))
    }

    func testOldEventsOpenWithoutAKind() throws {
        var session = EventClocksTests.event([photo("A", 0)])
        var copy = try DataCoding.decoder().decode(ImportSession.self, from: DataCoding.encoder().encode(session))
        XCTAssertNil(copy.kind)
        XCTAssertNil(copy.choosesFirst)
        session.kind = .wedding
        session.previewSize = .compact
        session.choosesFirst = true
        session.photos[0].decision?.neededFor = .speaker
        copy = try DataCoding.decoder().decode(ImportSession.self, from: DataCoding.encoder().encode(session))
        XCTAssertEqual(copy.kind, .wedding)
        XCTAssertEqual(copy.previewSize, .compact)
        XCTAssertEqual(copy.choosesFirst, true)
        XCTAssertEqual(copy.photos[0].decision?.neededFor, .speaker)
    }

    // MARK: - Partes

    func testEachPhotoGoesToItsPart() {
        let crowd = (0..<12).map { face(0.03, x: Double($0 % 6) * 0.15, y: $0 < 6 ? 0.2 : 0.8) }
        let map = event(.service, [
            photo("INICIO", 0),
            photo("PRELETOR", 2000, labels: ["microphone"], faces: [face()]),
            photo("BANDA", 2100, labels: ["guitar"], faces: [face(0.08)]),
            photo("VOLUNTARIO", 2200, labels: ["camera", "tripod"], faces: [face(0.1)]),
            photo("MAOS", 2300, people: 3, hands: 3),
            photo("ABERTA", 2400, faces: crowd, people: 20),
            photo("PESSOA", 2500, faces: [face(0.08)]),
            photo("DETALHE", 6000)
        ]).map
        XCTAssertEqual(map.primary("INICIO"), .opening)
        XCTAssertEqual(map.primary("PRELETOR"), .speaker)
        XCTAssertEqual(map.primary("BANDA"), .musicians)
        XCTAssertEqual(map.primary("VOLUNTARIO"), .volunteers)
        XCTAssertEqual(map.primary("MAOS"), .worship)
        XCTAssertEqual(map.primary("ABERTA"), .wide)
        XCTAssertEqual(map.primary("PESSOA"), .people)
        XCTAssertEqual(map.primary("DETALHE"), .details)
    }

    func testAPosedGroupIsRecognized() {
        let line = (0..<5).map { face(0.07, x: 0.1 + Double($0) * 0.15) }
        XCTAssertTrue(PhotoSorter.isPosed(line))
        XCTAssertFalse(PhotoSorter.isPosed(Array(line.prefix(2))))
        XCTAssertFalse(PhotoSorter.isPosed((0..<5).map { face(0.07, yaw: 60, x: 0.1 + Double($0) * 0.15) }), "ninguém olha para a câmera")
        XCTAssertFalse(PhotoSorter.isPosed([face(0.3), face(0.04), face(0.05), face(0.04)]), "uma pessoa na frente das outras")
    }

    // MARK: - Pessoas

    func testThePrintKeepsTheDistances() {
        func vector(_ seed: Int) -> [Float] { (0..<768).map { Float(sin(Double($0 * (seed + 3)) * 0.37)) * 0.03 } }
        let a = vector(1), b = vector(2), c = a.enumerated().map { $0.element + ($0.offset % 9 == 0 ? 0.004 : 0) }
        let short = [a, b, c].map { FacePrint(shortening: $0)! }
        func distance(_ x: [Float], _ y: [Float]) -> Double { zip(x, y).reduce(0.0) { $0 + pow(Double($1.0 - $1.1), 2) }.squareRoot() }
        XCTAssertEqual(short[0].distance(to: short[1]), distance(a, b), accuracy: distance(a, b) * 0.35)
        XCTAssertLessThan(short[0].distance(to: short[2]), short[0].distance(to: short[1]) * 0.4)
        XCTAssertNil(FacePrint(shortening: [1, 2, 3]))
    }

    func testThePrintGoesToDiskAndBack() throws {
        let print = FacePrint(values: (0..<FacePrint.size).map { Float($0) * 0.01 })
        let data = try JSONEncoder().encode([print])
        XCTAssertEqual(try JSONDecoder().decode([FacePrint].self, from: data), [print])
        XCTAssertLessThan(data.count, 800)
    }

    func testFindsTheSamePersonInOtherPhotos() {
        let map = PeopleMap([
            photo("A", 0, faces: [face(person: 1)]), photo("B", 100, faces: [face(person: 2), face(0.1, x: 0.8, person: 1, noise: 0.2)]), photo("C", 200, faces: [face(person: 3)])
        ].analyses)
        XCTAssertEqual(map.count, 3)
        XCTAssertEqual(map.people["A"]!.intersection(map.people["B"]!).count, 1)
        XCTAssertTrue(map.people["A"]!.isDisjoint(with: map.people["C"]!))
        XCTAssertNotEqual(map.main["A"], map.main["B"])
    }

    // MARK: - Prévia

    func testWhoeverSpokeIsAlwaysIn() {
        let yaws: [Double] = [-40, 0, 40]
        var photos = (0..<60).map { index -> SessionPhoto in
            let front = face(yaw: yaws[index % 3], smile: index % 10 == 0 ? 0.9 : 0, person: 1)
            return photo("P\(index)", 1000 + Double(index) * 60, labels: ["microphone"], faces: [front])
        }
        photos += (0..<3).map { index -> SessionPhoto in
            photo("RUIM\(index)", 9000 + Double(index) * 40, labels: ["microphone"], faces: [face(person: 2)], bad: true, score: 0.2 + Double(index) * 0.05)
        }
        let session = chosen(event(.service, photos), size: .compact)
        XCTAssertEqual(session.map.speakers.count, 2)
        XCTAssertTrue(kept(session).contains("RUIM2"), "a menos ruim de quem só tem fotos ruins")
        XCTAssertFalse(kept(session).contains("RUIM0"))
        let rescued = session.photos.first { $0.id == "RUIM2" }!.decision!
        XCTAssertEqual(rescued.neededFor, .speaker)
        XCTAssertEqual(rescued.flags, [.blurry])
        XCTAssertEqual(rescued.rulesVerdict, .reject)
        XCTAssertFalse(rescued.changedByLearning)
        // Várias opções do preletor: sorrindo e de todos os lados.
        let looks = session.photos.filter { $0.verdict == .keep && $0.id.hasPrefix("P") }.compactMap(\.analysis).map(SpeakerLook.init)
        XCTAssertTrue(looks.contains(where: \.isSmiling))
        XCTAssertEqual(Set(looks.map(\.angle)), [.left, .front, .right])
    }

    func testGoodPhotosOutsideThePreviewAreNotBad() {
        let photos: [SessionPhoto] = (0..<200).map { index -> SessionPhoto in
            let score: Double = 0.5 + Double(index % 7) * 0.05
            return photo("P\(index)", Double(index) * 30, faces: [face(0.08)], bad: index % 10 == 0, score: score)
        }
        let normal = chosen(event(.service, photos), size: .normal), large = chosen(event(.special, photos), size: .large)
        XCTAssertEqual(Double(kept(normal).count), 180 * 0.4, accuracy: 12)
        XCTAssertEqual(Double(kept(large).count), 180 * 0.85, accuracy: 12)
        let outside = normal.photos.filter { $0.decision?.rejectReasons == [.notChosen] }
        XCTAssertEqual(outside.count + kept(normal).count, 180)
        XCTAssertTrue(outside.allSatisfy { $0.isGood && $0.decision?.qualityVerdict == .keep })
        // Espalhada pelo evento inteiro.
        let hours: Set<Int> = Set(kept(normal).map { id -> Int in Int(id.dropFirst())! / 40 })
        XCTAssertEqual(hours.count, 5)
        // Sem tamanho, ninguém bom fica de fora.
        XCTAssertEqual(kept(chosen(event(.service, photos), size: nil)).count, 180)
    }

    func testYourChoicesStay() {
        let photos = (0..<100).map { photo("P\($0)", Double($0) * 30, faces: [face(0.08)]) }
        let session = chosen(event(.service, photos), size: .compact, fixed: ["P1", "P2", "P3"], removed: ["P50"])
        XCTAssertTrue(kept(session).isSuperset(of: ["P1", "P2", "P3"]))
        XCTAssertEqual(session.photos.first { $0.id == "P50" }?.decision?.neededFor, nil)
    }

    func testEveryoneAtAWeddingHasAPhoto() {
        var photos = (0..<100).map { photo("P\($0)", Double($0) * 60, faces: [face(0.1, person: $0 % 20)], score: 0.5) }
        photos += (20..<25).map { photo("TREMIDA\($0)", 7000 + Double($0) * 60, faces: [face(0.1, person: $0)], bad: true) }
        let session = chosen(event(.wedding, photos), size: .compact)
        let map = session.map, seen = kept(session).reduce(into: Set<Int>()) { $0.formUnion(map.people.people[$1] ?? []) }
        XCTAssertEqual(map.people.count, 25)
        XCTAssertEqual(seen.count, 25)
        XCTAssertEqual(kept(session).filter { $0.hasPrefix("TREMIDA") }.count, 5)
    }

    func testAnEditedPhotoStaysWhenMorePhotosArrive() {
        var session = event(.service, (0..<80).map { photo("P\($0)", Double($0) * 30, faces: [face(0.08)]) })
        session.photos[7].setPlan(EditPlan(presetID: nil, settings: DevelopSettings(), source: .preset))
        session.photos[8].setPlan(EditPlan(presetID: nil, settings: DevelopSettings(), source: .preset))
        session.photos[8].override = .reject
        session.previewSize = .compact
        let decisions = EventProcessor.select(in: session, settings: CullingSettings(), output: OutputSettings(), learned: nil)
        XCTAssertEqual(decisions["P7"]?.verdict, .keep)
        // E quem edita todas não tem fotos boas de fora.
        session.choosesFirst = nil
        let all = EventProcessor.select(in: session, settings: CullingSettings(), output: OutputSettings(), learned: nil)
        XCTAssertFalse(all.values.contains { $0.rejectReasons.contains(.notChosen) })
    }

    // MARK: - Recado

    func testTellsWhatIsMissing() {
        let photos = (0..<30).map { photo("P\($0)", 1000 + Double($0) * 30, labels: ["microphone"], faces: [face(0.14, person: 1)]) }
        let coverage = EventCoverage(event(.service, photos))
        XCTAssertEqual(coverage.parts.first { $0.category == .speaker }?.state, .ok)
        XCTAssertEqual(coverage.parts.first { $0.category == .volunteers }?.state, .missing)
        XCTAssertTrue(coverage.tips.contains(.missing(.volunteers)))
        XCTAssertTrue(coverage.tips.contains(.missing(.wide)))
        XCTAssertTrue(coverage.tips.contains(.speakerOtherAngle))
        XCTAssertTrue(coverage.tips.contains(.speakerSmiling))
        XCTAssertFalse(coverage.isComplete)
        XCTAssertEqual(EventCoverage(event(.wedding, photos)).tips, [], "num casamento não há recado")
    }

    func testTellsWhenTheSpeakerIsOutOfFocus() {
        let photos = (0..<20).map { photo("P\($0)", 1000 + Double($0) * 30, labels: ["microphone"], faces: [face(person: 1)], bad: true) }
        XCTAssertEqual(EventCoverage(event(.service, photos)).tips.first, .speakerOutOfFocus)
    }

    func testTechnicalAdvice() {
        func tips(shutter: Double, iso: Double, bad: Int) -> [EventCoverage.Tip] {
            EventCoverage(event(.other, (0..<40).map { photo("P\($0)", Double($0) * 30, faces: [face(0.08)], bad: $0 < bad, shutter: shutter, iso: iso) })).tips
        }
        XCTAssertTrue(tips(shutter: 1 / 100, iso: 1600, bad: 10).contains(.fasterShutter(camera: nil, now: 100, wanted: 250)))
        XCTAssertTrue(tips(shutter: 1 / 500, iso: 1600, bad: 10).contains(.missesFocus(camera: nil)))
        XCTAssertTrue(tips(shutter: 1 / 1000, iso: 12800, bad: 0).contains(.lowerISOWithShutter(camera: nil, iso: 12800, now: 1000, wanted: 250)))
        XCTAssertFalse(tips(shutter: 1 / 320, iso: 1600, bad: 0).contains { if case .missing = $0 { return false }; if case .few = $0 { return false }; return true })
    }

    func testABigEventIsQuick() {
        let photos = (0..<3000).map { photo("P\($0)", Double($0) * 3, faces: [face(0.1, person: $0 % 90), face(0.08, x: 0.7, person: ($0 * 7 + 1) % 90)]) }
        let session = event(.wedding, photos), started = Date()
        XCTAssertEqual(chosen(session, size: .large).map.people.count, 90)
        XCTAssertLessThan(Date().timeIntervalSince(started), 30)
    }
}
