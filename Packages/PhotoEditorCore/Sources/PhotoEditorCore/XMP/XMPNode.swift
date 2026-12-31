import Foundation

/// Um atributo XML, preservando o nome qualificado (ex.: `crs:Exposure2012`).
public struct XMPAttribute: Equatable, Hashable, Codable, Sendable {
    public var name: String
    public var value: String

    public init(_ name: String, _ value: String) {
        self.name = name
        self.value = value
    }
}

/// Árvore XML mínima usada para ler e escrever XMP.
///
/// O XMP do Lightroom é XML simples (sem DTD, sem conteúdo misto), então um
/// parser próprio é suficiente e se comporta igual em macOS e Linux. A ordem
/// dos atributos e dos filhos é preservada para que presets voltem ao disco
/// exatamente como o Lightroom os escreveu.
public struct XMPNode: Equatable, Hashable, Codable, Sendable {
    public var name: String
    public var attributes: [XMPAttribute]
    public var children: [XMPNode]
    /// Texto do elemento, quando ele não tem filhos.
    public var text: String?

    public init(_ name: String, attributes: [XMPAttribute] = [], children: [XMPNode] = [], text: String? = nil) {
        self.name = name
        self.attributes = attributes
        self.children = children
        self.text = text
    }

    public var prefix: String? {
        guard let colon = name.firstIndex(of: ":") else { return nil }
        return String(name[..<colon])
    }

    public var localName: String {
        guard let colon = name.firstIndex(of: ":") else { return name }
        return String(name[name.index(after: colon)...])
    }

    public func attribute(_ name: String) -> String? {
        attributes.first(where: { $0.name == name })?.value
    }

    public mutating func setAttribute(_ name: String, _ value: String?) {
        if let index = attributes.firstIndex(where: { $0.name == name }) {
            if let value { attributes[index].value = value } else { attributes.remove(at: index) }
        } else if let value {
            attributes.append(XMPAttribute(name, value))
        }
    }

    public func child(_ name: String) -> XMPNode? {
        children.first(where: { $0.name == name })
    }

    /// Busca em profundidade o primeiro elemento com esse nome (incluindo o próprio nó).
    public func firstDescendant(named name: String) -> XMPNode? {
        if self.name == name { return self }
        for child in children {
            if let found = child.firstDescendant(named: name) { return found }
        }
        return nil
    }

    /// Texto de uma propriedade XMP do tipo "Alt" (ex.: `crs:Name`), preferindo `x-default`.
    public var altText: String? {
        if let text, !text.isEmpty { return text }
        guard let alt = child("rdf:Alt") else { return nil }
        let items = alt.children.filter { $0.name == "rdf:li" }
        let preferred = items.first(where: { $0.attribute("xml:lang") == "x-default" }) ?? items.first
        return preferred?.text
    }

    /// Prefixos de namespace usados por este nó e por todos os descendentes.
    public var usedPrefixes: Set<String> {
        var result = Set<String>()
        if let prefix { result.insert(prefix) }
        for attribute in attributes {
            if let colon = attribute.name.firstIndex(of: ":") {
                let prefix = String(attribute.name[..<colon])
                if prefix != "xmlns" { result.insert(prefix) }
            }
        }
        for child in children { result.formUnion(child.usedPrefixes) }
        return result
    }
}

// MARK: - Serialização

extension XMPNode {
    /// Serializa o nó como XML com indentação de um espaço por nível (estilo Adobe).
    public func xmlString(level: Int = 0) -> String {
        var out = ""
        write(to: &out, level: level)
        return out
    }

    private func write(to out: inout String, level: Int) {
        let pad = String(repeating: " ", count: level)
        out += pad + "<" + name
        if attributes.count > 2 {
            let attrPad = pad + "   "
            for attribute in attributes {
                out += "\n" + attrPad + attribute.name + "=\"" + XMLEscaping.escapeAttribute(attribute.value) + "\""
            }
        } else {
            for attribute in attributes {
                out += " " + attribute.name + "=\"" + XMLEscaping.escapeAttribute(attribute.value) + "\""
            }
        }
        if children.isEmpty {
            if let text, !text.isEmpty {
                out += ">" + XMLEscaping.escapeText(text) + "</" + name + ">\n"
            } else {
                out += "/>\n"
            }
            return
        }
        out += ">\n"
        for child in children {
            child.write(to: &out, level: level + 1)
        }
        out += pad + "</" + name + ">\n"
    }
}

