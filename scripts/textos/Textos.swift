// Confere os textos do app em inglês. O português fica no próprio código:
// - o que o SwiftUI escreve (`Text("…")`, `Button("…")`) já é procurado por ele
//   em `en.lproj/Localizable.strings`;
// - o que o código guarda numa `String` passa por `tr("…")`.
// Este programa acha todos os textos (com o SwiftSyntax) e diz qual está sem
// inglês, qual sobrou na lista, qual perdeu um valor e qual frase em português
// ficou fora das duas formas. Quem chama é `scripts/textos.sh`.
import Foundation
import SwiftParser
import SwiftSyntax

struct Place: Hashable { var line: Int, column: Int }

/// O que a conferência das telas (`confere_tipos.sh`) marcou em cada arquivo:
/// os textos que o SwiftUI procura e o formato de cada valor dentro deles.
struct Marks {
    var texts: Set<Place> = []
    var values: [Place: String] = [:]
}

/// Um texto achado no código.
struct Found {
    var file: String, line: Int
    /// A chave como aparece na lista: os valores viram "%@" ou "%lld".
    var key: String
}

/// Onde o português fica no código e não aparece para ninguém: testes, registro
/// e diagnóstico (que quem cuida do app lê).
let testFiles = ["ImportTest", "ImportTestGestures", "DemoData", "DemoDay", "SpeedTest", "WindowTest", "TestHands", "Snapshot", "AnalysisSimulator", "SampleImages", "StallLog", "ActivityLog"]
/// Nomes que são dado, e não texto do app: categorias do Vision, nomes de preset
/// em P&B, palavras-chave gravadas nas fotos, o título lido da release e o nome
/// de cada idioma nele mesmo, os dias da semana do nome dos eventos.
let dataFiles = ["SceneClassifier", "Monochrome", "SelectionModel", "ResidualCorrector", "SidecarComposer", "UpdateCatalog", "LanguageChoice", "EventNaming"]
let quietFunctions = ["diagnosticsText", "technicalText", "alternativeKeyword", "legacyEvents", "removeOldBackups", "showDemo"]
let quietCalls = ["log", "write", "precondition", "preconditionFailure", "assertionFailure", "fatalError", "backUpProfiles", "Regex", "dataCorruptedError", "Term"]
let portuguese = try! NSRegularExpression(pattern: "[À-ÖØ-öø-ÿ]|(?<![\\w.])(foto|fotos|evento|eventos|perfil|perfis|pasta|pastas|sem|uma|um|nenhum|nenhuma|nova|novo|mais|menos|neste|nesta|este|esta|dos|das|que|para|cartão)(?![\\w.])", options: .caseInsensitive)

final class Finder: SyntaxVisitor {
    let name: String, marks: Marks, converter: SourceLocationConverter
    var found: [Found] = [], loose: [Found] = [], functions: [String] = []

