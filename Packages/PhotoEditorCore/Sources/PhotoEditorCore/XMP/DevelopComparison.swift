import Foundation

/// O que mudou nos ajustes de um XMP desde que o app gravou.
public enum DevelopChange: Equatable, Sendable {
    /// Nada: no máximo a forma do arquivo (e a nota, que é conferida à parte).
    case none
    /// Você mexeu na edição (ajustes que o app conhece).
    case edited([String])
    /// Só mudou algo que o app não conhece (um recurso novo do Lightroom). A
    /// foto é sua, mas não serve de exemplo: o resto da edição é a do app.
    case unknownFeature([String])

    public var keys: [String] {
        switch self {
        case .none: return []
        case let .edited(keys), let .unknownFeature(keys): return keys
        }
    }
}

/// Compara os ajustes de revelação de um XMP com os que o app gravou, do
/// jeito que o Lightroom os entende.
///
/// Quando o Lightroom regrava um XMP (ao mudar a nota, por exemplo), ele muda
/// a forma do arquivo: a ordem, o sinal "+", as casas decimais, acrescenta
/// todos os ajustes com o valor neutro, blocos vazios (Cor do Ponto) e o
/// perfil da lente. Nada disso é uma edição sua. Conta como edição:
/// - um ajuste que o app gravou e mudou de valor (ou sumiu);
/// - um ajuste que o app não gravou e que está fora do valor neutro;
/// - um ajuste que o app não conhece e não parece neutro.
public enum DevelopComparison {
    /// Marca da versão do resumo (os antigos não têm).
    static let formatKey = "#"
    static let currentFormat = "2"
    /// O arquivo já existia antes do app: os ajustes dele nunca são "do app".
    static let foreignFormat = "foreign"

    /// Resumo dos ajustes que o app gravou (fica guardado com a foto).
    public static func fingerprint(_ settings: DevelopSettings) -> [String: String] {
        var result: [String: String] = [formatKey: currentFormat]
        for (key, raw) in settings.values where !DevelopCatalog.isMetadata(key) {
            result[key] = normalize(raw)
        }
        for element in settings.elements where !DevelopCatalog.isMetadata(element.localName) {
            result["@" + element.localName] = digest(element)
        }
        return result
    }

    /// Resumo de um arquivo que não veio do app.
    static let foreignFingerprint = [formatKey: foreignFormat]

    /// Os ajustes do arquivo ainda são os que o app gravou?
    public static func matches(_ file: DevelopSettings, fingerprint written: [String: String]) -> Bool {
        change(file, fingerprint: written) == .none
    }

    /// Ajustes que mudaram (vazio = ainda são os do app). Útil para testes e diagnóstico.
    public static func differences(_ file: DevelopSettings, fingerprint written: [String: String]) -> [String] {
        change(file, fingerprint: written).keys
    }

    /// O que mudou no arquivo desde que o app gravou.
    public static func change(_ file: DevelopSettings, fingerprint written: [String: String]) -> DevelopChange {
        if written[formatKey] == foreignFormat { return .edited([formatKey]) }
        let current = fingerprint(file)
        // Os resumos até a 0.10 deixavam de fora as intensidades da correção de lente.
        let oldFormat = written[formatKey] == nil
        let wasBalance = written["WhiteBalance"] ?? (written["Temperature"] == nil ? "as shot" : "custom")
        let sameBalance = (current["WhiteBalance"] ?? wasBalance) == wasBalance

        var known: [String] = []
        var unknown: [String] = []
        for key in Set(written.keys).union(current.keys) where key != formatKey {
            if key.hasPrefix("@") {
                let name = String(key.dropFirst())
                guard elementChanged(name, written: written[key], current: current[key], values: current) else { continue }
                if DevelopCatalog.knownElements.contains(name) { known.append(key) } else { unknown.append(key) }
                continue
            }
            if DevelopCatalog.isMetadata(key) || DevelopCatalog.neverAnEdit.contains(key) { continue }
            if sameBalance {
                if key == "WhiteBalance" { continue }
                // Fora do "Personalizado", os números são só a leitura do Lightroom.
                if key == "Temperature" || key == "Tint", wasBalance != "custom" || written[key] == nil { continue }
            }
            if oldFormat, written[key] == nil, key.hasPrefix("LensProfile") { continue }
            if isIdle(key, written: written, current: current) { continue }
            guard valueChanged(key, written: written[key], current: current[key]) else { continue }
            if DevelopCatalog.knows(key) || DevelopCatalog.featurePrefixes.contains(where: { key.hasPrefix($0) }) {
                known.append(key)
            } else {
                unknown.append(key)
            }
        }
        if !known.isEmpty { return .edited((known + unknown).sorted()) }
        if !unknown.isEmpty { return .unknownFeature(unknown.sorted()) }
        return .none
    }

