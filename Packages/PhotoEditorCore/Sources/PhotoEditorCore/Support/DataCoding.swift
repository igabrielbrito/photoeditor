import Foundation

/// Como o app grava datas em JSON. Os arquivos novos guardam os segundos com
/// as frações (numa rajada, várias fotos caem no mesmo segundo, e sem a fração
/// a ordem delas se perde); os antigos, em texto, continuam abrindo.
enum DataCoding {
    static func encoder(pretty: Bool = false) -> JSONEncoder {
        let encoder = JSONEncoder()
        // O número que o próprio Date guarda: volta exatamente igual.
        encoder.dateEncodingStrategy = .deferredToDate
        encoder.outputFormatting = pretty ? [.prettyPrinted, .sortedKeys] : [.sortedKeys]
        return encoder
    }

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            if let seconds = try? container.decode(Double.self) { return Date(timeIntervalSinceReferenceDate: seconds) }
            let text = try container.decode(String.self)
            guard let date = parse(text) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Data inválida")
            }
            return date
        }
        return decoder
    }

    /// "2026-11-29T18:03:07Z" (o formato dos arquivos até a 0.10).
    static func parse(_ text: String) -> Date? {
        let digits = text.utf8.prefix(19)
        guard digits.count == 19, text.hasSuffix("Z") else { return try? Date(text, strategy: .iso8601) }
        func number(_ from: Int, _ count: Int) -> Int? {
            let start = digits.index(digits.startIndex, offsetBy: from)
            return Int(String(decoding: digits[start..<digits.index(start, offsetBy: count)], as: UTF8.self))
        }
        guard let year = number(0, 4), let month = number(5, 2), let day = number(8, 2),
              let hour = number(11, 2), let minute = number(14, 2), let second = number(17, 2),
              (1...12).contains(month), (1...31).contains(day) else { return nil }
        // Dias desde 1970 (calendário gregoriano), sem passar pelo Calendar: um
        // evento grande tem milhares de datas.
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yearOfEra = y - era * 400
        let dayOfYear = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        let days = era * 146_097 + dayOfEra - 719_468
        return Date(timeIntervalSince1970: Double(days * 86_400 + hour * 3600 + minute * 60 + second))
    }
}
