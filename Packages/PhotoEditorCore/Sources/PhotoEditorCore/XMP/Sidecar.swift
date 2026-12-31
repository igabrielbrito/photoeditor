import Foundation

/// Arquivo XMP "sidecar": fica ao lado do RAW (`IMG_1234.CR2` → `IMG_1234.xmp`)
/// e é lido pelo Lightroom com os ajustes, a nota e as palavras-chave da foto.
public struct Sidecar: Equatable, Sendable {
    public var settings: DevelopSettings
    /// Nota em estrelas (0–5). `-1` é a convenção Adobe para "rejeitada".
    public var rating: Int?
    /// Rótulo de cor do Lightroom/Bridge ("Red", "Yellow", "Green", "Blue", "Purple").
    public var label: String?
    public var keywords: [String]
    public var creatorTool: String?
    /// Bandeira do Lightroom: 1 = selecionada, −1 = rejeitada, 0 = sem bandeira.
    public var pick: Int?

    public init(settings: DevelopSettings = .empty, rating: Int? = nil, label: String? = nil, keywords: [String] = [], creatorTool: String? = nil, pick: Int? = nil) {
        self.settings = settings
        self.rating = rating
        self.label = label
        self.keywords = keywords
        self.creatorTool = creatorTool
        self.pick = pick
    }

    public static func sidecarURL(for imageURL: URL) -> URL {
        imageURL.deletingPathExtension().appendingPathExtension("xmp")
    }

    // MARK: - Leitura

    public static func parse(_ xml: String) throws -> Sidecar {
        let root = try XMPParser.parse(xml)
        guard let rdf = root.firstDescendant(named: "rdf:RDF") else {
            throw XMPParseError.malformed("rdf:RDF ausente", offset: 0)
        }
        var sidecar = Sidecar()
        // Um sidecar pode ter vários rdf:Description; juntamos todos.
        for description in rdf.children where description.name == "rdf:Description" {
            sidecar.settings = sidecar.settings.merging(DevelopSettings(description: description))
            if let rating = description.attribute("xmp:Rating") ?? description.child("xmp:Rating")?.text {
                sidecar.rating = Int(Double(rating) ?? 0)
            }
            if let label = description.attribute("xmp:Label") ?? description.child("xmp:Label")?.text {
                sidecar.label = label
            }
            if let pick = description.attribute("xmpDM:pick") ?? description.child("xmpDM:pick")?.text {
                sidecar.pick = Double(pick).map { Int($0) }
            }
            if let tool = description.attribute("xmp:CreatorTool") ?? description.child("xmp:CreatorTool")?.text {
                sidecar.creatorTool = tool
            }
            if let bag = description.child("dc:subject")?.child("rdf:Bag") {
                sidecar.keywords += bag.children.compactMap { $0.name == "rdf:li" ? $0.text : nil }
            }
        }
        return sidecar
    }

    // MARK: - Escrita

    static let knownNamespaces: [String: String] = [
        "x": "adobe:ns:meta/",
        "rdf": "http://www.w3.org/1999/02/22-rdf-syntax-ns#",
        "xmp": "http://ns.adobe.com/xap/1.0/",
        "dc": "http://purl.org/dc/elements/1.1/",
        "crs": "http://ns.adobe.com/camera-raw-settings/1.0/",
        "photoshop": "http://ns.adobe.com/photoshop/1.0/",
        "xmpMM": "http://ns.adobe.com/xap/1.0/mm/",
        "stEvt": "http://ns.adobe.com/xap/1.0/sType/ResourceEvent#",
        "stRef": "http://ns.adobe.com/xap/1.0/sType/ResourceRef#",
        "tiff": "http://ns.adobe.com/tiff/1.0/",
        "exif": "http://ns.adobe.com/exif/1.0/",
        "aux": "http://ns.adobe.com/exif/1.0/aux/",
        "lr": "http://ns.adobe.com/lightroom/1.0/",
        "xmpDM": "http://ns.adobe.com/xmp/1.0/DynamicMedia/"
    ]

    /// Ordem em que os atributos `crs:` aparecem primeiro (o resto vem em ordem alfabética).
    static let leadingKeys = ["Version", "ProcessVersion", "WhiteBalance", "Temperature", "Tint", "Exposure2012"]

    /// Gera o XML do sidecar.
    public func xmlString(metadataDate: Date = Date()) -> String {
        var description = XMPNode("rdf:Description", attributes: [XMPAttribute("rdf:about", "")])

        var attributes: [XMPAttribute] = []
        if let creatorTool { attributes.append(XMPAttribute("xmp:CreatorTool", creatorTool)) }
        attributes.append(XMPAttribute("xmp:MetadataDate", Self.iso8601(metadataDate)))
        if let rating { attributes.append(XMPAttribute("xmp:Rating", String(rating))) }
        if let label, !label.isEmpty { attributes.append(XMPAttribute("xmp:Label", label)) }

        var settings = self.settings.removingPresetMetadata()
        if !settings.isEmpty {
            settings.values["HasSettings"] = "True"
        }
        let orderedKeys = Self.leadingKeys.filter { settings.values[$0] != nil }
            + settings.values.keys.filter { !Self.leadingKeys.contains($0) }.sorted()
        for key in orderedKeys {
            if let value = settings.values[key] {
                attributes.append(XMPAttribute("crs:" + key, value))
            }
        }

        var children: [XMPNode] = []
        if !keywords.isEmpty {
            let items = keywords.map { XMPNode("rdf:li", text: $0) }
            children.append(XMPNode("dc:subject", children: [XMPNode("rdf:Bag", children: items)]))
        }
        children += settings.elements

        description.attributes += attributes
        description.children = children

        // Declara todos os namespaces usados.
        let prefixes = description.usedPrefixes.subtracting(["rdf", "xml", "x"])
        let declarations = prefixes.sorted().compactMap { prefix -> XMPAttribute? in
            guard let uri = Self.knownNamespaces[prefix] else { return nil }
            return XMPAttribute("xmlns:" + prefix, uri)
        }
        description.attributes.insert(contentsOf: declarations, at: 1)

        let rdf = XMPNode("rdf:RDF", attributes: [XMPAttribute("xmlns:rdf", Self.knownNamespaces["rdf"]!)], children: [description])
        let root = XMPNode("x:xmpmeta", attributes: [
            XMPAttribute("xmlns:x", Self.knownNamespaces["x"]!),
            XMPAttribute("x:xmptk", "PhotoEditor XMP")
        ], children: [rdf])
        return root.xmlString()
    }

    static func iso8601(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }
}

/// Hash estável (FNV-1a 64) usado para saber se um arquivo ainda é exatamente
/// o que o app escreveu, ou se o usuário/Lightroom já mexeu nele.
public enum ContentHash {
    public static func fnv1a64(_ data: Data) -> UInt64 {
        var hash: UInt64 = 0xcbf29ce484222325
        data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
            for byte in buffer {
                hash ^= UInt64(byte)
                hash = hash &* 0x100000001b3
            }
        }
        return hash
    }

    public static func fnv1a64(_ string: String) -> UInt64 {
        fnv1a64(Data(string.utf8))
    }

    public static func hex(_ value: UInt64) -> String {
        let raw = String(value, radix: 16)
        return String(repeating: "0", count: max(0, 16 - raw.count)) + raw
    }
}
