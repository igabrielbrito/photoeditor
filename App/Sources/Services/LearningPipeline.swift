import Foundation
import PhotoEditorCore

/// Transforma fotos que você já editou em exemplos para o perfil.
///
/// Funciona com:
/// - uma pasta exportada do Lightroom com "Original + Configurações" (RAW + XMP);
/// - a pasta de um evento depois que você terminou de editar na aba Local
///   (o Lightroom grava as suas edições no XMP de cada foto).
struct LearningPipeline: Sendable {
    let presets: [LightroomPreset]
    let progress: @Sendable (Int, Int) async -> Void

    struct Result: Sendable {
        var examples: [ExampleRecord]
        var skippedUnedited: Int
        var skippedRejected: Int
        var failed: Int
    }

    /// - Parameter knownAnalyses: análises já feitas (evita reanalisar fotos de uma sessão).
    /// - Parameter untouchedHashes: hashes dos XMP que o próprio app gravou (fotos que você não editou).
    func learn(from folder: URL, knownAnalyses: [String: PhotoAnalysis] = [:], untouchedHashes: [String: String] = [:]) async -> Result {
        let files = ImportScanner.scan(folder, extensions: ImportSettings.rawExtensions)
        var result = Result(examples: [], skippedUnedited: 0, skippedRejected: 0, failed: 0)
        let analyzer = PhotoAnalyzer(thumbnailsFolder: nil)

        for (index, file) in files.enumerated() {
            await progress(index + 1, files.count)
            let relative = file.url.path.replacingOccurrences(of: folder.path + "/", with: "")
            let sidecarURL = Sidecar.sidecarURL(for: file.url)
            guard let data = try? Data(contentsOf: sidecarURL), let xml = String(data: data, encoding: .utf8) else {
                result.skippedUnedited += 1
                continue
            }
            // XMP que o app gravou e você não mexeu: não é uma edição sua.
            if let hash = untouchedHashes[relative], ContentHash.hex(ContentHash.fnv1a64(data)) == hash {
                result.skippedUnedited += 1
                continue
            }
            guard let sidecar = try? Sidecar.parse(xml), !sidecar.settings.values.isEmpty else {
                result.skippedUnedited += 1
                continue
            }
            if sidecar.rating == -1 {
                result.skippedRejected += 1
                continue
            }
            var analysis = knownAnalyses[relative]
            if analysis?.featurePrint == nil {
                analysis = try? await analyzer.analyze(file.url, id: relative)
            }
            guard let analysis, let print = analysis.featurePrint else {
                result.failed += 1
                continue
            }
            let settings = sidecar.settings.removingPresetMetadata()
            let preset = PresetMatcher.bestMatch(for: settings, among: presets)
            result.examples.append(ExampleRecord(
                id: file.fingerprint,
                fileName: file.fileName,
                featurePrint: print,
                iso: analysis.iso,
                meanLuma: analysis.exposure.meanLuma,
                asShotTemperature: analysis.asShotTemperature,
                asShotTint: analysis.asShotTint,
                cameraModel: analysis.cameraModel,
                presetID: preset?.id,
                settings: settings
            ))
        }
        return result
    }
}
