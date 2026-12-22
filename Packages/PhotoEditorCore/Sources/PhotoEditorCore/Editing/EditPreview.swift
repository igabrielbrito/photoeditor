import Foundation

/// Como a foto fica com a edição, mais ou menos, para ver sem abrir o
/// Lightroom: luz, balanço de branco, curvas, cores, P&B e recorte.
///
/// É uma conta cor por cor em cima da prévia da câmera. O que o Lightroom faz
/// por região (máscaras, claridade, vinheta) e os perfis criativos ficam de
/// fora, então o resultado nunca é igual ao dele.
public struct EditPreview: Sendable {
    /// Uma cor como na tela (sRGB), de 0 a 1.
    public struct RGB: Equatable, Sendable {
        public var red, green, blue: Double

        public init(_ red: Double, _ green: Double, _ blue: Double) {
            self.red = red
            self.green = green
            self.blue = blue
        }

        func map(_ change: (Double) -> Double) -> RGB { RGB(change(red), change(green), change(blue)) }
        /// O brilho que o olho percebe.
        var luma: Double { 0.299 * red + 0.587 * green + 0.114 * blue }
    }

    /// O recorte, na foto como ela aparece (nil: a foto inteira).
    public let crop: NormalizedRect?
    public let isMonochrome: Bool
    /// A edição não muda a foto (ou só com ajustes que a prévia não imita).
    public let isNeutral: Bool

    private let balance: Matrix?
    private let exposure: Exposure
    private let tone: Table?
    private let channels: [Table?]
    private let mixer: Mixer?
    private let saturation: Double
    private let vibrance: Double
    private let grading: [Tint]

    /// `photo` diz com que branco e em que posição a foto foi feita.
    public init(_ settings: DevelopSettings, photo: PhotoAnalysis? = nil) {
        isMonochrome = Monochrome.isMonochrome(settings)
        crop = Self.crop(settings, orientation: photo?.orientation ?? 1)
        balance = Self.balance(settings, photo: photo)
        exposure = Exposure(ev: Stats.clamp(settings.double("Exposure2012") ?? 0, -5, 5))
        tone = Self.tone(settings)
        channels = ["Red", "Green", "Blue"].map { Self.points(settings.element("ToneCurvePV2012" + $0)).map(Table.init(curve:)) }
        mixer = Mixer(settings, monochrome: isMonochrome)
        saturation = Stats.clamp((settings.double("Saturation") ?? 0) / 100, -1, 1)
        vibrance = Stats.clamp((settings.double("Vibrance") ?? 0) / 100, -1, 1)
        grading = Self.grading(settings)
        isNeutral = !isMonochrome && crop == nil && balance == nil && exposure.gain == 1 && tone == nil
            && channels.allSatisfy { $0 == nil } && mixer == nil && saturation == 0 && vibrance == 0 && grading.isEmpty
    }

    /// A cor depois da edição.
    public func color(_ input: RGB) -> RGB {
        var light = input.map(Self.linear)
        if let balance { light = balance.apply(light) }
        var color = light.map { Self.encoded(exposure.apply($0)) }
        if let tone { color = color.map(tone.value) }
        color = RGB(
            channels[0]?.value(color.red) ?? color.red,
            channels[1]?.value(color.green) ?? color.green,
            channels[2]?.value(color.blue) ?? color.blue
        )
        if isMonochrome {
            let gray = Stats.clamp(mixer?.gray(color) ?? color.luma, 0, 1)
            color = RGB(gray, gray, gray)
        } else {
            if let mixer { color = mixer.apply(color) }
            color = saturated(color)
        }
        for tint in grading { color = tint.apply(color) }
        return color.map { Stats.clamp($0, 0, 1) }
    }

    /// A conta inteira numa tabela de cores (RGBA, com o vermelho variando
    /// primeiro), que a placa de vídeo aplica de uma vez.
    public func cube(size: Int) -> [Float] {
        var values: [Float] = []
        values.reserveCapacity(size * size * size * 4)
        let last = Double(size - 1)
        for blue in 0..<size {
            for green in 0..<size {
                for red in 0..<size {
                    let result = color(RGB(Double(red) / last, Double(green) / last, Double(blue) / last))
                    values.append(Float(result.red))
                    values.append(Float(result.green))
                    values.append(Float(result.blue))
                    values.append(1)
                }
            }
        }
        return values
    }

    // MARK: - Luz