public enum XMLEscaping {
    public static func escapeText(_ value: String) -> String {
        var out = ""
        out.reserveCapacity(value.count)
        for character in value {
            switch character {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            default: out.append(character)
            }
        }
        return out
    }

    public static func escapeAttribute(_ value: String) -> String {
        var out = ""
        out.reserveCapacity(value.count)
        for character in value {
            switch character {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "\n": out += "&#xA;"
            case "\r": out += "&#xD;"
            case "\t": out += "&#x9;"
            default: out.append(character)
            }
        }
        return out
    }

    /// Decodifica entidades XML (`&amp;`, `&#233;`, `&#xE9;` ...).
    public static func unescape(_ value: String) -> String {
        guard value.contains("&") else { return value }
        var out = ""
        var index = value.startIndex
        while index < value.endIndex {
            let character = value[index]
            if character == "&", let semicolon = value[index...].firstIndex(of: ";") {
                let entity = value[value.index(after: index)..<semicolon]
                var replacement: String?
                switch entity {
                case "amp": replacement = "&"
                case "lt": replacement = "<"
                case "gt": replacement = ">"
                case "quot": replacement = "\""
                case "apos": replacement = "'"
                default:
                    if entity.hasPrefix("#x") || entity.hasPrefix("#X") {
                        if let code = UInt32(entity.dropFirst(2), radix: 16), let scalar = Unicode.Scalar(code) {
                            replacement = String(Character(scalar))
                        }
                    } else if entity.hasPrefix("#") {
                        if let code = UInt32(entity.dropFirst()), let scalar = Unicode.Scalar(code) {
                            replacement = String(Character(scalar))
                        }
                    }
                }
                if let replacement {
                    out += replacement
                    index = value.index(after: semicolon)
                    continue
                }
            }
            out.append(character)
            index = value.index(after: index)
        }
        return out
    }
}

// MARK: - Parser

public enum XMPParseError: Error, Equatable, CustomStringConvertible {
    case empty
    case malformed(String, offset: Int)

    public var description: String {
        switch self {
        case .empty: return tr("Arquivo XMP vazio")
        case let .malformed(reason, offset): return tr("XMP inválido (\(reason), posição \(offset))")
        }
    }
}

/// Parser XML pequeno e previsível, suficiente para XMP.
public struct XMPParser {
    private let bytes: [UInt8]
    private var index = 0
    /// Guarda os espaços do começo e do fim dos textos (para regravar um
    /// arquivo sem mudar o que não é do app).
    private var keepsWhitespace = false

    public static func parse(_ string: String) throws -> XMPNode {
        try parse(string, keepingWhitespace: false)
    }

    static func parse(_ string: String, keepingWhitespace: Bool) throws -> XMPNode {
        var parser = XMPParser(bytes: Array(string.utf8))
        parser.keepsWhitespace = keepingWhitespace
        return try parser.parseDocument()
    }

    public static func parse(data: Data) throws -> XMPNode {
        var parser = XMPParser(bytes: [UInt8](data))
        return try parser.parseDocument()
    }

    private init(bytes: [UInt8]) {
        // Ignora BOM UTF-8.
        if bytes.count >= 3, bytes[0] == 0xEF, bytes[1] == 0xBB, bytes[2] == 0xBF {
            self.bytes = Array(bytes.dropFirst(3))
        } else {
            self.bytes = bytes
        }
    }

    private mutating func parseDocument() throws -> XMPNode {
        while true {
            skipWhitespace()
            guard index < bytes.count else { throw XMPParseError.empty }
            if starts(with: "<?") {
                try skip(past: "?>")
            } else if starts(with: "<!--") {
                try skip(past: "-->")
            } else if starts(with: "<!") {
                try skip(past: ">")
            } else if bytes[index] == UInt8(ascii: "<") {
                return try parseElement()
            } else {
                throw XMPParseError.malformed(tr("conteúdo antes do elemento raiz"), offset: index)
            }
        }
    }

