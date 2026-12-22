import Foundation

/// Um XMP que já está no disco, para trocar só o que é do app e deixar todo
/// o resto como está: título, copyright, cidade, GPS, giro, histórico e
/// qualquer outra coisa que o Lightroom (ou outro app) tenha posto ali.
struct SidecarDocument {
    private var root: XMPNode
    /// Caminho até o `rdf:RDF` (vazio = a própria raiz).
    private let rdfPath: [Int]
    /// Alguma coisa mudou de verdade?
    private(set) var isChanged = false

    /// nil se o arquivo não é um XMP que dá para completar.
    init?(_ xml: String) {
        guard let root = try? XMPParser.parse(xml, keepingWhitespace: true),
              let path = Self.path(to: "rdf:RDF", in: root) else { return nil }
        self.root = root
        rdfPath = path
        guard !descriptionIndexes.isEmpty else { return nil }
    }

    func xmlString() -> String { root.xmlString() }

    // MARK: - Propriedades simples

    /// Troca (ou tira, com nil) uma propriedade como `xmp:Rating` ou
    /// `crs:Exposure2012`, no lugar e na forma em que ela já está.
    mutating func set(_ name: String, _ value: String?) {
        var written = false
        for index in descriptionIndexes {
            edit(index) { description in
                var changed = false
                if let position = description.attributes.firstIndex(where: { $0.name == name }) {
                    if let value, !written {
                        written = true
                        if description.attributes[position].value != value {
                            description.attributes[position].value = value
                            changed = true
                        }
                    } else {
                        description.attributes.remove(at: position)
                        changed = true
                    }
                }
                while let position = description.children.firstIndex(where: { $0.name == name }) {
                    if let value, !written {
                        written = true
                        let node = XMPNode(name, text: value)
                        guard description.children[position] != node else { break }
                        description.children[position] = node
                        changed = true
                        break
                    }
                    description.children.remove(at: position)
                    changed = true
                }
                return changed
            }
        }
        guard let value, !written else { return }
        let target = targetIndex(for: name)
        edit(target) { description in
            Self.declare(name, in: &description)
            description.attributes.append(XMPAttribute(name, value))
            return true
        }
    }

    /// Troca (ou tira, com nil) um bloco como `crs:ToneCurvePV2012`.
    mutating func setElement(_ name: String, _ node: XMPNode?) {
        var written = false
        for index in descriptionIndexes {
            edit(index) { description in
                var changed = false
                var position = 0
                while position < description.children.count {
                    guard description.children[position].name == name else { position += 1; continue }
                    if let node, !written {
                        written = true
                        if description.children[position] != node {
                            description.children[position] = node
                            changed = true
                        }
                        position += 1
                    } else {
                        description.children.remove(at: position)
                        changed = true
                    }
                }
                // A mesma propriedade em forma de atributo sai: o bloco vale por ela.
                if node != nil, let attribute = description.attributes.firstIndex(where: { $0.name == name }) {
                    description.attributes.remove(at: attribute)
                    changed = true
                }
                return changed
            }
        }
        guard let node, !written else { return }
        edit(targetIndex(for: name)) { description in
            for prefix in node.usedPrefixes { Self.declare(prefix + ":", in: &description) }
            description.children.append(node)
            return true
        }
    }

    // MARK: - Palavras-chave

