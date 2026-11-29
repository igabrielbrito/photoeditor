import Foundation

/// Recorte automático.
public enum CroppingMode: String, Codable, CaseIterable, Sendable {
    /// Não mexe no recorte.
    case off
    /// Endireita a foto (só gira, como o "Endireitar" do Lightroom; nunca
    /// corrige a perspectiva) e corta as bordas.
    case level
    /// Alinha o horizonte e enquadra como você enquadrou as fotos parecidas
    /// (ex.: a pessoa dentro do painel, sem aparecer a borda do fundo).
    case levelAndFrame
}

/// Recorte e alinhamento escritos no XMP.
public enum Framing {
    /// Nunca corrige perspectiva (Upright): em fotos de pessoas ela deforma
    /// tudo. Grava "desligado" para desfazer o que a 0.7.0 tinha gravado.
    public static func disableUpright(in settings: inout DevelopSettings) {
        settings.values["PerspectiveUpright"] = "0"
        settings.values.removeValue(forKey: "UprightVersion")
        settings.values.removeValue(forKey: "CropConstrainToWarp")
    }

    /// Menor e maior inclinação que o app corrige (graus).
    static let minimumTilt = 0.3
    static let maximumTilt = 8.0

    /// Como converter a inclinação medida no ângulo do Lightroom (+1 ou −1),
    /// aprendido com as fotos que você endireitou no Lightroom. nil = ainda
    /// não dá para saber (o app não endireita).
    public static func straightenSign(_ examples: [ExampleRecord]) -> Double? {
        var same = 0, opposite = 0
        for example in examples {
            guard let measured = example.horizonAngle, let applied = example.settings.double("CropAngle"),
                  abs(measured) >= minimumTilt, abs(applied) >= minimumTilt, abs(measured) <= maximumTilt else { continue }
            if (measured > 0) == (applied > 0) { same += 1 } else { opposite += 1 }
        }
        let total = same + opposite
        guard total >= 3 else { return nil }
        if Double(same) / Double(total) >= 0.75 { return 1 }
        if Double(opposite) / Double(total) >= 0.75 { return -1 }
        return nil
    }

    /// Ângulo do Lightroom para endireitar a foto (nil se já está reta ou a medida não é confiável).
    public static func straightenAngle(_ photo: PhotoAnalysis, sign: Double) -> Double? {
        guard let measured = photo.horizonAngle, abs(measured) >= minimumTilt, abs(measured) <= maximumTilt else { return nil }
        return sign * measured
    }

    /// Encolhe o recorte em volta do centro dele até caber na foto girada
    /// (sem bordas vazias).
    public static func fitRotated(_ rect: NormalizedRect, angle: Double, aspect: Double) -> NormalizedRect {
        let theta = abs(angle) * .pi / 180
        guard theta > 0 else { return rect }
        // Em pixels (largura = aspecto, altura = 1), o maior retângulo com a
        // proporção do recorte dentro da imagem girada.
        let w = rect.width * aspect, h = rect.height
        let c = cos(theta), s = sin(theta)
        let scale = min(aspect / (w * c + h * s), 1 / (w * s + h * c), 1)
        let width = rect.width * scale, height = rect.height * scale
        return NormalizedRect(x: rect.midX - width / 2, y: rect.midY - height / 2, width: width, height: height)
    }

    /// Recorte de uma foto, em coordenadas normalizadas da imagem como ela
    /// aparece (já girada pela orientação da câmera).
    public struct CropBox: Equatable, Sendable {
        public var rect: NormalizedRect
        public var angle: Double

        public init(rect: NormalizedRect, angle: Double = 0) {
            self.rect = rect
            self.angle = angle
        }
    }

    /// O recorte que você deixou num exemplo (nil se não recortou).
    public static func crop(of example: ExampleRecord) -> CropBox? {
        let settings = example.settings
        guard settings.values["HasCrop"]?.lowercased() == "true",
              let top = settings.double("CropTop"), let left = settings.double("CropLeft"),
              let bottom = settings.double("CropBottom"), let right = settings.double("CropRight"),
              right > left, bottom > top else { return nil }
        let sensor = NormalizedRect(x: left, y: top, width: right - left, height: bottom - top)
        // Recorte de quase a foto inteira não é enquadramento.
        guard sensor.area < 0.97 else { return nil }
        return CropBox(rect: toDisplay(sensor, orientation: example.orientation ?? 1), angle: settings.double("CropAngle") ?? 0)
    }