    /// Só os ajustes que fazem algo na foto: fora do valor neutro e com o
    /// ajuste de que dependem ligado.
    static func active(_ settings: DevelopSettings) -> [String: String] {
        let all = fingerprint(settings)
        return all.filter { key, value in
            if key == formatKey { return false }
            if key.hasPrefix("@") { return elementChanged(String(key.dropFirst()), written: nil, current: value, values: all) }
            if DevelopCatalog.neverAnEdit.contains(key) || isIdle(key, written: all, current: all) { return false }
            return valueChanged(key, written: nil, current: value)
        }
    }

    // MARK: - Regras

    /// O ajuste depende de outro que está desligado (nos dois lados)?
    private static func isIdle(_ key: String, written: [String: String], current: [String: String]) -> Bool {
        guard let masters = DevelopCatalog.masters[key] else { return false }
        return !masters.contains { DevelopCatalog.isActive($0, current[$0]) || DevelopCatalog.isActive($0, written[$0] ?? current[$0]) }
    }

    private static func valueChanged(_ key: String, written: String?, current: String?) -> Bool {
        switch (written, current) {
        case let (written?, current?):
            return !same(key, written, current)
        case let (written?, nil):
            // O Lightroom grava todos os ajustes que conhece. Um que sumiu só
            // conta se não era neutro e o app sabe o que ele faz.
            return DevelopCatalog.knows(key) && !isNeutral(key, written)
        case let (nil, current?):
            if let accepted = DevelopCatalog.variableDefaults[key], let number = Double(current), accepted.contains(number) { return false }
            return !isNeutral(key, current)
        case (nil, nil):
            return false
        }
    }

    static func isNeutral(_ key: String, _ value: String) -> Bool {
        if let neutral = DevelopCatalog.neutralNumbers[key] {
            guard let number = Double(value) else { return false }
            return same(number, neutral, tolerance: tolerance(for: key, neutral))
        }
        if let neutral = DevelopCatalog.neutralTexts[key] { return neutral.contains(value) }
        // Um ajuste desconhecido: zero, falso ou vazio não muda a foto.
        if let number = Double(value) { return number == 0 }
        return ["", "false", "none", "off"].contains(value)
    }

    /// Um bloco (curva, perfil, máscaras, retoques) mudou?
    private static func elementChanged(_ name: String, written: String?, current: String?, values: [String: String]) -> Bool {
        if DevelopCatalog.curveElements.contains(name) {
            // As curvas dos processos antigos não valem nada no processo atual.
            if !name.hasPrefix("ToneCurvePV2012"), written == nil { return false }
            return (written ?? "linear") != (current ?? "linear")
        }
        switch name {
        case "Look":
            if written == nil, let current { return !isDefaultLook(current, monochrome: values["ConvertToGrayscale"] == "true") }
            if current == nil, let written { return !isDefaultLook(written, monochrome: true) }
            return written != current
        case "ColorVariance":
            // Só vale junto com uma cor escolhida na Cor do Ponto.
            guard let points = values["@PointColors"], !isEmptyDigest(points) else { return false }
        default:
            break
        }
        let was = written ?? emptyDigest, now = current ?? emptyDigest
        if isEmptyDigest(was), isEmptyDigest(now) { return false }
        return !sameDigest(was, now)
    }

    private static func isDefaultLook(_ digest: String, monochrome: Bool) -> Bool {
        let name = digest.components(separatedBy: "|").first?.replacingOccurrences(of: "name=", with: "") ?? ""
        return DevelopCatalog.defaultLooks.contains(name) || (monochrome && name == "adobe monochrome")
    }

    // MARK: - Forma

    /// Número sem sinal "+" nem zeros sobrando; texto em minúsculas.
    static func normalize(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let number = DevelopSettings.parseNumber(trimmed), number.isFinite {
            return canonical(number)
        }
        return trimmed.lowercased()
    }