    /// Exposição na luz (não no valor da tela), com um ombro para os claros
    /// não estourarem de uma vez.
    private struct Exposure: Sendable {
        let gain: Double
        private let knee = 0.5
        private var span = 1.0
        private var bend = 0.0
        private var scale = 1.0

        init(ev: Double) {
            gain = pow(2, ev)
            guard gain > 1 else { return }
            // Do joelho em diante, a curva sai com a mesma inclinação da reta
            // e chega ao branco exatamente onde a luz mais forte chegou.
            span = (gain - knee) / (1 - knee)
            bend = 1
            for _ in 0..<60 { bend = 1 - exp(-bend * span) }
            scale = 1 - exp(-bend * span)
        }

        func apply(_ value: Double) -> Double {
            let light = value * gain
            guard gain > 1, light > knee, bend > 1e-6, scale > 1e-6 else { return min(light, 1) }
            let position = (light - knee) / (1 - knee)
            return knee + (1 - knee) * min(1, (1 - exp(-bend * position)) / scale)
        }
    }

    static func linear(_ value: Double) -> Double {
        value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }

    static func encoded(_ value: Double) -> Double {
        let light = max(0, value)
        return light <= 0.0031308 ? light * 12.92 : 1.055 * pow(light, 1 / 2.4) - 0.055
    }

    /// Uma curva pronta, de 0 a 1.
    private struct Table: Sendable {
        private let values: [Double]

        init(_ change: (Double) -> Double) {
            values = (0...512).map { Stats.clamp(change(Double($0) / 512), 0, 1) }
        }

        init(curve points: [(x: Double, y: Double)]) { self.init(EditPreview.interpolation(points)) }

        func value(_ input: Double) -> Double {
            let position = Stats.clamp(input, 0, 1) * 512
            let index = min(511, Int(position))
            return values[index] + (values[index + 1] - values[index]) * (position - Double(index))
        }
    }

    /// Contraste, realces, sombras, brancos, pretos e as curvas.
    private static func tone(_ settings: DevelopSettings) -> Table? {
        func amount(_ key: String) -> Double { Stats.clamp((settings.double(key) ?? 0) / 100, -1, 1) }
        let haze = amount("Dehaze")
        let contrast = Stats.clamp(amount("Contrast2012") + haze * 0.35, -1, 1)
        let highlights = amount("Highlights2012"), shadows = amount("Shadows2012")
        let whites = amount("Whites2012"), blacks = Stats.clamp(amount("Blacks2012") - haze * 0.25, -1, 1)
        let parts = ["ParametricShadows", "ParametricDarks", "ParametricLights", "ParametricHighlights"].map(amount)
        let curve = points(settings.element("ToneCurvePV2012"))
        guard contrast != 0 || highlights != 0 || shadows != 0 || whites != 0 || blacks != 0 || parts.contains(where: { $0 != 0 }) || curve != nil else { return nil }

        /// Sobe e desce suave entre dois tons.
        func hill(_ value: Double, _ from: Double, _ to: Double) -> Double {
            guard value > from, value < to else { return 0 }
            let height = sin(.pi * (value - from) / (to - from))
            return height * height
        }
        let power = contrast >= 0 ? 1 + 0.5 * contrast : 1 / (1 - 0.5 * contrast)
        let finish = curve.map(interpolation)
        var highest = 0.0
        return Table { input in
            var value = input
            value += shadows * 0.12 * hill(input, 0, 0.6) + highlights * 0.12 * hill(input, 0.4, 1)
            value += input > 0.5 ? whites * 0.12 * pow(input * 2 - 1, 2) : blacks * 0.1 * pow(1 - input * 2, 2)
            value = Stats.clamp(value, 0, 1)
            let light = pow(value, power), dark = pow(1 - value, power)
            value = light / (light + dark)
            for (index, part) in parts.enumerated() where part != 0 {
                let middle = 0.125 + 0.25 * Double(index)
                value += part * 0.07 * hill(value, middle - 0.25, middle + 0.25)
            }
            // Um tom mais claro nunca fica mais escuro que o anterior.
            highest = max(highest, Stats.clamp(value, 0, 1))
            return finish?(highest) ?? highest
        }
    }

    /// Os pontos de uma curva (0–255), se ela não for a reta.
    static func points(_ element: XMPNode?) -> [(x: Double, y: Double)]? {
        guard let items = element?.child("rdf:Seq")?.children else { return nil }
        var points: [(x: Double, y: Double)] = []
        for item in items where item.name == "rdf:li" {
            let parts = (item.text ?? "").split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            guard parts.count == 2 else { continue }
            let x = parts[0] / 255
            if let last = points.last, x <= last.x { continue }
            points.append((x, parts[1] / 255))
        }
        guard points.count > 1, points.contains(where: { abs($0.x - $0.y) > 0.002 }) else { return nil }
        return points
    }