    /// Põe e tira palavras-chave, sem mexer nas outras (nem na ordem delas).
    mutating func updateKeywords(adding: [String], removing: Set<String>) {
        var present = Set<String>()
        for index in descriptionIndexes {
            edit(index) { description in
                var changed = false
                for container in ["dc:subject", "lr:hierarchicalSubject"] {
                    guard let subject = description.children.firstIndex(where: { $0.name == container }),
                          let list = description.children[subject].children.firstIndex(where: { Self.lists.contains($0.name) }) else { continue }
                    let before = description.children[subject].children[list].children
                    // Na versão hierárquica, a palavra é o último nível ("Pai|Filho").
                    let after = before.filter { item in
                        guard let text = Self.trimmed(item.text) else { return true }
                        let leaf = container == "dc:subject" ? text : String(text.split(separator: "|").last ?? "")
                        return !removing.contains(leaf)
                    }
                    if after.count != before.count {
                        changed = true
                        if after.isEmpty {
                            description.children.remove(at: subject)
                        } else {
                            description.children[subject].children[list].children = after
                        }
                    }
                    if container == "dc:subject" { present.formUnion(after.compactMap { Self.trimmed($0.text) }) }
                }
                return changed
            }
        }
        let missing = adding.filter { present.insert($0).inserted }
        guard !missing.isEmpty else { return }
        let items = missing.map { XMPNode("rdf:li", text: $0) }
        let owner = descriptionIndexes.first { index in
            description(index).children.contains { $0.name == "dc:subject" && $0.children.contains { Self.lists.contains($0.name) } }
        }
        edit(owner ?? descriptionIndexes[0]) { description in
            if owner != nil, let subject = description.children.firstIndex(where: { $0.name == "dc:subject" }),
               let list = description.children[subject].children.firstIndex(where: { Self.lists.contains($0.name) }) {
                description.children[subject].children[list].children += items
            } else {
                Self.declare("dc:", in: &description)
                description.children.removeAll { $0.name == "dc:subject" }
                description.children.append(XMPNode("dc:subject", children: [XMPNode("rdf:Bag", children: items)]))
            }
            return true
        }
    }

    // MARK: - Leitura

    /// Nomes dos ajustes `crs:` que o arquivo tem (sem o prefixo).
    var developKeys: Set<String> {
        var result = Set<String>()
        for index in descriptionIndexes {
            let description = description(index)
            for attribute in description.attributes where attribute.name.hasPrefix("crs:") { result.insert(String(attribute.name.dropFirst(4))) }
            for child in description.children where child.prefix == "crs" { result.insert(child.localName) }
        }
        return result
    }

    // MARK: - Navegação

    private static let lists: Set<String> = ["rdf:Bag", "rdf:Seq", "rdf:Alt"]

    private static func trimmed(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    private static func path(to name: String, in node: XMPNode) -> [Int]? {
        if node.name == name { return [] }
        for (index, child) in node.children.enumerated() {
            if let rest = path(to: name, in: child) { return [index] + rest }
        }
        return nil
    }

    private var rdf: XMPNode {
        var node = root
        for index in rdfPath { node = node.children[index] }
        return node
    }

    private var descriptionIndexes: [Int] {
        rdf.children.indices.filter { rdf.children[$0].name == "rdf:Description" }
    }

    private func description(_ index: Int) -> XMPNode { rdf.children[index] }

    /// Onde pôr uma propriedade nova: junto das outras do mesmo tipo.
    private func targetIndex(for name: String) -> Int {
        let indexes = descriptionIndexes
        let prefix = (name.split(separator: ":").first.map(String.init) ?? "") + ":"
        return indexes.first { index in
            let node = description(index)
            return node.attributes.contains { $0.name.hasPrefix(prefix) } || node.children.contains { $0.name.hasPrefix(prefix) }
        } ?? indexes[0]
    }

    private mutating func edit(_ index: Int, _ change: (inout XMPNode) -> Bool) {
        func apply(_ node: inout XMPNode, _ path: ArraySlice<Int>) -> Bool {
            guard let first = path.first else { return change(&node.children[index]) }
            return apply(&node.children[first], path.dropFirst())
        }
        if apply(&root, rdfPath[...]) { isChanged = true }
    }

    /// Declara o namespace do nome (repetir a declaração num nível de dentro é válido).
    private static func declare(_ name: String, in description: inout XMPNode) {
        guard let prefix = name.split(separator: ":", omittingEmptySubsequences: false).first.map(String.init),
              !prefix.isEmpty, !["rdf", "xml", "xmlns"].contains(prefix),
              let uri = Sidecar.knownNamespaces[prefix],
              description.attribute("xmlns:" + prefix) == nil else { return }
        let position = description.attributes.lastIndex { $0.name.hasPrefix("xmlns:") }.map { $0 + 1 }
            ?? description.attributes.firstIndex { $0.name == "rdf:about" }.map { $0 + 1 } ?? 0
        description.attributes.insert(XMPAttribute("xmlns:" + prefix, uri), at: position)
    }
}
