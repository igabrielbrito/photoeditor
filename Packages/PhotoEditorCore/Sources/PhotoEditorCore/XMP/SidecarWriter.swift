import Foundation

/// Grava sidecars sem nunca passar por cima de edições feitas no Lightroom.
///
/// O app guarda o hash de cada sidecar que escreveu. Se o arquivo no disco
/// mudou desde então (o Lightroom gravou suas edições nele), o app não toca
/// mais naquela foto.
public enum SidecarWriter {
    public enum Outcome: Equatable {
        case written(hash: String)
        /// Já existia um sidecar que não foi o app que escreveu (ou que foi editado depois).
        case keptExisting
    }

    public static func write(_ sidecar: Sidecar, for imageURL: URL, previousHash: String?, fileManager: FileManager = .default) throws -> Outcome {
        let url = Sidecar.sidecarURL(for: imageURL)
        if fileManager.fileExists(atPath: url.path) {
            let current = (try? Data(contentsOf: url)).map { ContentHash.hex(ContentHash.fnv1a64($0)) }
            guard let previousHash, current == previousHash else { return .keptExisting }
        }
        let xml = sidecar.xmlString()
        let data = Data(xml.utf8)
        try data.write(to: url, options: .atomic)
        return .written(hash: ContentHash.hex(ContentHash.fnv1a64(data)))
    }

    /// O sidecar atual ainda é exatamente o que o app escreveu?
    public static func isUnchanged(for imageURL: URL, hash: String?, fileManager: FileManager = .default) -> Bool {
        guard let hash else { return false }
        let url = Sidecar.sidecarURL(for: imageURL)
        guard let data = try? Data(contentsOf: url) else { return false }
        return ContentHash.hex(ContentHash.fnv1a64(data)) == hash
    }
}
