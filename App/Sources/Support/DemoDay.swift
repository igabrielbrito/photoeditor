#if DEMO
import Foundation
import PhotoEditorCore

/// Um dia de mentira para o modo demonstração: partes com mais e com menos
/// fotos, um intervalo, e mais de uma pessoa fotografando ao mesmo tempo (uma
/// delas com o relógio da câmera errado).
struct DemoDay {
    struct Camera {
        let model: String, serial: String, photographer: String
        /// O começo do nome dos arquivos, e o tipo deles.
        let prefix: String, type: String
        let lenses: [(name: String, focal: Double, aperture: Double)]
        /// Quanto das fotos é dela, e em quantas aparece um rosto.
        let share: Double, faces: Double
        /// Foco manual: sai mais mole.
        let isSoft: Bool
        /// Quanto o relógio dela está adiantado, em segundos.
        let clock: Double

        /// A chave dela em `CameraIdentity`.
        var key: String { "serial:\(serial)" }
    }

    static let cameras = [
        Camera(model: "Canon EOS 5D Mark III", serial: "052021004417", photographer: "Marina", prefix: "IMG_", type: "CR2",
               lenses: [("EF35mm f/1.4L USM", 35, 1.4), ("EF70-200mm f/2.8L IS II USM", 135, 2.8), ("EF135mm f/2L USM", 135, 2), ("EF24-70mm f/2.8L II USM", 50, 2.8)],
               share: 0.52, faces: 0.62, isSoft: false, clock: 0),
        Camera(model: "Canon EOS 6D", serial: "243051003366", photographer: "Davi", prefix: "_MG_", type: "CR2",
               lenses: [("EF50mm f/1.4 USM", 50, 1.4)],
               share: 0.28, faces: 0.4, isSoft: true, clock: 94),
        Camera(model: "Canon EOS R6m2", serial: "173026001254", photographer: "Lia", prefix: "R62A", type: "CR3",
               lenses: [("RF24-105mm F4 L IS USM", 70, 4), ("RF85mm F2 MACRO IS STM", 85, 2)],
               share: 0.20, faces: 0.78, isSoft: false, clock: 0)
    ]

    struct Shot {
        var name = ""
        /// Desde o começo do evento, na hora de verdade.
        let time: Double
        let camera: Camera
        let part: Int, moment: Int
        /// O lugar dela na rajada.
        let burst: Int
        let look: [Float]
    }

    /// Quanto dura cada parte (em minutos), quanto das fotos ela tem e a cor da luz.
    static let parts: [(minutes: Double, photos: Double, hue: Double)] = [
        (22, 0.06, 0.09), (36, 0.34, 0.72), (14, 0.07, 0.58), (38, 0, 0), (44, 0.22, 0.10), (9, 0.11, 0.88), (21, 0.20, 0.05)
    ]