    init(name: String, marks: Marks, tree: SourceFileSyntax) {
        self.name = name
        self.marks = marks
        converter = SourceLocationConverter(fileName: name, tree: tree)
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind { functions.append(node.name.text); return .visitChildren }
    override func visitPost(_ node: FunctionDeclSyntax) { functions.removeLast() }
    override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind { functions.append(node.bindings.first?.pattern.trimmedDescription ?? ""); return .visitChildren }
    override func visitPost(_ node: VariableDeclSyntax) { functions.removeLast() }

    override func visit(_ node: StringLiteralExprSyntax) -> SyntaxVisitorContinueKind {
        let start = place(node.positionAfterSkippingLeadingTrivia)
        var text = "", hasValues = false
        for case .expressionSegment in node.segments { hasValues = true }
        for segment in node.segments {
            switch segment {
            case let .stringSegment(piece): text += Self.unescape(piece.content.text)
            case let .expressionSegment(value):
                let from = place(value.position), to = place(value.endPosition)
                let format = marks.values.first { $0.key.line == from.line && $0.key.column >= from.column && ($0.key.line < to.line || $0.key.column < to.column) }?.value ?? "%@"
                text += "\u{1}\(format)\u{2}"
            @unknown default: break
            }
        }
        if marks.texts.contains(start) {
            // Com um valor dentro, o SwiftUI escreve "%" como "%%".
            let key = hasValues ? text.replacingOccurrences(of: "%", with: "%%").replacingOccurrences(of: "\u{1}%%", with: "%") : text
            add(key, at: start)
        } else if isTranslated(node) {
            add(text.replacingOccurrences(of: "\u{1}", with: ""), at: start)
        } else if !isQuiet(node) {
            let plain = text.replacingOccurrences(of: "\u{1}%@\u{2}", with: " ")
            if portuguese.firstMatch(in: plain, range: NSRange(plain.startIndex..., in: plain)) != nil { loose.append(Found(file: name, line: start.line, key: plain)) }
        }
        return .visitChildren
    }

    private func add(_ key: String, at place: Place) {
        let key = key.replacingOccurrences(of: "\u{2}", with: "")
        // Só valores e sinais ("%@ · %@"): igual em qualquer idioma.
        let words = key.replacingOccurrences(of: "%([0-9]+\\$)?(@|lld|lf|f)", with: "", options: .regularExpression)
        guard words.range(of: "\\p{L}", options: .regularExpression) != nil else { return }
        found.append(Found(file: name, line: place.line, key: key))
    }

    private func place(_ position: AbsolutePosition) -> Place {
        let location = converter.location(for: position)
        return Place(line: location.line, column: location.column)
    }

    /// Direto dentro de `tr(…)`, mesmo que por um `a ? "…" : "…"`.
    private func isTranslated(_ node: StringLiteralExprSyntax) -> Bool {
        call(around: node)?.calledExpression.trimmedDescription == "tr"
    }

    private func call(around node: StringLiteralExprSyntax) -> FunctionCallExprSyntax? {
        var parent = node.parent
        while let now = parent {
            if let call = now.as(FunctionCallExprSyntax.self) { return call }
            if now.is(ExpressionSegmentSyntax.self) || now.is(CodeBlockItemSyntax.self) || now.is(ClosureExprSyntax.self) || now.is(AttributeSyntax.self) { return nil }
            parent = now.parent
        }
        return nil
    }

    private func isQuiet(_ node: StringLiteralExprSyntax) -> Bool {
        if functions.contains(where: quietFunctions.contains) { return true }
        var parent = node.parent
        while let now = parent {
            if now.as(LabeledExprSyntax.self)?.label?.text == "debugDescription" { return true }
            if let call = now.as(FunctionCallExprSyntax.self) {
                let called = call.calledExpression.trimmedDescription.split(separator: ".").last.map(String.init) ?? ""
                if quietCalls.contains(called) { return true }
            }
            if now.is(CodeBlockItemSyntax.self) || now.is(AttributeSyntax.self) { break }
            parent = now.parent
        }
        return false
    }

    static func unescape(_ text: String) -> String {
        guard text.contains("\\") else { return text }
        var out = "", rest = Substring(text)
        while let slash = rest.firstIndex(of: "\\") {
            out += rest[..<slash]
            rest = rest[rest.index(after: slash)...]
            guard let next = rest.first else { break }
            rest = rest.dropFirst()
            switch next {
            case "n": out += "\n"
            case "t": out += "\t"
            case "0": out += "\0"
            case "u":
                let code = rest.dropFirst().prefix { $0 != "}" }
                if let value = UInt32(code, radix: 16).flatMap(Unicode.Scalar.init) { out.unicodeScalars.append(value) }
                rest = rest.dropFirst(code.count + 2)
            default: out.append(next)
            }
        }
        return out + rest
    }
}

/// O valor de cada "%…", na ordem dos valores: "%2$@ de %1$lld" → ["lld", "@"].
func placeholders(_ text: String) -> [String] {
    let regex = try! NSRegularExpression(pattern: "%%|%(?:([0-9]+)\\$)?(@|lld|lf|f)")
    var byPlace: [Int: String] = [:], next = 1
    for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
        guard let kind = Range(match.range(at: 2), in: text) else { continue }
        let place = Range(match.range(at: 1), in: text).flatMap { Int(text[$0]) }
        byPlace[place ?? next] = String(text[kind])
        if place == nil { next += 1 }
    }
    return byPlace.sorted { $0.key < $1.key }.map(\.value)
}

