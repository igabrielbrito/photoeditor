import Foundation

/// Quanto a exposição muda ao levar uma edição para outra foto da mesma cena.
///
/// Na mesma luz, pele clara e pele escura pedem a mesma exposição: o rosto
/// sozinho não diz se a foto está escura. Quem diz é a câmera (ISO,
/// velocidade e abertura) e o fundo da cena. O rosto só faz um ajuste fino.
public enum SceneExposure {
    /// O máximo que o rosto muda sozinho, em EV.
    public static let fineTuning = 0.3
    /// Quanto o rosto e o fundo precisam mudar juntos para o app achar que a
    /// luz da cena mudou, em EV (enquadramentos diferentes também mudam o fundo).
    static let lightTolerance = 0.5
    /// Fundo mais escuro que isto (gama) é quase preto: não dá para comparar.
    static let darkestBackground = 0.05
    /// Diferença maior que esta entre duas fotos da mesma cena não é confiável.
    static let maximumShift = 2.0

    /// O que cada foto diz sobre a luz.
    public struct Reading: Equatable, Sendable {
        /// Quanta luz a câmera deixou entrar (EV): ISO × velocidade ÷ abertura².
        public var camera: Double?
        /// Luz do rosto ou do assunto (linear); sem ela, a da foto inteira.
        public var subject: Double
        /// Luz do fundo (linear), quando dá para comparar.
        public var background: Double?
        /// A luz foi medida no RAW (e não na prévia JPEG).
        public var fromRAW: Bool

        public init(camera: Double?, subject: Double, background: Double? = nil, fromRAW: Bool = true) {
            self.camera = camera
            self.subject = subject
            self.background = background
            self.fromRAW = fromRAW
        }

        public init(_ photo: PhotoAnalysis) {
            self.init(
                camera: SceneExposure.cameraExposure(iso: photo.iso, shutter: photo.shutterSeconds, aperture: photo.aperture),
                subject: photo.subject?.keyLinear ?? photo.exposure.linearLuma,
                background: SceneExposure.background(photo.subject),
                fromRAW: (photo.meteringVersion ?? 0) >= 2
            )
        }

        public init(_ example: ExampleRecord) {
            self.init(
                camera: SceneExposure.cameraExposure(iso: example.iso, shutter: example.shutterSeconds, aperture: example.aperture),
                subject: example.subject?.keyLinear ?? ExposureStats.linear(example.meanLuma),
                background: SceneExposure.background(example.subject),
                fromRAW: (example.meteringVersion ?? 0) >= 2
            )
        }
    }

    /// Quanto somar à exposição de uma foto para a outra ficar igual (EV).
    public struct Change: Equatable, Sendable {
        /// O que a câmera e a luz da cena mudaram.
        public var scene: Double
        /// O ajuste fino pelo rosto (até `fineTuning`).
        public var face: Double

        public static let none = Change(scene: 0, face: 0)
        public var total: Double { scene + face }
    }

    static func cameraExposure(iso: Double?, shutter: Double?, aperture: Double?) -> Double? {
        guard let iso, let shutter, let aperture, iso > 0, shutter > 0, aperture > 0 else { return nil }
        return log2(iso * shutter / (aperture * aperture))
    }

    static func background(_ subject: SubjectStats?) -> Double? {
        guard let subject, subject.backgroundLuma >= darkestBackground else { return nil }
        return ExposureStats.linear(subject.backgroundLuma)
    }

    public static func change(from a: Reading, to b: Reading) -> Change {
        // Medidas de jeitos diferentes não se comparam.
        guard a.fromRAW == b.fromRAW, a.subject > 0, b.subject > 0 else { return .none }
        let face = log2(a.subject / b.subject)
        let background: Double? = {
            guard let x = a.background, let y = b.background, x > 0, y > 0 else { return nil }
            return log2(x / y)
        }()
        var scene: Double
        if let x = a.camera, let y = b.camera {
            // A câmera mudou, e o rosto confirma. Quando ela só acompanhou a
            // luz (ou alguém abriu para quem estava no escuro), o rosto já
            // está certo e nada muda.
            scene = agreement(x - y, face)
            // A luz mudou e a câmera não acompanhou: o rosto e o fundo mudam juntos.
            if let background {
                let rest = agreement(face - scene, background - scene)
                scene += rest < 0 ? min(0, rest + lightTolerance) : max(0, rest - lightTolerance)
            }
        } else {
            // Sem os dados da câmera: só o que o rosto e o fundo mudaram juntos.
            scene = background.map { agreement(face, $0) } ?? 0
        }
        scene = Stats.clamp(scene, -maximumShift, maximumShift)
        return Change(scene: scene, face: Stats.clamp(face - scene, -fineTuning, fineTuning))
    }

    /// O que duas medidas dizem em comum: a menor, se apontam para o mesmo lado.
    static func agreement(_ x: Double, _ y: Double) -> Double {
        guard x * y > 0 else { return 0 }
        return abs(x) < abs(y) ? x : y
    }
}
