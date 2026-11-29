import Foundation
import PhotoEditorCore

/// Transforma fotos que você já editou em exemplos para o perfil.
///
/// Funciona com:
/// - uma pasta exportada do Lightroom com "Original + Configurações" (RAW + XMP);
/// - a pasta de um evento depois que você terminou de editar na aba Local
///   (o Lightroom grava as suas edições no XMP de cada foto).
///
/// Também lê o arquivo `.acr` ao lado do XMP (Denoise com IA, máscaras), quando existir.
struct LearningPipeline: Sendable {
    let presets: [LightroomPreset]
    let analysis: AnalysisPlan
    let progress: @Sendable (Int, Int) async -> Void

    struct Result: Sendable {
        var examples: [ExampleRecord]
        var skippedUnedited: Int
        var skippedRejected: Int
        var failed: Int
        var withDenoise: Int
        /// Caminho de cada exemplo dentro da pasta (id do exemplo → caminho relativo).
        var relativePaths: [String: String] = [:]
    }

    private struct Candidate {
        var file: SourceFile
        var relative: String
        var settings: DevelopSettings
        var usedDenoise: Bool
        var editedAt: Date?
    }

    /// - Parameter knownAnalyses: análises já feitas (evita reanalisar fotos de uma sessão).
    /// - Parameter untouchedHashes: hashes dos XMP que o próprio app gravou (fotos que você não editou).
    /// - Parameter sessionID: evento do app de onde vêm as fotos (as correções dele valem mais nele).
    func learn(from folder: URL, source: String? = nil, knownAnalyses: [String: PhotoAnalysis] = [:], untouchedHashes: [String: String] = [:], sessionID: UUID? = nil) async -> Result {
        let files = ImportScanner.scan(folder, extensions: ImportSettings.rawExtensions)
        var result = Result(examples: [], skippedUnedited: 0, skippedRejected: 0, failed: 0, withDenoise: 0)

        // 1. Ler os ajustes (rápido)
        var candidates: [Candidate] = []
        for file in files {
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
            var settings = sidecar.settings.removingPresetMetadata()
            var denoise = AuxiliarySidecar.usesDenoise(settings)
            if let auxiliary = try? Data(contentsOf: AuxiliarySidecar.url(for: file.url)) {
                let contents = AuxiliarySidecar.read(auxiliary)
                settings = settings.merging(contents.settings.removingPresetMetadata())
                denoise = denoise || contents.mentionsDenoise || AuxiliarySidecar.usesDenoise(contents.settings)
            }
            // Quando você editou: o XMP é regravado pelo Lightroom a cada edição.
            let edited = (try? sidecarURL.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            candidates.append(Candidate(file: file, relative: relative, settings: settings, usedDenoise: denoise, editedAt: edited))
        }

        // 2. Analisar em paralelo o que ainda não foi analisado
        // Também reanalisa fotos de sessões antigas, sem a análise nova (assunto, cor, cena).
        let missing = candidates.filter { candidate in
            guard let known = knownAnalyses[candidate.relative] else { return true }
            // ...e as que tiveram a luz medida na prévia JPEG (agora é no RAW).
            return known.featurePrint == nil || known.tone == nil || (known.meteringVersion ?? 0) < 3
        }.map(\.relative)
        let analyzer = PhotoAnalyzer(thumbnailsFolder: nil)
        let total = missing.count
        let progress = self.progress
        let outcomes = (try? await ImportPipeline.analyzeAll(missing, in: folder, analyzer: analyzer, plan: analysis) { _, done in
            await progress(done, total)
        }) ?? [:]

        // 3. Montar os exemplos
        let eventName = source ?? folder.lastPathComponent
        for candidate in candidates {
            let analysis = outcomes[candidate.relative]?.analysis ?? knownAnalyses[candidate.relative]
            guard let analysis, let print = analysis.featurePrint else {
                result.failed += 1
                continue
            }
            let preset = PresetMatcher.bestMatch(for: candidate.settings, among: presets)
            if candidate.usedDenoise { result.withDenoise += 1 }
            var named = analysis
            named.id = candidate.file.fileName
            result.relativePaths[candidate.file.fingerprint] = candidate.relative
            var example = ExampleRecord(
                id: candidate.file.fingerprint,
                analysis: named,
                featurePrint: print,
                presetID: preset?.id,
                settings: candidate.settings,
                source: eventName,
                usedDenoise: candidate.usedDenoise
            )
            example.editedAt = candidate.editedAt
            example.sessionID = sessionID
            result.examples.append(example)
        }
        return result
    }
}
