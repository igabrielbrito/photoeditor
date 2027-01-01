import Foundation

/// Uma foto pronta, numa pasta de exportação, e o que dá para saber dela sem o
/// RAW: quando foi feita, por qual câmera, com qual edição e como ela é.
public struct ExportedPhoto: Identifiable, Equatable, Sendable {
    /// O caminho dentro da pasta conferida ("Entrega 2/IMG_0001.jpg").
    public var id: String { path }
    public var path: String
    public var bytes: Int64
    /// Quando o arquivo foi criado (a primeira exportação é a mais antiga).
    public var createdAt: Date
    public var modifiedAt: Date
    public var width: Int
    public var height: Int
    /// Quando a foto foi feita, até o segundo ("20261220193005").
    public var taken: String?
    /// A fração do segundo ("42"). Várias câmeras não gravam, ou gravam sempre zero.
    public var fraction: String?
    public var camera: String?
    public var serial: String?
    /// O que o Lightroom grava para dizer de qual arquivo a foto saiu.
    public var originalID: String?
    public var rawName: String?
    /// Os ajustes do Lightroom, quando ele os grava na exportação.
    public var edit: [String: String]?
    public var settings: DevelopSettings?
    public var look: PhotoLook?

    public init(path: String, bytes: Int64 = 0, createdAt: Date = .distantPast, modifiedAt: Date = .distantPast, width: Int = 0, height: Int = 0,
                taken: String? = nil, fraction: String? = nil, camera: String? = nil, serial: String? = nil, look: PhotoLook? = nil) {
        self.path = path
        self.bytes = bytes
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.width = width
        self.height = height
        self.camera = camera
        self.serial = serial
        self.look = look
        (self.taken, self.fraction) = Self.moment(taken, fraction: fraction)
    }

    public var name: String { (path as NSString).lastPathComponent }
    public var stem: String { (name as NSString).deletingPathExtension }
    /// A subpasta ("" = a própria pasta conferida).
    public var folder: String { (path as NSString).deletingLastPathComponent }
    var format: String {
        let type = (name as NSString).pathExtension.lowercased()
        return ["jpeg": "jpg", "tiff": "tif", "heif": "heic"][type] ?? type
    }
    var aspect: Double { width > 0 && height > 0 ? Double(width) / Double(height) : 0 }

    /// Os tipos em que o Lightroom exporta uma foto pronta. RAW e DNG nunca entram.
    public static let extensions: Set<String> = ["jpg", "jpeg", "tif", "tiff", "heic", "heif", "png", "avif", "jxl"]

    /// "2026:12:20 19:30:05" ou "2026-12-20T19:30:05.42-03:00" → até o segundo, e a fração.
    static func moment(_ text: String?, fraction: String?) -> (String?, String?) {
        guard let text else { return (nil, nil) }
        let parts = text.split(separator: ".", maxSplits: 1)
        let digits = String((parts.first ?? "").filter(\.isASCIIDigit).prefix(14))
        guard digits.count == 14, !digits.hasPrefix("0000") else { return (nil, nil) }
        var rest = String((fraction ?? (parts.count > 1 ? String(parts[1].prefix(while: \.isASCIIDigit)) : "")).filter(\.isASCIIDigit))
        while rest.last == "0" { rest.removeLast() }
        return (digits, rest.isEmpty ? nil : rest)
    }

    // MARK: - XMP

    /// Junta o que o Lightroom gravou no XMP da foto.
    public mutating func read(xmp: String) {
        guard let sidecar = try? Sidecar.parse(xmp), let rdf = (try? XMPParser.parse(xmp))?.firstDescendant(named: "rdf:RDF") else { return }
        func value(_ name: String) -> String? {
            for description in rdf.children where description.name == "rdf:Description" {
                if let text = description.attribute(name) ?? description.child(name)?.text, !text.isEmpty { return text }
            }
            return nil
        }
        originalID = value("xmpMM:OriginalDocumentID")
        rawName = value("crs:RawFileName")
        if taken == nil { (taken, fraction) = Self.moment(value("exif:DateTimeOriginal") ?? value("photoshop:DateCreated"), fraction: nil) }
        if camera == nil { camera = value("tiff:Model") }
        if serial == nil { serial = value("aux:SerialNumber") }
        let known = sidecar.settings.values.keys.contains { !DevelopCatalog.isMetadata($0) }
        settings = known ? sidecar.settings : nil
        edit = settings.map(DevelopComparison.fingerprint)
    }

