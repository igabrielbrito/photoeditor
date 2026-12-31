import Foundation

/// O idioma do app, e a tradução dos textos.
///
/// Os textos são escritos em português no próprio código. A tradução de cada um
/// fica em `App/Resources/en.lproj/Localizable.strings`, com o texto em português
/// como chave: o SwiftUI procura ali os dele, e os outros passam por `tr`.
public enum AppLanguage: String, CaseIterable, Sendable {
    case portuguese = "pt-BR"
    case english = "en"

    /// De um código do sistema: "pt-BR", "pt_PT", "en-GB"... nil = o app não fala.
    public init?(code: String) {
        switch code.prefix(while: { $0 != "-" && $0 != "_" }).lowercased() {
        case "pt": self = .portuguese
        case "en": self = .english
        default: return nil
        }
    }

    /// Os sinais dos números: "3.016,5" ou "3,016.5".
    public var groupMark: String { self == .portuguese ? "." : "," }
    public var decimalMark: String { self == .portuguese ? "," : "." }

    /// O idioma do app aberto agora. Só muda quando o app abre de novo.
    public static var current: AppLanguage { translations.now.language }

    /// Usa outro idioma daqui em diante (nos testes).
    /// - Parameter table: a tradução de cada texto em português.
    public static func use(_ language: AppLanguage, table: [String: String] = [:]) {
        translations.now = Translations.Content(language: language, table: table)
    }

    /// Lê um arquivo `Localizable.strings`.
    public static func table(at file: URL) -> [String: String]? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: String]
    }

    fileprivate static let translations = Translations()
}

/// Um texto que a pessoa lê, no idioma do app: `tr("\(name) já está no Mac")`.
public func tr(_ text: LocalText) -> String { text.text }

/// Um texto escrito em português no código, com os valores separados das palavras.
public struct LocalText: ExpressibleByStringInterpolation, Sendable {
    /// O texto como está no arquivo de tradução: "%@ já está no Mac".
    public let key: String
    public let values: [String]

    public init(stringLiteral value: String) {
        key = value
        values = []
    }

    public init(stringInterpolation: Interpolation) {
        key = stringInterpolation.key
        values = stringInterpolation.values
    }

    public struct Interpolation: StringInterpolationProtocol, Sendable {
        fileprivate var key = "", values: [String] = []

        public init(literalCapacity: Int, interpolationCount: Int) {
            key.reserveCapacity(literalCapacity + 2 * interpolationCount)
            values.reserveCapacity(interpolationCount)
        }

        public mutating func appendLiteral(_ literal: String) { key += literal }

        public mutating func appendInterpolation(_ value: some CustomStringConvertible) {
            key += "%@"
            values.append(value.description)
        }
    }

    /// No idioma do app. Sem tradução, fica em português.
    public var text: String {
        let format = AppLanguage.translations.now.table[key] ?? key
        return values.isEmpty ? format : Self.fill(format, with: values)
    }

    /// Põe os valores no lugar de "%@" (na ordem) ou de "%2$@" (o segundo).
    static func fill(_ format: String, with values: [String]) -> String {
        var result = "", rest = format[...], next = 0
        result.reserveCapacity(format.utf8.count + values.reduce(0) { $0 + $1.utf8.count })
        while let mark = rest.firstIndex(of: "%") {
            result += rest[..<mark]
            let after = rest[rest.index(after: mark)...]
            let number = after.prefix { $0.isASCII && $0.isNumber }
            let tail = after[number.endIndex...]
            if after.first == "@" {
                result += next < values.count ? values[next] : ""
                next += 1
                rest = after.dropFirst()
            } else if let place = Int(number), tail.hasPrefix("$@") {
                result += values.indices.contains(place - 1) ? values[place - 1] : ""
                rest = tail.dropFirst(2)
            } else {
                result += "%"
                rest = after
            }
        }
        return result + rest
    }
}

/// O idioma e a tabela de tradução, lidos uma vez. Os textos saem de várias filas.
private final class Translations: @unchecked Sendable {
    struct Content {
        var language = AppLanguage.portuguese, table: [String: String] = [:]
    }

    private let lock = NSLock()
    private var content: Content?

    var now: Content {
        get { lock.withLock { read() } }
        set { lock.withLock { content = newValue } }
    }

    private func read() -> Content {
        if let content { return content }
        let content = Self.ofTheApp()
        self.content = content
        return content
    }

    /// O idioma que o macOS escolheu para o app: o das Preferências dele, ou o do Mac.
    private static func ofTheApp() -> Content {
        guard let code = Bundle.main.preferredLocalizations.first, AppLanguage(code: code) == .english,
              let file = Bundle.main.url(forResource: "Localizable", withExtension: "strings", subdirectory: nil, localization: code),
              let table = AppLanguage.table(at: file) else { return Content() }
        return Content(language: .english, table: table)
    }
}
