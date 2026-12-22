import Foundation

/// Sugestões de nome de evento e de pasta.
public enum EventNaming {
    static let weekdays = ["Domingo", "Segunda", "Terça", "Quarta", "Quinta", "Sexta", "Sábado"]

    public static func weekdayName(for date: Date, calendar: Calendar = .current) -> String {
        let index = calendar.component(.weekday, from: date) - 1
        return weekdays[max(0, min(6, index))]
    }

    public static func periodName(for date: Date, calendar: Calendar = .current) -> String {
        let hour = calendar.component(.hour, from: date)
        switch hour {
        case 5..<12: return "Manhã"
        case 12..<18: return "Tarde"
        default: return "Noite"
        }
    }

    /// Ex.: prefixo "Culto" num domingo às 19h → "Culto Domingo Noite".
    public static func suggestedName(prefix: String, date: Date, calendar: Calendar = .current) -> String {
        let parts = [prefix.trimmingCharacters(in: .whitespaces), weekdayName(for: date, calendar: calendar), periodName(for: date, calendar: calendar)]
        return parts.filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Ex.: "2026-11-23 Culto Domingo Noite".
    public static func folderName(eventName: String, date: Date, calendar: Calendar = .current) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        let datePart = String(format: "%04ld-%02ld-%02ld", components.year ?? 0, components.month ?? 0, components.day ?? 0)
        let name = sanitize(eventName)
        return name.isEmpty ? datePart : "\(datePart) \(name)"
    }

    /// O primeiro nome livre: "Culto Domingo", "Culto Domingo 2", "Culto Domingo 3"...
    public static func freeName(_ name: String, isTaken: (String) -> Bool) -> String {
        guard isTaken(name) else { return name }
        for number in 2...999 where !isTaken("\(name) \(number)") { return "\(name) \(number)" }
        return "\(name) \(UUID().uuidString.prefix(4))"
    }

    /// Remove caracteres que não podem aparecer em nomes de pasta.
    public static func sanitize(_ name: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        let cleaned = name.unicodeScalars.map { forbidden.contains($0) ? " " : String($0) }.joined()
        return cleaned
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    /// Data mais representativa de um conjunto de fotos (a mediana, para ignorar
    /// uma ou outra foto com relógio errado ou de outro dia).
    public static func representativeDate(_ dates: [Date]) -> Date? {
        guard !dates.isEmpty else { return nil }
        let sorted = dates.sorted()
        return sorted[sorted.count / 2]
    }
}

/// Nomes curtos de câmera, para as telas e para os arquivos.
public enum CameraNames {
    /// "Canon EOS 5D Mark III" → "5D Mark III"
    public static func displayName(_ model: String) -> String {
        let name = withoutBrand(model).trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? model : name
    }

    private static func withoutBrand(_ model: String) -> String {
        var name = " " + model + " "
        for brand in ["Canon", "CANON", "EOS", "NIKON CORPORATION", "NIKON", "Nikon", "SONY", "Sony", "FUJIFILM", "Fujifilm", "Panasonic", "OLYMPUS", "OM Digital Solutions", "Leica", "LEICA", "DIGITAL"] {
            name = name.replacingOccurrences(of: " \(brand) ", with: " ")
        }
        return name
    }

    /// Para não repetir nome de arquivo: "Canon EOS 5D Mark III" → "5DIII";
    /// "Canon EOS 6D" → "6D"; "NIKON Z 6_2" → "Z6_2".
    public static func shortName(_ model: String) -> String {
        var name = withoutBrand(model)
        for (long, short) in [("Mark IV", "IV"), ("Mark III", "III"), ("Mark II", "II"), ("Mark I", "I")] {
            name = name.replacingOccurrences(of: long, with: short)
        }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-"))
        var result = ""
        for scalar in name.unicodeScalars where allowed.contains(scalar) {
            result.unicodeScalars.append(scalar)
        }
        return result.isEmpty ? "CAM" : result
    }
}