    /// Passa por todos os pontos sem inventar ondas entre eles.
    static func interpolation(_ points: [(x: Double, y: Double)]) -> (Double) -> Double {
        let count = points.count
        var slopes = [Double](repeating: 0, count: count)
        let steps = (0..<(count - 1)).map { (points[$0 + 1].y - points[$0].y) / (points[$0 + 1].x - points[$0].x) }
        slopes[0] = steps[0]
        slopes[count - 1] = steps[count - 2]
        for index in 1..<max(1, count - 1) where steps[index - 1] * steps[index] > 0 {
            slopes[index] = 2 * steps[index - 1] * steps[index] / (steps[index - 1] + steps[index])
        }
        return { input in
            if input <= points[0].x { return points[0].y }
            if input >= points[count - 1].x { return points[count - 1].y }
            let index = (points.firstIndex { $0.x > input } ?? count - 1) - 1
            let width = points[index + 1].x - points[index].x
            let t = (input - points[index].x) / width
            let t2 = t * t, t3 = t2 * t
            return (2 * t3 - 3 * t2 + 1) * points[index].y + (t3 - 2 * t2 + t) * width * slopes[index]
                + (3 * t2 - 2 * t3) * points[index + 1].y + (t3 - t2) * width * slopes[index + 1]
        }
    }

    // MARK: - Balanço de branco

    struct Matrix: Sendable {
        var rows: [[Double]]

        func apply(_ color: RGB) -> RGB {
            func row(_ index: Int) -> Double { rows[index][0] * color.red + rows[index][1] * color.green + rows[index][2] * color.blue }
            return RGB(max(0, row(0)), max(0, row(1)), max(0, row(2)))
        }

        func times(_ other: Matrix) -> Matrix {
            Matrix(rows: rows.map { row in (0..<3).map { column in (0..<3).reduce(0) { $0 + row[$1] * other.rows[$1][column] } } })
        }

        static func diagonal(_ values: [Double]) -> Matrix {
            Matrix(rows: (0..<3).map { row in (0..<3).map { $0 == row ? values[row] : 0 } })
        }

        static let lightToXYZ = Matrix(rows: [[0.4124564, 0.3575761, 0.1804375], [0.2126729, 0.7151522, 0.0721750], [0.0193339, 0.1191920, 0.9503041]])
        static let xyzToLight = Matrix(rows: [[3.2404542, -1.5371385, -0.4985314], [-0.9692660, 1.8760108, 0.0415560], [0.0556434, -0.2040259, 1.0572252]])
        /// O que cada tipo de cone do olho recebe (Bradford).
        static let xyzToCones = Matrix(rows: [[0.8951, 0.2664, -0.1614], [-0.7502, 1.7135, 0.0367], [0.0389, -0.0685, 1.0296]])
        static let conesToXYZ = Matrix(rows: [[0.9869929, -0.1470543, 0.1599627], [0.4323053, 0.5183603, 0.0492912], [-0.0085287, 0.0400428, 0.9684867]])
    }

    /// Da cor que a câmera mediu para a da edição.
    private static func balance(_ settings: DevelopSettings, photo: PhotoAnalysis?) -> Matrix? {
        guard settings["WhiteBalance"]?.lowercased() != "as shot",
              let measured = photo?.asShotTemperature, measured > 0,
              let chosen = settings.double("Temperature"), chosen > 0 else { return nil }
        let tint = photo?.asShotTint ?? 0
        let from = cones(kelvin: measured, tint: tint)
        let to = cones(kelvin: chosen, tint: photo?.asShotTint == nil ? 0 : settings.double("Tint") ?? tint)
        let gains = (0..<3).map { from[$0] / to[$0] }
        guard gains.contains(where: { abs($0 - 1) > 0.002 }) else { return nil }
        let matrix = Matrix.xyzToLight.times(.conesToXYZ).times(.diagonal(gains)).times(.xyzToCones).times(.lightToXYZ)
        // Muda a cor, não o brilho.
        let white = matrix.rows.map { $0.reduce(0, +) }
        let brightness = 0.2126729 * white[0] + 0.7151522 * white[1] + 0.0721750 * white[2]
        return Matrix(rows: matrix.rows.map { $0.map { $0 / brightness } })
    }

