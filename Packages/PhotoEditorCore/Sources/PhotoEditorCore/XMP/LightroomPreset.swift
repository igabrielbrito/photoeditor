import Foundation

/// Um preset de revelação do Lightroom (arquivo `.xmp`).
public struct LightroomPreset: Identifiable, Equatable, Hashable, Codable, Sendable {
    /// `crs:UUID` do preset (ou um identificador derivado do nome, se não houver).
    public var id: String
    public var name: String
    public var group: String?
    /// Nome do arquivo de origem, só para exibição.
    public var fileName: String?
    /// Ajustes do preset, já sem os metadados de preset.
    public var settings: DevelopSettings

    public init(id: String, name: String, group: String? = nil, fileName: String? = nil, settings: DevelopSettings) {
        self.id = id
        self.name = name
        self.group = group
        self.fileName = fileName
        self.settings = settings
    }

    public var displayName: String {
        if let group, !group.isEmpty { return "\(group) · \(name)" }
        return name
    }

    public enum ParseError: Error, Equatable, CustomStringConvertible {
        case noDescription
        case notADevelopPreset(type: String)

        public var description: String {
            switch self {
            case .noDescription: return tr("O arquivo não parece ser um preset do Lightroom")
            case let .notADevelopPreset(type): return tr("Um arquivo do tipo “\(type)” não é um preset de edição")
            }
        }
    }

    /// Lê um preset a partir do conteúdo de um arquivo `.xmp`.
    public static func parse(_ xml: String, fileName: String? = nil) throws -> LightroomPreset {
        let root = try XMPParser.parse(xml)
        guard let description = Self.mainDescription(in: root) else { throw ParseError.noDescription }

        let presetType = description.attribute("crs:PresetType") ?? description.child("crs:PresetType")?.text
        if let presetType, presetType != "Normal" {
            // "Look" são perfis de câmera/criativos, não presets de ajuste.
            throw ParseError.notADevelopPreset(type: presetType)
        }

        let name = description.attribute("crs:Name")
            ?? description.child("crs:Name")?.altText
            ?? fileName.map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent }
            ?? tr("Preset sem nome")
        let group = description.attribute("crs:Group") ?? description.child("crs:Group")?.altText
        let uuid = description.attribute("crs:UUID") ?? description.child("crs:UUID")?.text
        let settings = DevelopSettings(description: description).removingPresetMetadata()

        return LightroomPreset(
            id: uuid ?? "name:" + [group ?? "", name].joined(separator: "/"),
            name: name,
            group: group,
            fileName: fileName,
            settings: settings
        )
    }

    /// O `rdf:Description` de nível superior (filho direto de `rdf:RDF`) que contém ajustes `crs:`.
    static func mainDescription(in root: XMPNode) -> XMPNode? {
        guard let rdf = root.firstDescendant(named: "rdf:RDF") else { return nil }
        let descriptions = rdf.children.filter { $0.name == "rdf:Description" }
        return descriptions.first(where: { node in
            node.attributes.contains(where: { $0.name.hasPrefix("crs:") }) || node.children.contains(where: { $0.prefix == "crs" })
        }) ?? descriptions.first
    }
}
