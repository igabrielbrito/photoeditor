import XCTest
@testable import PhotoEditorCore

/// Um evento de mentira: cenas que duram minutos, dentro delas instantes
/// diferentes, e cada câmera vendo tudo do seu lugar.
struct CameraCrew {
    struct Generator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    static let size = 48
    var random: Generator
    var hours: Double
    /// O quanto a cena, o instante, o lugar da câmera e cada foto pesam na imagem.
    var scene = 0.6, instant = 0.5, place = 0.35, own = 0.35
    private var scenes: [(end: Double, look: [Float])] = []
    private var instants: [(end: Double, look: [Float])] = []

    init(seed: UInt64, hours: Double = 3) {
        random = Generator(state: seed)
        self.hours = hours
        scenes = Self.stretches(2 * 60...18 * 60, total: hours * 3600, &random)
        instants = Self.stretches(6...45, total: hours * 3600, &random)
    }

    private static func look(_ random: inout Generator) -> [Float] {
        let raw = (0..<size).map { _ in Float.random(in: -1...1, using: &random) }
        let length = raw.reduce(0) { $0 + $1 * $1 }.squareRoot()
        return raw.map { $0 / length }
    }

    private static func stretches(_ length: ClosedRange<Double>, total: Double, _ random: inout Generator) -> [(end: Double, look: [Float])] {
        var result: [(end: Double, look: [Float])] = [], time = 0.0
        while time < total {
            time += .random(in: length, using: &random)
            result.append((time, look(&random)))
        }
        return result
    }

    /// - Parameters:
    ///   - offset: quanto o relógio desta câmera está adiantado.
    ///   - together: false = fotografou outra coisa.
    mutating func camera(_ prefix: String, _ model: String, photos count: Int, offset: Double = 0, together: Bool = true) -> [PhotoAnalysis] {
        let place = Self.look(&random)
        var times: [Double] = []
        // Rajadas de 1 a 6 fotos.
        while times.count < count {
            var time = Double.random(in: 0...hours * 3600, using: &random)
            for _ in 0..<Int.random(in: 1...6, using: &random) { times.append(time); time += .random(in: 0.2...2, using: &random) }
        }
        return times.sorted().prefix(count).enumerated().map { index, time in
            let stray = Self.look(&random), other = Self.look(&random), another = Self.look(&random)
            let scene = together ? scenes.first { $0.end > time }?.look ?? stray : other
            let instant = together ? instants.first { $0.end > time }?.look ?? stray : another
            let look = (0..<Self.size).map { i -> Float in
                Float(self.scene) * scene[i] + Float(self.instant) * instant[i] + Float(self.place) * place[i] + Float(own) * stray[i]
            }
            return Fixtures.photo("\(prefix)\(index)", date: EventClocksTests.start.addingTimeInterval(time + offset), camera: model, print: look)
        }
    }
}

final class ClockMatcherTests: XCTestCase {
    func testFindsTheDifferenceBetweenTheClocks() throws {
        for (seed, offset) in [(1, 0.0), (2, 47), (3, -312), (4, 3600), (5, 3743), (6, -7180), (7, 86_400 * 3 + 95), (8, -86_400 * 400.0)] {
            var event = CameraCrew(seed: UInt64(seed))
            let mine = event.camera("A", "Canon EOS 5D Mark III", photos: 700)
            let theirs = event.camera("B", "Canon EOS R6 Mark II", photos: 420, offset: offset)
            let suggestion = try XCTUnwrap(ClockMatcher.suggest(reference: mine, other: theirs), "diferença de \(offset) s")
            XCTAssertEqual(suggestion.offset, -offset, accuracy: 8, "diferença de \(offset) s")
            XCTAssertGreaterThanOrEqual(suggestion.pairs.count, 3)
        }
    }

    func testFewPhotosOfTheOtherCameraAreEnough() throws {
        var event = CameraCrew(seed: 21)
        let mine = event.camera("A", "Canon EOS 5D Mark III", photos: 900)
        let theirs = event.camera("B", "Canon EOS 6D", photos: 60, offset: 1234)
        let suggestion = try XCTUnwrap(ClockMatcher.suggest(reference: mine, other: theirs))
        // Com 60 fotos espalhadas por três horas, a resposta é menos exata.
        XCTAssertEqual(suggestion.offset, -1234, accuracy: 30)
    }

    func testSaysNothingWhenTheCamerasSawDifferentThings() {
        for seed in 30..<38 {
            var event = CameraCrew(seed: UInt64(seed))
            let mine = event.camera("A", "Canon EOS 5D Mark III", photos: 400)
            let theirs = event.camera("B", "Canon EOS 6D", photos: 300, together: false)
            XCTAssertNil(ClockMatcher.suggest(reference: mine, other: theirs), "semente \(seed)")
        }
    }

    func testSaysNothingWithFewPhotosOrWithoutTheImages() {
        var event = CameraCrew(seed: 40)
        let mine = event.camera("A", "Canon EOS 5D Mark III", photos: 300)
        XCTAssertNil(ClockMatcher.suggest(reference: mine, other: Array(event.camera("B", "Canon EOS 6D", photos: 5))))
        let blind = event.camera("C", "Canon EOS 6D", photos: 100).map { photo in
            var photo = photo
            photo.featurePrint = nil
            return photo
        }
        XCTAssertNil(ClockMatcher.suggest(reference: mine, other: blind))
    }

    func testThePairsShowTheSameInstantOnceTheClockIsSet() throws {
        var event = CameraCrew(seed: 50)
        let mine = event.camera("A", "Canon EOS 5D Mark III", photos: 700)
        let theirs = event.camera("B", "Canon EOS R6 Mark II", photos: 500, offset: 640)
        let suggestion = try XCTUnwrap(ClockMatcher.suggest(reference: mine, other: theirs))
        let times = Dictionary(uniqueKeysWithValues: (mine + theirs).map { ($0.id, $0.captureDate!) })
        for pair in suggestion.pairs {
            let gap = times[pair.reference]!.timeIntervalSince(times[pair.other]!.addingTimeInterval(suggestion.offset))
            XCTAssertLessThan(abs(gap), 12)
        }
        // São de momentos diferentes do evento.
        let moments = suggestion.pairs.map { times[$0.reference]!.timeIntervalSinceReferenceDate }.sorted()
        for (a, b) in zip(moments, moments.dropFirst()) { XCTAssertGreaterThanOrEqual(b - a, 30) }
    }

    func testNearestPhotoInTime() {
        let dates = [0.0, 10, 20, 50].map { EventClocksTests.start.addingTimeInterval($0) }
        func nearest(_ seconds: Double) -> Int? { ClockMatcher.nearest(to: EventClocksTests.start.addingTimeInterval(seconds), in: dates) }
        XCTAssertEqual(nearest(-90), 0)
        XCTAssertEqual(nearest(14), 1)
        XCTAssertEqual(nearest(36), 3)
        XCTAssertEqual(nearest(999), 3)
        XCTAssertNil(ClockMatcher.nearest(to: Date(), in: []))
    }
}