    /// Enquadra a foto como o exemplo foi enquadrado: mesma proporção, a
    /// pessoa no mesmo lugar e do mesmo tamanho dentro do recorte. Sem pessoa
    /// nas duas, repete o recorte do exemplo.
    public static func frame(_ photo: PhotoAnalysis, like example: ExampleRecord) -> CropBox? {
        guard let reference = crop(of: example) else { return nil }
        let photoAspect = aspect(photo.pixelWidth, photo.pixelHeight, orientation: photo.orientation)
        let exampleAspect = aspect(example.pixelWidth, example.pixelHeight, orientation: example.orientation)
        // Proporções diferentes (foto em pé × deitada): não dá para repetir.
        if let a = photoAspect, let b = exampleAspect, abs(a - b) / b > 0.05 { return nil }

        guard let exampleSubject = example.subject?.bounds, let photoSubject = photo.subject?.bounds,
              exampleSubject.height > 0.02, photoSubject.height > 0.02 else {
            return CropBox(rect: clamp(reference.rect), angle: reference.angle)
        }
        let r = reference.rect
        // Tamanho do recorte em relação à pessoa e onde ela fica dentro dele.
        let scale = r.height / exampleSubject.height
        let relativeX = (exampleSubject.midX - r.x) / r.width
        let relativeTop = (exampleSubject.y - r.y) / r.height
        var height = min(1, scale * photoSubject.height)
        // Não deixa o recorte mudar demais de tamanho em relação ao seu.
        height = min(max(height, r.height * 0.75), min(1, r.height * 1.25))
        let width = min(1, height * r.width / r.height)
        let x = photoSubject.midX - relativeX * width
        let y = photoSubject.y - relativeTop * height
        return CropBox(rect: clamp(NormalizedRect(x: x, y: y, width: width, height: height)), angle: reference.angle)
    }

    /// Grava o recorte no XMP (coordenadas do sensor, como o Lightroom usa).
    public static func apply(_ box: CropBox, orientation: Int?, to settings: inout DevelopSettings) {
        let sensor = toSensor(box.rect, orientation: orientation ?? 1)
        settings.values["HasCrop"] = "True"
        settings.values["CropTop"] = String(format: "%.6f", sensor.y)
        settings.values["CropLeft"] = String(format: "%.6f", sensor.x)
        settings.values["CropBottom"] = String(format: "%.6f", sensor.maxY)
        settings.values["CropRight"] = String(format: "%.6f", sensor.maxX)
        settings.values["CropAngle"] = String(format: "%.6f", box.angle)
    }

    // MARK: - Orientação

    /// Ponto da imagem como aparece → ponto do sensor (orientação EXIF).
    static func sensorPoint(_ u: Double, _ v: Double, orientation: Int) -> (Double, Double) {
        switch orientation {
        case 3: return (1 - u, 1 - v)
        case 6: return (v, 1 - u)
        case 8: return (1 - v, u)
        default: return (u, v)
        }
    }

    /// Ponto do sensor → ponto da imagem como aparece.
    static func displayPoint(_ x: Double, _ y: Double, orientation: Int) -> (Double, Double) {
        switch orientation {
        case 3: return (1 - x, 1 - y)
        case 6: return (1 - y, x)
        case 8: return (y, 1 - x)
        default: return (x, y)
        }
    }

    static func toSensor(_ rect: NormalizedRect, orientation: Int) -> NormalizedRect {
        convert(rect) { sensorPoint($0, $1, orientation: orientation) }
    }

    static func toDisplay(_ rect: NormalizedRect, orientation: Int) -> NormalizedRect {
        convert(rect) { displayPoint($0, $1, orientation: orientation) }
    }

    static func convert(_ rect: NormalizedRect, _ map: (Double, Double) -> (Double, Double)) -> NormalizedRect {
        let a = map(rect.x, rect.y), b = map(rect.maxX, rect.maxY)
        let x = min(a.0, b.0), y = min(a.1, b.1)
        return NormalizedRect(x: x, y: y, width: abs(a.0 - b.0), height: abs(a.1 - b.1))
    }

    /// Mantém o recorte dentro da foto (desloca antes de encolher).
    static func clamp(_ rect: NormalizedRect) -> NormalizedRect {
        let width = min(max(rect.width, 0.05), 1), height = min(max(rect.height, 0.05), 1)
        let x = min(max(rect.x, 0), 1 - width), y = min(max(rect.y, 0), 1 - height)
        return NormalizedRect(x: x, y: y, width: width, height: height)
    }

    /// Largura / altura da imagem como aparece.
    static func aspect(_ width: Int?, _ height: Int?, orientation: Int?) -> Double? {
        guard let width, let height, width > 0, height > 0 else { return nil }
        let rotated = orientation == 6 || orientation == 8
        return rotated ? Double(height) / Double(width) : Double(width) / Double(height)
    }
}