    private mutating func parseElement() throws -> XMPNode {
        try expect("<")
        let name = readName()
        guard !name.isEmpty else { throw XMPParseError.malformed(tr("nome de elemento vazio"), offset: index) }
        var node = XMPNode(name)

        // Atributos
        while true {
            skipWhitespace()
            guard index < bytes.count else { throw XMPParseError.malformed(tr("fim inesperado em <\(name)>"), offset: index) }
            if starts(with: "/>") {
                index += 2
                return node
            }
            if bytes[index] == UInt8(ascii: ">") {
                index += 1
                break
            }
            let attributeName = readName()
            guard !attributeName.isEmpty else { throw XMPParseError.malformed(tr("atributo inválido em <\(name)>"), offset: index) }
            skipWhitespace()
            try expect("=")
            skipWhitespace()
            guard index < bytes.count else { throw XMPParseError.malformed(tr("fim inesperado"), offset: index) }
            let quote = bytes[index]
            guard quote == UInt8(ascii: "\"") || quote == UInt8(ascii: "'") else {
                throw XMPParseError.malformed(tr("valor sem aspas em \(attributeName)"), offset: index)
            }
            index += 1
            let start = index
            while index < bytes.count, bytes[index] != quote { index += 1 }
            guard index < bytes.count else { throw XMPParseError.malformed(tr("aspas não fechadas"), offset: start) }
            let raw = String(decoding: bytes[start..<index], as: UTF8.self)
            index += 1
            node.attributes.append(XMPAttribute(attributeName, XMLEscaping.unescape(raw)))
        }

        // Conteúdo
        var text = ""
        while true {
            guard index < bytes.count else { throw XMPParseError.malformed(tr("elemento <\(name)> não fechado"), offset: index) }
            if starts(with: "</") {
                index += 2
                let closing = readName()
                guard closing == name else {
                    throw XMPParseError.malformed(tr("esperado </\(name)>, encontrado </\(closing)>"), offset: index)
                }
                skipWhitespace()
                try expect(">")
                break
            } else if starts(with: "<!--") {
                try skip(past: "-->")
            } else if starts(with: "<![CDATA[") {
                index += 9
                let start = index
                try skip(past: "]]>")
                text += String(decoding: bytes[start..<(index - 3)], as: UTF8.self)
            } else if starts(with: "<?") {
                try skip(past: "?>")
            } else if bytes[index] == UInt8(ascii: "<") {
                node.children.append(try parseElement())
            } else {
                let start = index
                while index < bytes.count, bytes[index] != UInt8(ascii: "<") { index += 1 }
                text += XMLEscaping.unescape(String(decoding: bytes[start..<index], as: UTF8.self))
            }
        }
        if node.children.isEmpty {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            node.text = trimmed.isEmpty ? nil : (keepsWhitespace ? text : trimmed)
        }
        return node
    }

    // MARK: helpers

    private func isWhitespace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D
    }

    private mutating func skipWhitespace() {
        while index < bytes.count, isWhitespace(bytes[index]) { index += 1 }
    }

    private func starts(with literal: String) -> Bool {
        let utf8 = Array(literal.utf8)
        guard index + utf8.count <= bytes.count else { return false }
        for (offset, byte) in utf8.enumerated() where bytes[index + offset] != byte {
            return false
        }
        return true
    }

    private mutating func skip(past literal: String) throws {
        let start = index
        while index < bytes.count {
            if starts(with: literal) {
                index += literal.utf8.count
                return
            }
            index += 1
        }
        throw XMPParseError.malformed(tr("esperado \(literal)"), offset: start)
    }

    private mutating func expect(_ literal: String) throws {
        guard starts(with: literal) else { throw XMPParseError.malformed(tr("esperado \(literal)"), offset: index) }
        index += literal.utf8.count
    }

    private mutating func readName() -> String {
        let start = index
        while index < bytes.count {
            let byte = bytes[index]
            if isWhitespace(byte) || byte == UInt8(ascii: "/") || byte == UInt8(ascii: ">") || byte == UInt8(ascii: "=") {
                break
            }
            index += 1
        }
        return String(decoding: bytes[start..<index], as: UTF8.self)
    }
}