    /// A cor de uma luz, em Kelvin e com o desvio entre verde e magenta.
    private static func cones(kelvin: Double, tint: Double) -> [Double] {
        let t = Stats.clamp(kelvin, 1700, 15000)
        func locus(_ t: Double) -> (u: Double, v: Double) {
            ((0.860117757 + 1.54118254e-4 * t + 1.28641212e-7 * t * t) / (1 + 8.42420235e-4 * t + 7.08145163e-7 * t * t),
             (0.317398726 + 4.22806245e-5 * t + 4.20481691e-8 * t * t) / (1 - 2.89741816e-5 * t + 1.61456053e-7 * t * t))
        }
        let point = locus(t), next = locus(t + 10)
        let du = next.u - point.u, dv = next.v - point.v
        let length = (du * du + dv * dv).squareRoot()
        // Para o lado verde da linha (a foto compensa com magenta).
        let shift = Stats.clamp(tint, -150, 150) / 3000
        let u = point.u + dv / length * shift
        let v = point.v - du / length * shift
        let divisor = 2 * u - 8 * v + 4
        let x = 3 * u / divisor, y = 2 * v / divisor
        let xyz = [x / y, 1, (1 - x - y) / y]
        return Matrix.xyzToCones.rows.map { row in max(1e-4, zip(row, xyz).reduce(0) { $0 + $1.0 * $1.1 }) }
    }

    // MARK: - Cores

    /// Matiz (0–360), saturação e o maior valor.
    static func hsv(_ color: RGB) -> (hue: Double, saturation: Double, value: Double) {
        let high = max(color.red, color.green, color.blue), low = min(color.red, color.green, color.blue)
        let range = high - low
        guard range > 1e-9, high > 0 else { return (0, 0, high) }
        var hue: Double
        if high == color.red {
            hue = (color.green - color.blue) / range
        } else if high == color.green {
            hue = 2 + (color.blue - color.red) / range
        } else {
            hue = 4 + (color.red - color.green) / range
        }
        if hue < 0 { hue += 6 }
        return (hue * 60, range / high, high)
    }

