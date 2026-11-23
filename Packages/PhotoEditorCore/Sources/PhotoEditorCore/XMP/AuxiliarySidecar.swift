import Foundation

/// Leitor tolerante do arquivo `.acr` que o Lightroom grava ao lado do XMP
/// desde o Lightroom Classic 15 (e na aba Local do Lightroom desktop).
///
/// A Adobe coloca nele os ajustes "pesados" (Denoise com IA, máscaras,
/// Super Resolução, remoção de distrações) para manter o XMP pequeno. O
/// formato não é documentado, então a leitura é em camadas:
///
/// 1. se for XMP em texto, lê normalmente;
/// 2. se estiver comprimido (zlib/deflate), descomprime (só no macOS);
/// 3. se for binário, procura pacotes XMP e atributos `crs:` embutidos;
/// 4. em último caso, só detecta se o Denoise foi usado.
public enum AuxiliarySidecar {
    public struct Contents: Equatable, Sendable {
        public var settings: DevelopSettings
        /// O arquivo menciona Denoise (com IA).
        public var mentionsDenoise: Bool
        /// Conseguiu ler ajustes estruturados (não só detectar palavras).
        public var isStructured: Bool

        public init(settings: DevelopSettings = .empty, mentionsDenoise: Bool = false, isStructured: Bool = false) {
            self.settings = settings
            self.mentionsDenoise = mentionsDenoise
            self.isStructured = isStructured
        }
    }

    public static func url(for imageURL: URL) -> URL {
        imageURL.deletingPathExtension().appendingPathExtension("acr")
    }

    public static func read(_ data: Data) -> Contents {
        read(data, depth: 0)
    }

    static func read(_ data: Data, depth: Int) -> Contents {
        guard !data.isEmpty else { return Contents() }

        // 1. XMP em texto
        if let text = String(data: data, encoding: .utf8), text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("<"),
           let sidecar = try? Sidecar.parse(text) {
            return Contents(settings: sidecar.settings, mentionsDenoise: mentionsDenoise(text), isStructured: true)
        }

        // 2. Comprimido
        if depth < 2, let inflated = inflate(data), inflated != data {
            let contents = read(inflated, depth: depth + 1)
            if contents.isStructured || contents.mentionsDenoise { return contents }
        }

        // 3. Binário com XMP ou atributos embutidos
        let ascii = asciiView(data)
        var settings = DevelopSettings()
        var structured = false
        if let start = ascii.range(of: "<x:xmpmeta"), let end = ascii.range(of: "</x:xmpmeta>", range: start.upperBound..<ascii.endIndex) {
            let packet = String(ascii[start.lowerBound..<end.upperBound])
            if let sidecar = try? Sidecar.parse(packet) {
                settings = sidecar.settings
                structured = true
            }
        }
        if !structured {
            let attributes = embeddedAttributes(in: ascii)
            if !attributes.isEmpty {
                settings.values = attributes
                structured = true
            }
        }
        return Contents(settings: settings, mentionsDenoise: mentionsDenoise(ascii), isStructured: structured)
    }

    // MARK: - Denoise

    /// Indica se os ajustes usam Denoise (qualquer chave/elemento com "Denoise"
    /// e valor que não seja zero/falso).
    public static func usesDenoise(_ settings: DevelopSettings) -> Bool {
        for (key, value) in settings.values where key.range(of: "denoise", options: .caseInsensitive) != nil {
            let normalized = value.trimmingCharacters(in: .whitespaces).lowercased()
            if normalized == "false" || normalized.isEmpty { continue }
            if let number = DevelopSettings.parseNumber(normalized), number == 0 { continue }
            return true
        }
        return settings.elements.contains { $0.localName.range(of: "denoise", options: .caseInsensitive) != nil }
    }

    static func mentionsDenoise(_ text: String) -> Bool {
        text.range(of: "denoise", options: .caseInsensitive) != nil
    }

    // MARK: - Auxiliares

    /// Bytes como texto, trocando o que não for ASCII imprimível por espaço.
    static func asciiView(_ data: Data) -> String {
        var scalars = String.UnicodeScalarView()
        scalars.reserveCapacity(data.count)
        for byte in data {
            if (byte >= 0x20 && byte < 0x7F) || byte == 0x0A || byte == 0x0D || byte == 0x09 {
                scalars.append(Unicode.Scalar(byte))
            } else {
                scalars.append(" ")
            }
        }
        return String(scalars)
    }

    /// Procura `crs:Nome="valor"` soltos no texto.
    static func embeddedAttributes(in text: String) -> [String: String] {
        var result: [String: String] = [:]
        var searchStart = text.startIndex
        while let match = text.range(of: "crs:", range: searchStart..<text.endIndex) {
            var cursor = match.upperBound
            var name = ""
            while cursor < text.endIndex, text[cursor].isLetter || text[cursor].isNumber || text[cursor] == "_" {
                name.append(text[cursor])
                cursor = text.index(after: cursor)
            }
            searchStart = cursor
            guard !name.isEmpty, cursor < text.endIndex, text[cursor] == "=" else { continue }
            let quoteIndex = text.index(after: cursor)
            guard quoteIndex < text.endIndex, text[quoteIndex] == "\"" else { continue }
            let valueStart = text.index(after: quoteIndex)
            guard let closing = text[valueStart...].firstIndex(of: "\""), text.distance(from: valueStart, to: closing) < 200 else { continue }
            result[name] = XMLEscaping.unescape(String(text[valueStart..<closing]))
            searchStart = text.index(after: closing)
        }
        return result
    }

    static func inflate(_ data: Data) -> Data? {
        #if canImport(Darwin)
        guard data.count > 2 else { return nil }
        // zlib (0x78 ..) ou deflate cru.
        if let output = try? (data as NSData).decompressed(using: .zlib) as Data {
            return output
        }
        if data.first == 0x78, let output = try? (data.dropFirst(2) as NSData).decompressed(using: .zlib) as Data {
            return output
        }
        return nil
        #else
        return nil
        #endif
    }
}