    static func canonical(_ number: Double) -> String {
        let rounded = (number * 10_000).rounded() / 10_000
        if rounded == rounded.rounded(), abs(rounded) < 1e12 { return String(Int(rounded)) }
        var text = String(format: "%.4f", rounded)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text == "-0" ? "0" : text
    }

    /// Dois valores (já normalizados) do mesmo ajuste são iguais?
    static func same(_ key: String, _ a: String, _ b: String) -> Bool {
        if a == b { return true }
        guard let x = Double(a), let y = Double(b) else { return false }
        return same(x, y, tolerance: tolerance(for: key, x))
    }

    static func same(_ x: Double, _ y: Double, tolerance: Double) -> Bool { abs(x - y) <= tolerance }

    /// O recorte é uma fração da foto: 0,01 já é 1% dela.
    static func tolerance(for key: String, _ value: Double) -> Double {
        if key.hasPrefix("Crop") { return 0.0006 }
        return max(0.011, abs(value) * 0.003)
    }

    /// Resumo de um bloco: os pontos da curva, o nome e a intensidade do
    /// perfil ou, nas listas, quantos itens há e o que eles têm.
    ///
    /// Nas máscaras, nos retoques e nos filtros só a quantidade conta: o
    /// Lightroom reescreve o conteúdo deles (mapas, resumos) sem você pedir.
    static func digest(_ element: XMPNode) -> String {
        let name = element.localName
        if DevelopCatalog.curveElements.contains(name) {
            let points = listItems(element).compactMap(\.text).map(numbers)
            if points.isEmpty || points == ["0,0", "255,255"] { return "linear" }
            return points.joined(separator: ";")
        }
        switch name {
        case "Look":
            let description = element.firstDescendant(named: "rdf:Description") ?? element
            let lookName = description.attribute("crs:Name") ?? description.child("crs:Name")?.altText ?? description.child("crs:Name")?.text ?? ""
            let amount = description.attribute("crs:Amount") ?? description.child("crs:Amount")?.text ?? "1"
            return "name=\(lookName.trimmingCharacters(in: .whitespaces).lowercased())|amount=\(normalize(amount))"
        case "PointColors", "ColorVariance":
            let rows = listItems(element).compactMap(\.text).map(numbers)
            // Sem cor escolhida, o Lightroom grava uma linha só com −1.
            let chosen = rows.filter { !$0.split(separator: ",").allSatisfy { $0 == "-1" } }
            return chosen.isEmpty ? "n=\(rows.count);empty" : "n=\(rows.count);" + chosen.joined(separator: "/")
        case "LensBlur":
            let description = element.firstDescendant(named: "rdf:Description") ?? element
            let active = description.attribute("crs:Active") ?? element.attribute("crs:Active") ?? description.child("crs:Active")?.text
            // O bloco existe mesmo com o desfoque desligado.
            if let active, active.lowercased() != "true" { return emptyDigest }
            return "present"
        case "FilterList":
            let filters = element.firstDescendant(named: "crs:Filters").map(listItems) ?? listItems(element)
            return "n=\(filters.count)"
        default:
            if element.children.contains(where: { listNames.contains($0.name) }) { return "n=\(listItems(element).count)" }
            let isEmpty = element.children.isEmpty && element.text == nil && !element.attributes.contains { $0.name.hasPrefix("crs:") }
            return isEmpty ? emptyDigest : "present"
        }
    }

    static let emptyDigest = "n=0"

    private static func isEmptyDigest(_ digest: String) -> Bool {
        digest == emptyDigest || digest == "linear" || digest.hasSuffix(";empty")
    }

    /// Os resumos antigos só tinham a quantidade ("n=1"): nesse caso compara só ela.
    private static func sameDigest(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let first = a.split(separator: ";", maxSplits: 1), second = b.split(separator: ";", maxSplits: 1)
        guard first.count == 1 || second.count == 1 else { return false }
        return first.first == second.first
    }

    private static func numbers(_ row: String) -> String {
        row.split(separator: ",").map { normalize(String($0)) }.joined(separator: ",")
    }

    private static let listNames: Set<String> = ["rdf:Seq", "rdf:Bag", "rdf:Alt"]

    static func listItems(_ element: XMPNode) -> [XMPNode] {
        guard let list = element.children.first(where: { listNames.contains($0.name) }) else { return [] }
        return list.children.filter { $0.name == "rdf:li" }
    }
}