func readMarks(_ outputs: [String]) -> [String: Marks] {
    var marks: [String: Marks] = [:]
    let regex = try! NSRegularExpression(pattern: "/fontes/(\\S+\\.swift):([0-9]+):([0-9]+): warning: .* is deprecated: (TEXTO|VALOR (\\S+))")
    for path in outputs {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
        for line in text.split(separator: "\n") where line.hasPrefix("/") {
            let line = String(line)
            guard let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) else { continue }
            func piece(_ index: Int) -> String? { Range(match.range(at: index), in: line).map { String(line[$0]) } }
            let file = "App/Sources/" + piece(1)!.replacingOccurrences(of: "__", with: "/")
            let place = Place(line: Int(piece(2)!)!, column: Int(piece(3)!)!)
            if let format = piece(5) { marks[file, default: Marks()].values[place] = format } else { marks[file, default: Marks()].texts.insert(place) }
        }
    }
    return marks
}

func readTable(_ path: String) -> [String: String] {
    guard let data = FileManager.default.contents(atPath: path) else { return [:] }
    guard let table = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String] else {
        print("\(path): o arquivo não pôde ser lido (falta uma aspa ou um ponto e vírgula?)")
        exit(1)
    }
    return table
}

/// As chaves repetidas somem na leitura, e o app ficaria com uma das duas.
func repeatedKeys(_ path: String) -> [String] {
    let text = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
    let regex = try! NSRegularExpression(pattern: "^(\"(?:[^\"\\\\]|\\\\.)*\") = \"", options: .anchorsMatchLines)
    var seen: Set<String> = [], repeated: [String] = []
    for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
        let key = String(text[Range(match.range(at: 1), in: text)!])
        if !seen.insert(key).inserted { repeated.append(key) }
    }
    return repeated
}

// MARK: -

let arguments = CommandLine.arguments
let work = arguments[1], list = arguments.count > 2 ? arguments[2] : nil
let marks = readMarks(["dev", "producao"].map { "\(work)/saida-\($0).txt" })
guard marks.values.contains(where: { !$0.texts.isEmpty }) else {
    print("Falta a conferência das telas: rode antes `bash scripts/confere_tipos.sh`.")
    exit(1)
}
var files: [String] = []
for root in ["App/Sources", "Packages/PhotoEditorCore/Sources"] {
    for case let file as String in FileManager.default.enumerator(atPath: root) ?? .init() where file.hasSuffix(".swift") { files.append(root + "/" + file) }
}
var found: [Found] = [], loose: [Found] = [], seenMarks = 0
for file in files.sorted() {
    let base = (file as NSString).lastPathComponent.replacingOccurrences(of: ".swift", with: "")
    guard !testFiles.contains(base) else { continue }
    let source = try String(contentsOfFile: file, encoding: .utf8)
    let tree = Parser.parse(source: source)
    let finder = Finder(name: file, marks: marks[file] ?? Marks(), tree: tree)
    finder.walk(tree)
    found += finder.found
    if !dataFiles.contains(base) { loose += finder.loose }
}

if let list {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.withoutEscapingSlashes, .prettyPrinted]
    try encoder.encode(found.map { [$0.file, String($0.line), $0.key] }).write(to: URL(fileURLWithPath: list))
}

let path = "App/Resources/en.lproj/Localizable.strings"
let table = readTable(path)
var problems: [String] = [], used: Set<String> = []
for text in found where used.insert(text.key).inserted {
    guard let english = table[text.key] else { problems.append("\(text.file):\(text.line): sem inglês: \(text.key)"); continue }
    if placeholders(english) != placeholders(text.key) { problems.append("\(path): valores diferentes: \(text.key) → \(english)") }
    // As pontas contam: " · análise em andamento" emenda no texto de antes.
    if english.isEmpty || english.first?.isWhitespace != text.key.first?.isWhitespace || english.last?.isWhitespace != text.key.last?.isWhitespace {
        problems.append("\(path): vazio, ou com um espaço a mais ou a menos na ponta: \(text.key)")
    }
}
problems += table.keys.filter { !used.contains($0) }.sorted().map { "\(path): sobrou (ninguém usa mais): \($0)" }
problems += repeatedKeys(path).map { "\(path): repetido: \($0)" }
problems += loose.map { "\($0.file):\($0.line): em português fora de `tr(…)`: \($0.key)" }

if problems.isEmpty {
    print("Textos conferidos: \(used.count) em português e em inglês.")
} else {
    problems.forEach { print($0) }
    print("\(problems.count) \(problems.count == 1 ? "problema" : "problemas") nos textos. O inglês fica em \(path).")
    exit(1)
}