    static func rgb(hue: Double, saturation: Double, value: Double) -> RGB {
        let turn = (hue.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 60
        func channel(_ offset: Double) -> Double {
            let k = (offset + turn).truncatingRemainder(dividingBy: 6)
            return value - value * saturation * max(0, min(k, 4 - k, 1))
        }
        return RGB(channel(5), channel(3), channel(1))
    }

    /// Os oito controles por cor (matiz, saturação e luminância, ou o peso de
    /// cada uma no P&B).
    private struct Mixer: Sendable {
        /// Onde fica cada cor, na ordem de `DevelopCatalog.colors`.
        private static let centers: [(name: String, hue: Double)] = [
            ("Red", 0), ("Orange", 30), ("Yellow", 60), ("Green", 120), ("Aqua", 180), ("Blue", 240), ("Purple", 275), ("Magenta", 315)
        ]
        private var hue: [Double] = []
        private var saturation: [Double] = []
        private var luminance: [Double] = []
        private var weights: [Double] = []

        init?(_ settings: DevelopSettings, monochrome: Bool) {
            func values(_ prefix: String) -> [Double] {
                Self.centers.map { Stats.clamp((settings.double(prefix + $0.name) ?? 0) / 100, -1, 1) }
            }
            hue = values("HueAdjustment")
            saturation = values("SaturationAdjustment")
            luminance = values("LuminanceAdjustment")
            weights = values("GrayMixer")
            let used = monochrome ? weights : hue + saturation + luminance
            guard used.contains(where: { $0 != 0 }) else { return nil }
        }

        /// As duas cores mais próximas, e quanto a foto é da segunda.
        private func neighbors(_ hue: Double) -> (first: Int, second: Int, share: Double, width: Double) {
            let first = Self.centers.lastIndex { $0.hue <= hue } ?? 0
            let second = (first + 1) % Self.centers.count
            let end = second == 0 ? 360 : Self.centers[second].hue
            let width = end - Self.centers[first].hue
            return (first, second, (hue - Self.centers[first].hue) / width, width)
        }

        private func blend(_ values: [Double], _ place: (first: Int, second: Int, share: Double, width: Double)) -> Double {
            values[place.first] * (1 - place.share) + values[place.second] * place.share
        }

        func apply(_ color: RGB) -> RGB {
            let hsv = EditPreview.hsv(color)
            guard hsv.saturation > 0.001 else { return color }
            let place = neighbors(hsv.hue)
            let turn = blend(hue, place) * 25
            let more = blend(saturation, place), lighter = blend(luminance, place)
            let before = color.luma
            var result = EditPreview.rgb(hue: hsv.hue + turn, saturation: hsv.saturation, value: hsv.value)
            // Girar a cor ou tirar saturação não muda o brilho.
            let shift = before - result.luma
            result = result.map { $0 + shift }
            let factor = more >= 0 ? 1 + more * 0.8 : 1 + more
            result = result.map { before + ($0 - before) * factor }
            let light = 1 + lighter * 0.5 * hsv.saturation
            return result.map { max(0, $0 * light) }
        }

        func gray(_ color: RGB) -> Double {
            let hsv = EditPreview.hsv(color)
            guard hsv.saturation > 0.001 else { return color.luma }
            return color.luma * (1 + blend(weights, neighbors(hsv.hue)) * 0.7 * hsv.saturation)
        }
    }

    /// Saturação (todas as cores) e vibração (mais nas cores fracas).
    private func saturated(_ color: RGB) -> RGB {
        guard saturation != 0 || vibrance != 0 else { return color }
        let hsv = Self.hsv(color), luma = color.luma
        let weak = 1 - hsv.saturation
        let factor = (1 + saturation) * max(0, 1 + vibrance * 0.7 * weak)
        return color.map { luma + ($0 - luma) * factor }
    }

    /// Cor colocada nas sombras, nos meios-tons, nos realces ou em tudo.
    private struct Tint: Sendable {
        enum Place { case shadows, midtones, highlights, everywhere }
        let place: Place
        let push: RGB
        let lighter: Double

        init?(_ settings: DevelopSettings, _ place: Place, hue: String, saturation: String, luminance: String) {
            let amount = Stats.clamp((settings.double(saturation) ?? 0) / 100, 0, 1)
            lighter = Stats.clamp((settings.double(luminance) ?? 0) / 100, -1, 1)
            guard amount > 0 || lighter != 0 else { return nil }
            self.place = place
            let color = EditPreview.rgb(hue: settings.double(hue) ?? 0, saturation: 1, value: 1)
            let luma = color.luma
            push = color.map { ($0 - luma) * amount * 0.3 }
        }

        func apply(_ color: RGB) -> RGB {
            let luma = Stats.clamp(color.luma, 0, 1)
            let weight: Double
            switch place {
            case .shadows: weight = (1 - luma) * (1 - luma)
            case .midtones: weight = 4 * luma * (1 - luma)
            case .highlights: weight = luma * luma
            case .everywhere: weight = 1
            }
            // Preto e branco puros não recebem cor.
            let room = min(1, 6 * luma, 6 * (1 - luma)) * weight
            return RGB(
                color.red + push.red * room + lighter * 0.15 * weight * luma,
                color.green + push.green * room + lighter * 0.15 * weight * luma,
                color.blue + push.blue * room + lighter * 0.15 * weight * luma
            )
        }
    }

    private static func grading(_ settings: DevelopSettings) -> [Tint] {
        [
            Tint(settings, .shadows, hue: "SplitToningShadowHue", saturation: "SplitToningShadowSaturation", luminance: "ColorGradeShadowLum"),
            Tint(settings, .midtones, hue: "ColorGradeMidtoneHue", saturation: "ColorGradeMidtoneSat", luminance: "ColorGradeMidtoneLum"),
            Tint(settings, .highlights, hue: "SplitToningHighlightHue", saturation: "SplitToningHighlightSaturation", luminance: "ColorGradeHighlightLum"),
            Tint(settings, .everywhere, hue: "ColorGradeGlobalHue", saturation: "ColorGradeGlobalSat", luminance: "ColorGradeGlobalLum")
        ].compactMap { $0 }
    }

    // MARK: - Recorte

    private static func crop(_ settings: DevelopSettings, orientation: Int) -> NormalizedRect? {
        guard settings["HasCrop"]?.lowercased() == "true",
              let top = settings.double("CropTop"), let left = settings.double("CropLeft"),
              let bottom = settings.double("CropBottom"), let right = settings.double("CropRight"),
              right > left, bottom > top else { return nil }
        let rect = Framing.clamp(Framing.toDisplay(NormalizedRect(x: left, y: top, width: right - left, height: bottom - top), orientation: orientation))
        return rect.area > 0.995 ? nil : rect
    }
}
