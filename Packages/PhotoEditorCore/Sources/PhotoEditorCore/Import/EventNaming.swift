import Foundation

/// Sugestões de nome de evento e de pasta.
public enum EventNaming {
    /// Os dias (de domingo a sábado) e as partes do dia. Não passam pela tradução
    /// do app: o nome sugerido fala o idioma dos eventos que a pessoa já tem.
    private static func words(_ language: AppLanguage) -> (weekdays: [String], periods: [String]) {
        switch language {
        case .portuguese: (["Domingo", "Segunda", "Terça", "Quarta", "Quinta", "Sexta", "Sábado"], ["Manhã", "Tarde", "Noite"])
        case .english: (["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"], ["Morning", "Afternoon", "Evening"])
        }
    }

    /// O idioma de um nome como "Culto Domingo Noite". nil = o nome não diz.
    public static func language(of name: String) -> AppLanguage? {
        let parts = Set(name.lowercased().split(separator: " ").map(String.init))
        return AppLanguage.allCases.first { language in
            let words = words(language)
            return (words.weekdays + words.periods).contains { parts.contains($0.lowercased()) }
        }
    }

    /// Ex.: prefixo "Culto" num domingo às 19h → "Culto Domingo Noite".
    public static func suggestedName(prefix: String, date: Date, language: AppLanguage = .current, calendar: Calendar = .current) -> String {
        let words = words(language), hour = calendar.component(.hour, from: date)
        let weekday = words.weekdays[max(0, min(6, calendar.component(.weekday, from: date) - 1))]
        let period = words.periods[(5..<12).contains(hour) ? 0 : (12..<18).contains(hour) ? 1 : 2]
        return [prefix.trimmingCharacters(in: .whitespaces), weekday, period].filter { !$0.isEmpty }.joined(separator: " ")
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