    /// As fotos do dia, na ordem em que foram feitas.
    static func shots(_ count: Int, cameras: [Camera], seed: UInt64) -> [Shot] {
        var random = SeededGenerator(seed: seed)
        let places = cameras.map { _ in look(&random) }
        var shots: [Shot] = [], start = 0.0, moment = 0, wanted = 0.0
        for (index, part) in parts.enumerated() where shots.count < count {
            let length = part.minutes * 60
            defer { start += length }
            wanted += part.photos
            let target = min(count, index == parts.count - 1 ? count : Int((Double(count) * wanted).rounded()))
            // A cena muda a cada poucos minutos, e em alguns instantes todo mundo fotografa.
            let scenes = (0...Int(part.minutes / 6)).map { _ in look(&random) }
            let peaks = (0..<max(1, Int(part.minutes / 5))).map { _ in Double.random(in: 0...length, using: &random) }
            while shots.count < target {
                let isPeak = Double.random(in: 0...1, using: &random) < 0.6
                let time = isPeak ? min(length, max(0, peaks.randomElement(using: &random)! + .random(in: -70...70, using: &random))) : .random(in: 0...length, using: &random)
                let scene = scenes[min(scenes.count - 1, Int(time / 360))], instant = look(&random)
                moment += 1
                // O mesmo instante, às vezes de dois lugares.
                var seen = [pick(cameras, &random)]
                if cameras.count > 1, Double.random(in: 0...1, using: &random) < 0.35 { seen.append((seen[0] + .random(in: 1..<cameras.count, using: &random)) % cameras.count) }
                for camera in seen {
                    var at = start + time + (camera == seen[0] ? 0 : .random(in: -2...2, using: &random))
                    for burst in 0..<Int.random(in: 1...4, using: &random) where shots.count < target {
                        let own = look(&random)
                        shots.append(Shot(time: at, camera: cameras[camera], part: index, moment: moment, burst: burst, look: own.indices.map {
                            0.62 * scene[$0] + 0.55 * instant[$0] + 0.30 * places[camera][$0] + 0.12 * own[$0]
                        }))
                        at += .random(in: 0.3...1.4, using: &random)
                    }
                }
            }
        }
        shots.sort { $0.time < $1.time }
        var numbers: [String: Int] = [:]
        for index in shots.indices {
            let camera = shots[index].camera, number = numbers[camera.serial, default: 0]
            numbers[camera.serial] = number + 1
            shots[index].name = camera.prefix + String(format: "%04ld", 1 + (4199 + number) % 9999) + "." + camera.type
        }
        return shots
    }

    private static func pick(_ cameras: [Camera], _ random: inout SeededGenerator) -> Int {
        var left = Double.random(in: 0..<cameras.reduce(0) { $0 + $1.share }, using: &random)
        for (index, camera) in cameras.enumerated() {
            if left < camera.share { return index }
            left -= camera.share
        }
        return 0
    }

    /// Uma direção qualquer: o que uma cena, um instante ou uma foto têm de seu.
    private static func look(_ random: inout SeededGenerator) -> [Float] {
        let raw = (0..<48).map { _ in Float.random(in: -1...1, using: &random) }
        let length = raw.reduce(0) { $0 + $1 * $1 }.squareRoot()
        return raw.map { $0 / length }
    }

    // MARK: - O que a análise acharia em cada uma

    /// Como a foto saiu.
    struct Take {
        /// Desfocada ou estourada.
        let isBlurry: Bool, isBlown: Bool
        let brightness: Double
    }

    static func take(_ index: Int, _ random: inout SeededGenerator) -> Take {
        let isBlown = index % 37 == 9
        return Take(isBlurry: index % 19 == 5, isBlown: isBlown, brightness: isBlown ? 0.86 : .random(in: 0.18...0.45, using: &random))
    }

