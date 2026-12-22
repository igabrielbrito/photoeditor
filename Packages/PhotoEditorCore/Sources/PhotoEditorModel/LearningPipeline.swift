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
public struct LearningPipeline: Sendable {
    public struct Request: Sendable {
        public var folder: URL
        /// De onde vêm as fotos ("Culto Domingo"), para mostrar nos exemplos.
        public var source: String
        /// Análises já feitas (evita analisar de novo as fotos de um evento).
        public var knownAnalyses: [String: PhotoAnalysis] = [:]
        /// O que o app gravou em cada XMP: foto que você não editou não vira
        /// exemplo, mesmo com a nota mudada.
        public var written: [String: SidecarWriter.Reference] = [:]
        /// Notas que querem dizer "rejeitada" (essas fotos não viram exemplo).
        public var rejectedRatings: Set<Int> = [-1]
        /// Fotos que você rejeitou no app.
        public var rejected: Set<String> = []
        /// Intensidade usada no evento (pesa mais nos eventos com a mesma).
        public var intensity: StyleIntensity?
        /// Evento do app de onde vêm as fotos (as correções dele valem mais nele).
        public var event: UUID?
        /// nil = os exemplos ensinam o perfil.
        public var scope: LearningScope?

        public init(folder: URL, source: String) {
            self.folder = folder
            self.source = source
        }
    }

    public struct Result: Sendable {
        public var examples: [ExampleRecord] = []
        public var skippedUnedited = 0
        public var skippedRejected = 0
        public var failed = 0
        public var withDenoise = 0
        /// Caminho de cada exemplo dentro da pasta (id do exemplo → caminho relativo).
        public var relativePaths: [String: String] = [:]
    }

    private struct Candidate: Sendable {
        var file: SourceFile
        var relative: String
        var settings: DevelopSettings
        var usedDenoise: Bool
        var editedAt: Date?
    }

    let presets: [LightroomPreset]
    let analyzer: any PhotoAnalyzing
    let plan: AnalysisPlan
    let progress: @Sendable (Int, Int) async -> Void

    public init(presets: [LightroomPreset], analyzer: any PhotoAnalyzing, plan: AnalysisPlan, progress: @escaping @Sendable (Int, Int) async -> Void) {
        self.presets = presets
        self.analyzer = analyzer
        self.plan = plan
        self.progress = progress
    }

    public func learn(_ request: Request) async -> Result {
        var (candidates, result) = await Disk.run { Self.read(request) }

        // Analisa o que falta: fotos de fora do app, as de versões antigas (sem
        // assunto, cor e cena), as que tiveram a luz medida na prévia JPEG e as
        // que têm a impressão digital de outra conta do macOS.
        let revision = analyzer.printRevision
        let missing = candidates.map(\.relative).filter { relative in
            guard let known = request.knownAnalyses[relative] else { return true }
            return known.tone == nil || (known.meteringVersion ?? 0) < 2 || !known.hasPrint(revision: revision)
        }
        let fresh = await analyze(missing, in: request.folder)

        for candidate in candidates {
            guard let analysis = fresh[candidate.relative] ?? request.knownAnalyses[candidate.relative], let print = analysis.featurePrint else {
                result.failed += 1
                continue
            }
            if candidate.usedDenoise { result.withDenoise += 1 }
            var named = analysis
            named.id = candidate.file.fileName
            result.relativePaths[candidate.file.fingerprint] = candidate.relative
            var example = ExampleRecord(
                id: candidate.file.fingerprint,
                analysis: named,
                featurePrint: print,
                presetID: PresetMatcher.bestMatch(for: candidate.settings, among: presets)?.id,
                settings: candidate.settings,
                source: request.source,
                usedDenoise: candidate.usedDenoise
            )
            example.originalPath = candidate.file.url.path
            example.editedAt = candidate.editedAt
            example.sessionID = request.event
            example.scope = request.scope
            example.intensity = request.intensity
            result.examples.append(example)
        }
        candidates = []
        return result
    }

    // MARK: - Ler as edições

    private static func read(_ request: Request) -> ([Candidate], Result) {
        var result = Result()
        var candidates: [Candidate] = []
        for file in ImportScanner.scan(request.folder, extensions: ImportSettings.rawExtensions) {
            let relative = ImportScanner.relativePath(of: file.url, in: request.folder)
            let sidecarURL = Sidecar.sidecarURL(for: file.url)
            guard let data = try? Data(contentsOf: sidecarURL), let xml = String(data: data, encoding: .utf8) else {
                result.skippedUnedited += 1
                continue
            }
            // Só o que o app gravou (você no máximo mudou a nota): não é uma edição sua.
            if let reference = request.written[relative], !SidecarWriter.status(of: data, reference: reference).isExample {
                result.skippedUnedited += 1
                continue
            }
            guard let sidecar = try? Sidecar.parse(xml), !sidecar.settings.values.isEmpty else {
                result.skippedUnedited += 1
                continue
            }
            if request.rejected.contains(relative) || sidecar.rating.map(request.rejectedRatings.contains) == true {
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
            let edited = (try? FileManager.default.attributesOfItem(atPath: sidecarURL.path))?[.modificationDate] as? Date
            candidates.append(Candidate(file: file, relative: relative, settings: settings, usedDenoise: denoise, editedAt: edited))
        }
        return (candidates, result)
    }

    // MARK: - Analisar

    private func analyze(_ ids: [String], in folder: URL) async -> [String: PhotoAnalysis] {
        guard !ids.isEmpty else { return [:] }
        await progress(0, ids.count)
        var results: [String: PhotoAnalysis] = [:]
        var done = 0
        let analyzer = analyzer, quality = HeavyWork.quality(for: plan.priority)
        await withTaskGroup(of: (String, PhotoAnalysis?).self) { group in
            var waiting = ids[...]
            func startNext() {
                guard let id = waiting.popFirst() else { return }
                group.addTask(priority: plan.priority) {
                    let result = await HeavyWork.run(timeout: 60, quality: quality) { try? analyzer.analyze(folder.appendingPathComponent(id), id: id) }
                    guard case let .finished(analysis) = result else { return (id, nil) }
                    return (id, analysis)
                }
            }
            for _ in 0..<max(1, plan.concurrency) { startNext() }
            while let (id, analysis) = await group.next() {
                startNext()
                results[id] = analysis
                done += 1
                await progress(done, ids.count)
            }
        }
        return results
    }
}
