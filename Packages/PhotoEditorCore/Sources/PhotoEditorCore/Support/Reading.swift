import Foundation

extension KeyedDecodingContainer {
    /// O valor do campo. Se ele falta ou está com defeito, o padrão: um valor
    /// estragado não derruba o resto do arquivo.
    func value<T: Decodable>(_ key: Key, or fallback: @autoclosure () -> T) -> T {
        if let found = try? decodeIfPresent(T.self, forKey: key) { return found }
        return fallback()
    }

    /// O valor do campo, ou nil se ele falta ou está com defeito.
    func optional<T: Decodable>(_ key: Key) -> T? {
        try? decodeIfPresent(T.self, forKey: key)
    }

    /// Os itens da lista que dá para ler (nil = o campo falta).
    func items<T: Decodable>(_ key: Key) -> [T]? {
        (try? decodeIfPresent([Lossy<T>].self, forKey: key))?.compactMap(\.value)
    }
}

/// Um item de lista que pode estar com defeito.
struct Lossy<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: Decoder) throws {
        value = try? Value(from: decoder)
    }
}

/// Lê listas em JSON aproveitando tudo o que dá: um item com defeito não
/// derruba os outros, e um arquivo cortado no meio (disco cheio, queda de
/// energia) devolve os itens inteiros que ele tem.
public enum JSONList {
    public struct Result<Item> {
        public var items: [Item]
        /// Itens com defeito (o último pedaço de um arquivo cortado conta como um).
        public var lost: Int

        public var isDamaged: Bool { lost > 0 }
    }

    public static func read<Item: Decodable>(_ type: Item.Type, from data: Data, decoder: JSONDecoder) -> Result<Item> {
        if let list = try? decoder.decode([Lossy<Item>].self, from: data) {
            let items = list.compactMap(\.value)
            return Result(items: items, lost: list.count - items.count)
        }
        return salvage(type, from: data, decoder: decoder)
    }

    /// O arquivo não é mais uma lista válida: procura os itens um por um.
    private static func salvage<Item: Decodable>(_ type: Item.Type, from data: Data, decoder: JSONDecoder) -> Result<Item> {
        var items: [Item] = []
        var lost = 0
        let bytes = [UInt8](data)
        var position = 0
        while let start = bytes[position...].firstIndex(of: UInt8(ascii: "{")) {
            if let end = endOfObject(bytes, from: start),
               let item = try? decoder.decode(Item.self, from: Data(bytes[start...end])) {
                items.append(item)
                position = end + 1
            } else {
                lost += 1
                // Pula para o começo do próximo item da lista ("},{").
                guard let next = nextItem(bytes, after: start + 1) else { break }
                position = next
            }
            if position >= bytes.count { break }
        }
        return Result(items: items, lost: max(1, lost))
    }

    /// Posição do "}" que fecha o objeto começado em `start` (nil = cortado).
    private static func endOfObject(_ bytes: [UInt8], from start: Int) -> Int? {
        var depth = 0
        var inText = false
        var escaped = false
        for index in start..<bytes.count {
            let byte = bytes[index]
            if inText {
                if escaped { escaped = false } else if byte == UInt8(ascii: "\\") { escaped = true } else if byte == UInt8(ascii: "\"") { inText = false }
                continue
            }
            switch byte {
            case UInt8(ascii: "\""): inText = true
            case UInt8(ascii: "{"): depth += 1
            case UInt8(ascii: "}"):
                depth -= 1
                if depth == 0 { return index }
            default: break
            }
        }
        return nil
    }

    private static func nextItem(_ bytes: [UInt8], after start: Int) -> Int? {
        var index = start
        while index + 2 < bytes.count {
            if bytes[index] == UInt8(ascii: "}") {
                // Aceita espaços e quebras de linha entre os itens.
                var next = index + 1
                while next < bytes.count, bytes[next] == 0x20 || bytes[next] == 0x0A || bytes[next] == 0x0D || bytes[next] == 0x09 { next += 1 }
                if next < bytes.count, bytes[next] == UInt8(ascii: ",") {
                    next += 1
                    while next < bytes.count, bytes[next] == 0x20 || bytes[next] == 0x0A || bytes[next] == 0x0D || bytes[next] == 0x09 { next += 1 }
                    if next < bytes.count, bytes[next] == UInt8(ascii: "{") { return next }
                }
            }
            index += 1
        }
        return nil
    }
}

/// Listas de números grandes (a "impressão digital" de cada foto tem 768) são
/// gravadas em base64: o arquivo fica menor e abre mais rápido. Os arquivos
/// antigos, com os números por extenso, continuam abrindo.
enum PackedFloats {
    static func pack(_ values: [Float]) -> Data {
        #if _endian(little)
        return values.withUnsafeBytes { Data($0) }
        #else
        return values.map { $0.bitPattern.littleEndian }.withUnsafeBytes { Data($0) }
        #endif
    }

    static func unpack(_ data: Data) -> [Float]? {
        guard data.count % 4 == 0 else { return nil }
        let count = data.count / 4
        let bits = [UInt32](unsafeUninitializedCapacity: count) { buffer, initialized in
            _ = data.copyBytes(to: UnsafeMutableRawBufferPointer(buffer))
            initialized = count
        }
        return bits.map { Float(bitPattern: UInt32(littleEndian: $0)) }
    }
}

extension KeyedDecodingContainer {
    func floats(_ key: Key) -> [Float]? {
        guard contains(key) else { return nil }
        if let data = try? decode(Data.self, forKey: key) { return PackedFloats.unpack(data) }
        return try? decode([Float].self, forKey: key)
    }
}

extension KeyedEncodingContainer {
    mutating func encodeFloats(_ values: [Float]?, forKey key: Key) throws {
        guard let values else { return }
        try encode(PackedFloats.pack(values), forKey: key)
    }
}