    /// - Parameter start: o começo do evento.
    static func analysis(_ shot: Shot, _ index: Int, _ take: Take, start: Date, _ random: inout SeededGenerator) -> PhotoAnalysis {
        // Bastidores (câmera, tripé, mesa de som), caretas, sorrisos e mãos levantadas.
        let backstage = shot.part == 0 ? index % 3 != 0 : index % 41 == 0, grimace = index % 23 == 3, strange = index % 17 == 7
        let sharp = take.isBlurry ? 18.0 : Double.random(in: 180...900, using: &random), bright = take.brightness
        let camera = shot.camera, lens = camera.lenses[index % camera.lenses.count]
        var faces: [FaceInfo] = []
        if Double.random(in: 0...1, using: &random) < camera.faces {
            let closed = index % 29 == 6, smile = Double.random(in: 0...1, using: &random)
            faces.append(FaceInfo(
                bounds: NormalizedRect(x: 0.4, y: 0.25, width: 0.14, height: 0.2),
                captureQuality: grimace ? 0.28 : Double.random(in: 0.5...0.85, using: &random),
                leftEyeOpenness: closed ? 0.05 : (grimace ? 0.17 : 0.3),
                rightEyeOpenness: closed ? 0.06 : (grimace ? 0.16 : 0.32),
                sharpness: sharp * 0.6,
                smile: grimace ? 0.05 : smile,
                mouthOpenness: grimace ? 0.3 : (smile > 0.6 ? 0.12 : 0.02),
                mouthAsymmetry: grimace ? 0.2 : 0.03,
                yaw: Double.random(in: -20...20, using: &random),
                luma: min(0.85, bright + 0.25),
                // Foco atrás da cabeça às vezes.
                eyeFocus: camera.isSoft && index % 4 == 0 ? Double.random(in: 0.38...0.5, using: &random) : (index % 31 == 9 ? 0.33 : Double.random(in: 0.66...0.8, using: &random)),
                faceFocus: Double.random(in: 0.6...0.78, using: &random),
                leftEyeBounds: NormalizedRect(x: 0.43, y: 0.3, width: 0.03, height: 0.02),
                rightEyeBounds: NormalizedRect(x: 0.48, y: 0.3, width: 0.03, height: 0.02)
            ))
        }
        let subject = SubjectStats(
            source: faces.isEmpty ? .person : .faces,
            bounds: NormalizedRect(x: 0.3, y: 0.15, width: 0.4, height: 0.7),
            coverage: 0.2,
            meanLuma: min(0.9, bright + 0.2),
            p95Luma: min(0.98, bright + 0.45),
            highlightClip: bright > 0.8 ? 0.3 : 0.01,
            faceLuma: faces.first?.luma,
            backgroundLuma: backstage ? 0.3 : bright * 0.35,
            backgroundShadowClip: backstage ? 0.05 : 0.45,
            sharpness: sharp * 0.5,
            backgroundSharpness: sharp * 0.4
        )
        let color = ColorStats(
            saturation: backstage ? 0.12 : 0.32,
            colorfulness: 0.3,
            strongColorFraction: strange ? 0.45 : 0.12,
            dominantHue: strange ? 285 : parts[shot.part].hue * 360,
            dominantShare: 0.7,
            castStrength: strange ? 0.35 : 0.1,
            skinHue: faces.isEmpty ? nil : (strange ? 300 : 24),
            skinSaturation: faces.isEmpty ? nil : 0.35
        )
        let labels: [SceneLabel] = backstage
            ? [SceneLabel(identifier: index % 2 == 0 ? "camera" : "mixing_console", confidence: 0.86), SceneLabel(identifier: "tripod", confidence: 0.52), SceneLabel(identifier: "people", confidence: 0.8)]
            : [SceneLabel(identifier: "concert", confidence: 0.7), SceneLabel(identifier: "people", confidence: 0.9), SceneLabel(identifier: "light", confidence: 0.5)]
        var analysis = PhotoAnalysis(
            id: shot.name,
            captureDate: start.addingTimeInterval(shot.time + camera.clock),
            cameraModel: camera.model,
            lensModel: lens.name,
            iso: [1600, 2500, 3200, 6400][index % 4],
            shutterSeconds: 1.0 / 200,
            aperture: lens.aperture,
            focalLength: lens.focal,
            asShotTemperature: Double.random(in: 3600...5600, using: &random),
            asShotTint: 4,
            sharpness: sharp,
            exposure: ExposureStats(meanLuma: bright, highlightClip: bright > 0.8 ? 0.35 : 0.01, shadowClip: 0.1),
            faces: faces,
            featurePrint: shot.look,
            aestheticScore: Double.random(in: -0.3...0.8, using: &random),
            subject: subject,
            color: color,
            sceneLabels: labels,
            peopleCount: backstage ? 1 : 1 + index % 5,
            handsRaised: index % 8 == 2 ? 3 : 0,
            tone: ToneStats(p5: 0.02, p50: bright * 0.6, p95: min(0.98, bright + 0.5), localContrast: 0.05, haze: index % 6 == 1 ? 0.42 : 0.12, brightLights: index % 4 == 1 ? 0.05 : 0.01, coloredLights: strange ? 0.2 : 0.02)
        )
        analysis.cameraSerial = camera.serial
        return analysis
    }
}
#endif