    /// O XMP de dentro de uma foto, se ele estiver neste começo do arquivo.
    public static func xmp(in start: Data) -> String? {
        guard let open = start.range(of: Data("<x:xmpmeta".utf8)),
              let close = start.range(of: Data("</x:xmpmeta>".utf8), in: open.lowerBound..<start.endIndex) else { return nil }
        return String(decoding: start[open.lowerBound..<close.upperBound], as: UTF8.self)
    }
}

private extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}

/// A foto bem pequena, para comparar duas delas: 24 × 24 pontos de cor.
public struct PhotoLook: Equatable, Sendable {
    public static let side = 24
    /// Vermelho, verde e azul de cada ponto, linha a linha.
    public let pixels: [UInt8]
    let mean: Double
    /// Quanto os pontos variam: uma foto toda escura quase não tem o que comparar.
    let spread: Double
    /// Quanto os pontos têm de cor, em média (0 = tudo cinza).
    let chroma: Double

    public init?(pixels: [UInt8]) {
        guard pixels.count == Self.side * Self.side * 3 else { return nil }
        self.pixels = pixels
        var sum = 0.0, squares = 0.0
        for pixel in pixels {
            let value = Double(pixel)
            sum += value
            squares += value * value
        }
        let count = Double(pixels.count)
        mean = sum / count
        spread = max(0, squares / count - mean * mean).squareRoot()
        var colors = 0
        for index in stride(from: 0, to: pixels.count, by: 3) {
            let red = Int(pixels[index]), green = Int(pixels[index + 1]), blue = Int(pixels[index + 2])
            colors += max(red, green, blue) - min(red, green, blue)
        }
        chroma = Double(colors) / Double(pixels.count / 3)
    }

    /// Duas exportações da mesma edição mudam pouco (tamanho, qualidade, nitidez).
    static let tolerance = 2.5
    private static let cell = 20

    /// A diferença média aceita. Numa foto escura, tudo fica perto de tudo.
    private func tolerance(_ other: PhotoLook) -> Double { min(Self.tolerance, max(0.8, 0.06 * min(spread, other.spread))) }

    /// As duas são a mesma imagem, com a mesma edição?
    func matches(_ other: PhotoLook) -> Bool {
        let limit = tolerance(other)
        guard abs(mean - other.mean) <= limit else { return false }
        var sum = 0
        for index in pixels.indices {
            let difference = abs(Int(pixels[index]) - Int(other.pixels[index]))
            if difference > Self.cell { return false }
            sum += difference
        }
        return Double(sum) / Double(pixels.count) <= limit
    }

    /// Uma das duas é preto e branco, e a outra é colorida? (Uma cena quase sem
    /// cor fica no meio: não dá para dizer.)
    func isColorVersion(of other: PhotoLook) -> Bool { min(chroma, other.chroma) <= 1.5 && max(chroma, other.chroma) >= 4 }

    /// Tem o que comparar (não é uma imagem lisa)?
    var hasDetail: Bool { spread >= 6 }

    /// O mesmo desenho, mesmo com outra luz ou em preto e branco?
    func resembles(_ other: PhotoLook) -> Bool {
        let a = luma, b = other.luma
        let meanA = a.reduce(0, +) / Double(a.count), meanB = b.reduce(0, +) / Double(b.count)
        var both = 0.0, first = 0.0, second = 0.0
        for index in a.indices {
            let x = a[index] - meanA, y = b[index] - meanB
            both += x * y
            first += x * x
            second += y * y
        }
        guard first > 0, second > 0 else { return false }
        return both / (first * second).squareRoot() >= 0.9
    }

    private var luma: [Double] {
        var values: [Double] = []
        values.reserveCapacity(pixels.count / 3)
        for index in stride(from: 0, to: pixels.count, by: 3) {
            let red = Double(pixels[index]), green = Double(pixels[index + 1]), blue = Double(pixels[index + 2])
            values.append(red * 0.299 + green * 0.587 + blue * 0.114)
        }
        return values
    }
}
